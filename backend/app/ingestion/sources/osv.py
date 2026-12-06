"""OSV package-vulnerability client and parser.

Only CVEs requested by the pipeline are fetched. A CVE -> Package edge is
created when the OSV record declares the CVE as its own id or as an alias.
"""
from __future__ import annotations

import json
import logging
import time
from typing import Any

import httpx
from tenacity import retry, retry_if_exception_type, stop_after_attempt, wait_exponential

from app.config import get_settings
from app.models.domain import CVE_RE, PackageModel, normalize_id

logger = logging.getLogger(__name__)
BASE_URL = "https://api.osv.dev/v1"
ALLOWED_ECOSYSTEMS = {"Maven", "PyPI", "npm"}
OSV_ID_PREFIXES = ("GHSA-", "PYSEC-", "GO-", "RUSTSEC-", "OSV-", "MAL-")


class OsvError(RuntimeError):
    pass


@retry(
    wait=wait_exponential(min=2, max=30),
    stop=stop_after_attempt(4),
    retry=retry_if_exception_type((httpx.HTTPError, OsvError)),
    reraise=True,
)
def fetch_vulnerability(vulnerability_id: str) -> dict[str, Any] | None:
    vulnerability_id = vulnerability_id.strip()
    with httpx.Client(timeout=httpx.Timeout(60.0, connect=20.0)) as client:
        response = client.get(f"{BASE_URL}/vulns/{vulnerability_id}", headers={"User-Agent": "CyberGraphAI/1.0"})
        if response.status_code == 404:
            return None
        if response.status_code >= 500:
            raise OsvError(f"OSV server error {response.status_code}")
        response.raise_for_status()
        return response.json()


def _package_id(package: dict[str, Any]) -> tuple[str, str, str | None]:
    ecosystem = str(package.get("ecosystem") or "")
    name = str(package.get("name") or "")
    purl = package.get("purl")
    identifier = purl or (f"{ecosystem}:{name}" if ecosystem else name)
    return identifier, name, purl


def parse_osv(data: dict[str, Any], cve_id: str) -> tuple[list[PackageModel], list[dict[str, Any]]]:
    cve_id = normalize_id(cve_id, CVE_RE, "CVE")
    identifiers = {str(data.get("id", "")).upper(), *[str(a).upper() for a in data.get("aliases", []) or []]}
    if cve_id not in identifiers:
        return [], []

    packages: dict[str, PackageModel] = {}
    edges: list[dict[str, Any]] = []
    osv_id = data.get("id") or cve_id
    for affected in data.get("affected", []) or []:
        package = affected.get("package") or {}
        ecosystem = str(package.get("ecosystem") or "")
        if not package.get("name"):
            continue
        if ecosystem and ecosystem not in ALLOWED_ECOSYSTEMS:
            continue
        package_id, package_name, purl = _package_id(package)
        if not package_id:
            continue
        packages[package_id] = PackageModel(
            id=package_id.strip(),
            name=package_name or package_id,
            ecosystem=ecosystem,
            purl=purl,
        )
        ranges = []
        for range_item in affected.get("ranges", []) or []:
            ranges.append(
                {
                    "type": range_item.get("type"),
                    "events": range_item.get("events", []),
                }
            )
        for version in affected.get("versions", []) or []:
            ranges.append({"version": version})
        edges.append(
            {
                "cve": cve_id,
                "package_id": packages[package_id].id,
                "package_name": packages[package_id].name,
                "ecosystem": ecosystem,
                "ranges": json.dumps(ranges, sort_keys=True),
                "source_url": f"https://osv.dev/vulnerability/{osv_id}",
            }
        )
    return list(packages.values()), edges


def fetch_for_cves(
    cve_ids: list[str],
    *,
    limit: int | None = None,
    delay: float = 0.15,
) -> tuple[list[tuple[str, dict[str, Any]]], list[str]]:
    settings = get_settings()
    selected = cve_ids[: (limit or settings.osv_limit)]
    results: list[tuple[str, dict[str, Any]]] = []
    missing: list[str] = []
    for index, cve_id in enumerate(selected, start=1):
        try:
            data = fetch_vulnerability(cve_id)
        except Exception as exc:  # noqa: BLE001
            logger.warning("OSV fetch failed for %s: %s", cve_id, exc)
            missing.append(cve_id)
            continue
        if not data:
            continue
        results.append((cve_id, data))
        # Some CVE-keyed records (e.g. Log4Shell) only contain GIT ranges.
        # Fetch the alias record to recover package metadata, then verify the
        # CVE alias again in parse_osv.
        has_package = any((item.get("package") or {}).get("name") for item in data.get("affected", []) or [])
        if not has_package:
            for alias in data.get("aliases", []) or []:
                if not str(alias).upper().startswith(OSV_ID_PREFIXES):
                    continue
                try:
                    alias_data = fetch_vulnerability(str(alias))
                except Exception as exc:  # noqa: BLE001
                    logger.warning("OSV alias fetch failed for %s: %s", alias, exc)
                    continue
                if alias_data:
                    results.append((cve_id, alias_data))
                break
        if index % 50 == 0:
            logger.info("OSV progress: %d/%d", index, len(selected))
        time.sleep(delay)
    return results, missing


__all__ = ["ALLOWED_ECOSYSTEMS", "fetch_for_cves", "fetch_vulnerability", "parse_osv"]
