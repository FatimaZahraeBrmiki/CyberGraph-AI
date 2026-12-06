"""FIRST EPSS score parser (daily gzipped CSV)."""
from __future__ import annotations

import csv
import gzip
import io
import logging
from pathlib import Path
from typing import Iterable

from app.models.domain import EPSSRecord

logger = logging.getLogger(__name__)
DOWNLOAD_URL = "https://epss.cyentia.com/epss_scores-current.csv.gz"
API_URL = "https://api.first.org/data/v1/epss"


def parse_epss(path: Path, wanted: set[str] | None = None) -> tuple[list[EPSSRecord], str | None]:
    score_date: str | None = None
    rows: list[EPSSRecord] = []
    with gzip.open(path, "rt", encoding="utf-8", errors="replace") as handle:
        first_line = handle.readline().strip()
        if first_line.startswith("#"):
            for part in first_line.lstrip("#").split(","):
                if ":" in part:
                    key, value = part.split(":", 1)
                    if key.strip() == "score_date":
                        score_date = value.strip()
            header_line = handle.readline()
        else:
            header_line = first_line + "\n"
        if not header_line.strip().lower().startswith("cve,"):
            raise ValueError("EPSS CSV is missing the cve,epss,percentile header")
        reader = csv.DictReader([header_line, *handle])
        for item in reader:
            cve = (item.get("cve") or "").strip().upper()
            if wanted is not None and cve not in wanted:
                continue
            try:
                rows.append(
                    EPSSRecord(
                        cve_id=cve,
                        score=float(item.get("epss") or 0),
                        percentile=float(item["percentile"]) if item.get("percentile") else None,
                        date=score_date,
                    )
                )
            except Exception as exc:  # noqa: BLE001
                logger.debug("Rejected EPSS row %s: %s", cve, exc)
    logger.info("Parsed %d EPSS rows (date %s)", len(rows), score_date)
    return rows, score_date


def iter_epss_rows(records: Iterable[EPSSRecord]) -> list[dict]:
    return [
        {
            "id": record.cve_id,
            "epss_score": record.score,
            "epss_percentile": record.percentile,
            "epss_date": record.date,
        }
        for record in records
    ]


__all__ = ["API_URL", "DOWNLOAD_URL", "parse_epss"]
