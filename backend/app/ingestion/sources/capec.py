"""MITRE CAPEC XML parser."""
from __future__ import annotations

import logging
import re
from pathlib import Path
from typing import Iterator

from lxml import etree

from app.models.domain import CAPECModel

logger = logging.getLogger(__name__)
DOWNLOAD_URL = "https://capec.mitre.org/data/xml/capec_latest.xml"
TECHNIQUE_RE = re.compile(r"(?:T)?(\d{4}(?:\.\d{3})?)", re.IGNORECASE)


def _namespace(root: etree._Element) -> str:
    tag = root.tag
    if tag.startswith("{"):
        return tag[1:].split("}", 1)[0]
    return ""


def _text(element: etree._Element | None) -> str:
    if element is None:
        return ""
    return " ".join("".join(element.itertext()).split())


def _normalize_technique(entry: str) -> str | None:
    match = TECHNIQUE_RE.fullmatch(entry.strip())
    if not match:
        return None
    return f"T{match.group(1)}"


def parse_capec(path: Path) -> Iterator[CAPECModel]:
    root = etree.parse(str(path)).getroot()
    ns = _namespace(root)
    prefix = f"{{{ns}}}" if ns else ""
    patterns = root.find(f"{prefix}Attack_Patterns")
    if patterns is None:
        patterns = root.find(".//" + prefix + "Attack_Patterns")
    if patterns is None:
        raise ValueError("CAPEC XML has no Attack_Patterns element")

    count = 0
    for pattern in patterns.findall(f"{prefix}Attack_Pattern"):
        pattern_id = pattern.get("ID")
        if not pattern_id:
            continue
        cwe_ids = []
        for weakness in pattern.iterfind(f".//{prefix}Related_Weakness"):
            cwe_id = weakness.get("CWE_ID")
            if cwe_id:
                cwe_ids.append(f"CWE-{cwe_id}")
        technique_ids = []
        for mapping in pattern.iterfind(f".//{prefix}Taxonomy_Mapping"):
            if (mapping.get("Taxonomy_Name") or "").upper() != "ATTACK":
                continue
            entry = _text(mapping.find(f"{prefix}Entry_ID"))
            normalized = _normalize_technique(entry)
            if normalized:
                technique_ids.append(normalized)
        mitigations = []
        for mitigation in pattern.iterfind(f".//{prefix}Mitigations/{prefix}Mitigation"):
            description = _text(mitigation.find(f"{prefix}Description"))
            if description:
                mitigations.append(description)
        try:
            yield CAPECModel(
                id=f"CAPEC-{pattern_id}",
                name=pattern.get("Name") or "",
                description=_text(pattern.find(f"{prefix}Description")),
                prerequisites=_text(pattern.find(f"{prefix}Prerequisites")),
                likelihood=pattern.get("Likelihood_Of_Attack") or "",
                typical_severity=pattern.get("Typical_Severity") or "",
                cwe_ids=cwe_ids,
                technique_ids=technique_ids,
                mitigations=mitigations[:10],
                source_url=f"https://capec.mitre.org/data/definitions/{pattern_id}.html",
            )
            count += 1
        except Exception as exc:  # noqa: BLE001
            logger.warning("Rejected CAPEC %s: %s", pattern_id, exc)
    logger.info("Parsed %d CAPEC attack patterns", count)


__all__ = ["DOWNLOAD_URL", "parse_capec"]
