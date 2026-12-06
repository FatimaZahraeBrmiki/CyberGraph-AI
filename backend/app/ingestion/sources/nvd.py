"""NVD CVE API 2.0 client and parser.

Docs: https://nvd.nist.gov/developers/vulnerabilities
Rate limits: ~5 requests / 30 s without a key, ~50 / 30 s with a free key.
The parser never invents values: missing CVSS/CWE data stays ``None``/empty.
"""
from __future__ import annotations

import logging
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Iterator

import httpx
from tenacity import retry, retry_if_exception_type, stop_after_attempt, wait_exponential

from app.config import get_settings
from app.models.domain import CVE_RE, CWE_RE, CVEModel, normalize_id

logger = logging.getLogger(__name__)
BASE_URL = "https://services.nvd.nist.gov/rest/json/cves/2.0"
DETAIL_URL = "https://nvd.nist.gov/vuln/detail/{cve_id}"
USER_AGENT = "CyberGraphAI/1.0 (educational project)"


class NvdError(RuntimeError):
    pass


@retry(
    wait=wait_exponential(min=3, max=60),
    stop=stop_after_attempt(6),
    retry=retry_if_exception_type((httpx.HTTPError, NvdError)),
    reraise=True,
)
def _get(params: dict[str, Any], api_key: str | None = None) -> dict[str, Any]:
    headers = {"User-Agent": USER_AGENT}
    if api_key:
        headers["apiKey"] = api_key
    with httpx.Client(timeout=httpx.Timeout(90.0, connect=30.0)) as client:
        response = client.get(BASE_URL, params=params, headers=headers)
        if response.status_code in (403, 429):
            raise NvdError(f"NVD rate limit / forbidden ({response.status_code})")
        response.raise_for_status()
        if not response.content:
            raise NvdError("NVD returned an empty response")
        return response.json()


def fetch_cves(
    params: dict[str, Any],
    *,
    api_key: str | None = None,
    max_results: int | None = None,
    page: int | None = None,
) -> Iterator[dict[str, Any]]:
    settings = get_settings()
    page_size = page or settings.nvd_requests_per_page
    delay = settings.nvd_page_delay_with_key if api_key else settings.nvd_page_delay_without_key
    start = 0
    total: int | None = None
    while True:
        data = _get({**params, "startIndex": start, "resultsPerPage": page_size}, api_key)
        vulnerabilities = data.get("vulnerabilities", [])
        total = int(data.get("totalResults", 0))
        for item in vulnerabilities:
            yield item.get("cve", item)
            if max_results and start + 1 >= max_results:
                return
        start += int(data.get("resultsPerPage", len(vulnerabilities)) or len(vulnerabilities))
        if not vulnerabilities or start >= (total or 0):
            break
        if max_results and start >= max_results:
            break
        time.sleep(delay)
    logger.info("NVD query complete: %d results", total or 0)


def fetch_by_id(cve_id: str, api_key: str | None = None) -> dict[str, Any] | None:
    cve_id = normalize_id(cve_id, CVE_RE, "CVE")
    data = _get({"cveId": cve_id}, api_key)
    vulnerabilities = data.get("vulnerabilities", [])
    if not vulnerabilities:
        return None
    return vulnerabilities[0].get("cve")


def fetch_by_ids(
    cve_ids: list[str],
    *,
    api_key: str | None = None,
    limit: int | None = None,
    progress_every: int = 25,
) -> Iterator[dict[str, Any]]:
    settings = get_settings()
    delay = settings.nvd_page_delay_with_key if api_key else settings.nvd_page_delay_without_key
    selected = cve_ids[:limit] if limit else cve_ids
    for index, cve_id in enumerate(selected, start=1):
        try:
            cve = fetch_by_id(cve_id, api_key)
        except Exception as exc:  # noqa: BLE001 - keep going; report skipped ID
            logger.warning("NVD fetch failed for %s: %s", cve_id, exc)
            continue
        if cve:
            yield cve
        if index % progress_every == 0:
            logger.info("NVD progress: %d/%d", index, len(selected))
        time.sleep(delay)


def fetch_keyword(keyword: str, *, api_key: str | None = None, max_results: int = 100) -> Iterator[dict[str, Any]]:
    yield from fetch_cves(
        {"keywordSearch": keyword},
        api_key=api_key,
        max_results=max_results,
    )


def incremental_window(last_sync: str | None, days: int = 90) -> dict[str, str]:
    end = datetime.now(timezone.utc)
    if last_sync:
        try:
            start = datetime.fromisoformat(last_sync.replace("Z", "+00:00"))
        except ValueError:
            start = end - timedelta(days=days)
    else:
        start = end - timedelta(days=days)
    if end - start > timedelta(days=120):
        start = end - timedelta(days=120)
    return {
        "lastModStartDate": start.isoformat(timespec="milliseconds"),
        "lastModEndDate": end.isoformat(timespec="milliseconds"),
    }


def _cvss(cve: dict[str, Any]) -> tuple[float | None, str | None, str | None]:
    metrics = cve.get("metrics") or {}
    for key in ("cvssMetricV31", "cvssMetricV30", "cvssMetricV2"):
        entries = metrics.get(key)
        if not entries:
            continue
        entry = entries[0]
        data = entry.get("cvssData") or {}
        score = data.get("baseScore")
        severity = data.get("baseSeverity") or entry.get("baseSeverity")
        vector = data.get("vectorString")
        return (
            float(score) if score is not None else None,
            str(severity) if severity else None,
            str(vector) if vector else None,
        )
    return None, None, None


def parse_cve(cve: dict[str, Any]) -> CVEModel:
    cve_id = str(cve.get("id", "")).upper()
    description = next(
        (item.get("value", "") for item in cve.get("descriptions", []) if item.get("lang") == "en"),
        "",
    )
    score, severity, vector = _cvss(cve)

    cwes: list[str] = []
    placeholders: list[str] = []
    for weakness in cve.get("weaknesses", []) or []:
        for item in weakness.get("description", []) or []:
            value = str(item.get("value", "")).strip().upper()
            if CWE_RE.fullmatch(value):
                cwes.append(value)
            elif value.startswith("NVD-CWE"):
                placeholders.append(value)

    references = []
    for reference in cve.get("references", []) or []:
        url = reference.get("url")
        if url and url not in references:
            references.append(url)

    cpe_matches: list[str] = []
    for config in cve.get("configurations", []) or []:
        for node in config.get("nodes", []) or []:
            for match in node.get("cpeMatch", []) or []:
                criteria = match.get("criteria")
                if criteria and criteria not in cpe_matches:
                    cpe_matches.append(criteria)

    model = CVEModel(
        id=cve_id,
        description=description,
        cvss_score=score,
        cvss_severity=severity,
        cvss_vector=vector,
        published_date=cve.get("published"),
        modified_date=cve.get("lastModified"),
        cwes=sorted(set(cwes)),
        cwe_placeholders=sorted(set(placeholders)),
        references=references[:20],
        cpe_matches=cpe_matches[:50],
        source_url=DETAIL_URL.format(cve_id=cve_id),
    )
    return model


def record_to_row(model: CVEModel) -> dict[str, Any]:
    row = model.model_dump()
    row["cwes"] = model.cwes
    return row
