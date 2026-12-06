"""CISA Known Exploited Vulnerabilities (KEV) parser."""
from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import Iterator

from app.models.domain import KEVRecord

logger = logging.getLogger(__name__)
DOWNLOAD_URL = "https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json"
CATALOG_URL = "https://www.cisa.gov/known-exploited-vulnerabilities-catalog"


def parse_kev(path: Path) -> tuple[list[KEVRecord], dict[str, str]]:
    with path.open("r", encoding="utf-8") as handle:
        data = json.load(handle)
    records: list[KEVRecord] = []
    for item in data.get("vulnerabilities", []) or []:
        try:
            records.append(
                KEVRecord(
                    cve_id=item.get("cveID", ""),
                    vendor_project=item.get("vendorProject", "") or "",
                    product=item.get("product", "") or "",
                    name=item.get("vulnerabilityName", "") or "",
                    date_added=item.get("dateAdded"),
                    due_date=item.get("dueDate"),
                    required_action=item.get("requiredAction", "") or "",
                    known_ransomware_campaign_use=item.get("knownRansomwareCampaignUse", "Unknown") or "Unknown",
                    source_url=CATALOG_URL,
                )
            )
        except Exception as exc:  # noqa: BLE001
            logger.warning("Rejected KEV entry %s: %s", item.get("cveID"), exc)
    meta = {
        "catalog_version": str(data.get("catalogVersion", "")),
        "released": str(data.get("dateReleased", "")),
        "count": str(data.get("count", len(records))),
        "title": str(data.get("title", "")),
    }
    logger.info("Parsed %d KEV entries (catalog %s)", len(records), meta["catalog_version"])
    return records, meta


def iter_kev_cve_ids(records: Iterator[KEVRecord] | list[KEVRecord]) -> list[str]:
    return [record.cve_id for record in records]


__all__ = ["CATALOG_URL", "DOWNLOAD_URL", "parse_kev"]
