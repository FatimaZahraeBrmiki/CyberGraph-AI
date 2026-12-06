"""MITRE CWE XML parser (cwec_latest.xml.zip)."""
from __future__ import annotations

import io
import logging
import zipfile
from pathlib import Path
from typing import Iterator

from lxml import etree

from app.models.domain import CWEModel

logger = logging.getLogger(__name__)
DOWNLOAD_URL = "https://cwe.mitre.org/data/xml/cwec_latest.xml.zip"


def _localname(tag: str) -> str:
    return tag.rsplit("}", 1)[-1] if "}" in tag else tag


def _namespace(root: etree._Element) -> str:
    tag = root.tag
    if tag.startswith("{"):
        return tag[1:].split("}", 1)[0]
    return ""


def _xml_from_zip(path: Path) -> bytes:
    with zipfile.ZipFile(path) as archive:
        names = [name for name in archive.namelist() if name.lower().endswith(".xml")]
        if not names:
            raise ValueError(f"no XML file inside {path}")
        return archive.read(names[0])


def _strip_text(element: etree._Element | None) -> str:
    if element is None:
        return ""
    return " ".join("".join(element.itertext()).split())


def parse_cwe_zip(path: Path) -> Iterator[CWEModel]:
    root = etree.fromstring(_xml_from_zip(path))
    ns = _namespace(root)
    prefix = f"{{{ns}}}" if ns else ""

    weaknesses = root.find(f"{prefix}Weaknesses")
    if weaknesses is None:
        weaknesses = root if _localname(root.tag) == "Weaknesses" else root.find(".//" + prefix + "Weaknesses")
    if weaknesses is None:
        raise ValueError("CWE XML has no Weaknesses element")

    count = 0
    for weakness in weaknesses.findall(f"{prefix}Weakness"):
        weakness_id = weakness.get("ID")
        if not weakness_id:
            continue
        capec_ids = []
        for pattern in weakness.iterfind(f".//{prefix}Related_Attack_Pattern"):
            capec_id = pattern.get("CAPEC_ID")
            if capec_id:
                capec_ids.append(f"CAPEC-{capec_id}")
        related = []
        for relation in weakness.iterfind(f".//{prefix}Related_Weakness"):
            cwe_id = relation.get("CWE_ID")
            nature = relation.get("Nature")
            if cwe_id and nature:
                related.append(f"{nature}:CWE-{cwe_id}")
        mitigations = []
        for mitigation in weakness.iterfind(f".//{prefix}Potential_Mitigations/{prefix}Mitigation"):
            description = _strip_text(mitigation.find(f"{prefix}Description"))
            phase = mitigation.get("Phase") or ""
            if description:
                mitigations.append(f"{phase}: {description}".strip(": "))
        try:
            yield CWEModel(
                id=f"CWE-{weakness_id}",
                name=weakness.get("Name") or "",
                description=_strip_text(weakness.find(f"{prefix}Description")),
                abstraction=weakness.get("Abstraction"),
                status=weakness.get("Status"),
                capec_ids=capec_ids,
                related_weaknesses=related[:40],
                mitigations=mitigations[:15],
                source_url=f"https://cwe.mitre.org/data/definitions/{weakness_id}.html",
            )
            count += 1
        except Exception as exc:  # noqa: BLE001 - one malformed record must not abort ingestion
            logger.warning("Rejected CWE %s: %s", weakness_id, exc)
    logger.info("Parsed %d CWE weaknesses", count)


def _xml_from_bytes(data: bytes) -> etree._Element:
    return etree.fromstring(data)


# Kept for tests that build a tiny XML document in-memory.
def parse_cwe_xml(data: bytes) -> list[CWEModel]:
    with io.BytesIO() as buffer, zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("cwec.xml", data)
        buffer.seek(0)
        return list(parse_cwe_zip_bytes(buffer.getvalue()))


def parse_cwe_zip_bytes(data: bytes) -> Iterator[CWEModel]:
    temp = Path("__cwe_fixture__.zip")
    try:
        # Small helper only; the parser itself works from a real path.
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            names = [name for name in archive.namelist() if name.lower().endswith(".xml")]
            root = etree.fromstring(archive.read(names[0]))
    finally:
        temp.unlink(missing_ok=True)
    ns = _namespace(root)
    prefix = f"{{{ns}}}" if ns else ""
    weaknesses = root.find(f"{prefix}Weaknesses")
    if weaknesses is None:
        raise ValueError("CWE XML has no Weaknesses element")
    for weakness in weaknesses.findall(f"{prefix}Weakness"):
        weakness_id = weakness.get("ID")
        if not weakness_id:
            continue
        yield CWEModel(
            id=f"CWE-{weakness_id}",
            name=weakness.get("Name") or "",
            description=_strip_text(weakness.find(f"{prefix}Description")),
            abstraction=weakness.get("Abstraction"),
            status=weakness.get("Status"),
            capec_ids=[f"CAPEC-{p.get('CAPEC_ID')}" for p in weakness.iterfind(f".//{prefix}Related_Attack_Pattern") if p.get("CAPEC_ID")],
            related_weaknesses=[
                f"{r.get('Nature')}:CWE-{r.get('CWE_ID')}"
                for r in weakness.iterfind(f".//{prefix}Related_Weakness")
                if r.get("CWE_ID") and r.get("Nature")
            ],
            mitigations=[
                _strip_text(m.find(f"{prefix}Description"))
                for m in weakness.iterfind(f".//{prefix}Potential_Mitigations/{prefix}Mitigation")
                if _strip_text(m.find(f"{prefix}Description"))
            ],
            source_url=f"https://cwe.mitre.org/data/definitions/{weakness_id}.html",
        )


__all__ = ["DOWNLOAD_URL", "parse_cwe_zip", "parse_cwe_xml", "parse_cwe_zip_bytes"]
