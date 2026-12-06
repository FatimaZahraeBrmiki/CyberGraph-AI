"""Verify a reproducible sample of graph entities and relationships against the
official source files bundled under ``backend/data/raw``.

This complements ``scripts/validate_graph.py``: validation proves structural
integrity and provenance coverage, while this script proves that sampled graph
values were not invented. It copies the same data into the graph, so it does
not require network access except for the five OSV relationship samples, whose
public OSV records are checked directly.

Run from the repository root:

    python scripts/verify_samples.py
    python scripts/verify_samples.py --json reports/sample-verification.json
"""

from __future__ import annotations

import argparse
import csv
import gzip
import json
import random
import re
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import httpx
from lxml import etree

PROJECT_DIR = Path(__file__).resolve().parent.parent
BACKEND_DIR = PROJECT_DIR / "backend"
sys.path.insert(0, str(BACKEND_DIR))

from app.config import get_settings  # noqa: E402
from app.db.neo4j_client import get_driver  # noqa: E402

SAMPLE_SEED = 20261203
ATTACK_ID_RE = re.compile(r"(?:T)?(\d{4}(?:\.\d{3})?)", re.IGNORECASE)


def _ns(root: etree._Element) -> str:
    tag = root.tag
    if tag.startswith("{"):
        return f"{{{tag[1:].split('}', 1)[0]}}}"
    return ""


def _text(element: etree._Element | None) -> str:
    if element is None:
        return ""
    return " ".join("".join(element.itertext()).split())


def _normalize_attack_id(value: str) -> str | None:
    match = ATTACK_ID_RE.fullmatch(value.strip())
    return f"T{match.group(1)}" if match else None


class Sources:
    def __init__(self) -> None:
        settings = get_settings()
        raw = settings.raw_dir
        self.nvd = self._load_nvd(raw / "nvd")
        self.kev = self._load_kev(raw / "kev")
        self.epss = self._load_epss(raw / "epss")
        self.cwe, self.cwe_capec = self._load_cwe(raw / "cwe")
        self.capec, self.capec_cwe, self.capec_attack = self._load_capec(raw / "capec")
        self.attack, self.attack_mitigates, self.attack_uses = self._load_attack(raw / "attack")

    @staticmethod
    def _first_file(directory: Path, pattern: str) -> Path:
        matches = sorted(directory.glob(pattern))
        if not matches:
            raise FileNotFoundError(f"no {pattern} file in {directory}")
        return matches[-1]

    def _load_nvd(self, directory: Path) -> dict[str, dict[str, Any]]:
        path = self._first_file(directory, "*.json")
        payload = json.loads(path.read_text(encoding="utf-8"))
        return {record["id"]: record for record in payload.get("records", [])}

    def _load_kev(self, directory: Path) -> dict[str, dict[str, Any]]:
        path = self._first_file(directory, "*.json")
        payload = json.loads(path.read_text(encoding="utf-8"))
        return {record["cveID"]: record for record in payload.get("vulnerabilities", [])}

    def _load_epss(self, directory: Path) -> dict[str, float]:
        path = self._first_file(directory, "*.csv.gz")
        scores: dict[str, float] = {}
        with gzip.open(path, "rt", encoding="utf-8") as handle:
            rows = (line for line in handle if not line.startswith("#"))
            for row in csv.DictReader(rows):
                scores[row["cve"]] = float(row["epss"])
        return scores

    def _load_cwe(self, directory: Path) -> tuple[dict[str, etree._Element], dict[str, set[str]]]:
        path = self._first_file(directory, "*.zip")
        with zipfile.ZipFile(path) as archive:
            root = etree.fromstring(archive.read(archive.namelist()[0]))
        prefix = _ns(root)
        weaknesses = {
            f"CWE-{element.get('ID')}": element
            for element in root.iterfind(f".//{prefix}Weakness")
            if element.get("ID")
        }
        mappings: dict[str, set[str]] = {}
        for cwe_id, element in weaknesses.items():
            mappings[cwe_id] = {
                f"CAPEC-{item.get('CAPEC_ID')}"
                for item in element.iterfind(
                    f".//{prefix}Related_Attack_Patterns/{prefix}Related_Attack_Pattern"
                )
                if item.get("CAPEC_ID")
            }
        return weaknesses, mappings

    def _load_capec(
        self, directory: Path
    ) -> tuple[dict[str, etree._Element], dict[str, set[str]], dict[str, set[str]]]:
        path = self._first_file(directory, "*.xml")
        root = etree.parse(str(path)).getroot()
        prefix = _ns(root)
        patterns = {
            f"CAPEC-{element.get('ID')}": element
            for element in root.iterfind(f".//{prefix}Attack_Pattern")
            if element.get("ID")
        }
        cwe_mappings: dict[str, set[str]] = {}
        attack_mappings: dict[str, set[str]] = {}
        for capec_id, element in patterns.items():
            cwe_mappings[capec_id] = {
                f"CWE-{item.get('CWE_ID')}"
                for item in element.iterfind(f".//{prefix}Related_Weakness")
                if item.get("CWE_ID")
            }
            techniques: set[str] = set()
            for mapping in element.iterfind(f".//{prefix}Taxonomy_Mapping"):
                if (mapping.get("Taxonomy_Name") or "").upper() != "ATTACK":
                    continue
                entry = _text(mapping.find(f"{prefix}Entry_ID"))
                technique = _normalize_attack_id(entry)
                if technique:
                    techniques.add(technique)
            attack_mappings[capec_id] = techniques
        return patterns, cwe_mappings, attack_mappings

    def _load_attack(
        self, directory: Path
    ) -> tuple[dict[str, dict[str, Any]], set[tuple[str, str]], set[tuple[str, str]]]:
        path = self._first_file(directory, "*.json")
        bundle = json.loads(path.read_text(encoding="utf-8"))
        by_stix = {obj.get("id"): obj for obj in bundle.get("objects", [])}
        by_attack_id: dict[str, dict[str, Any]] = {}
        for obj in bundle.get("objects", []):
            for reference in obj.get("external_references") or []:
                if reference.get("source_name") == "mitre-attack" and reference.get("external_id"):
                    by_attack_id[reference["external_id"]] = obj
                    break

        mitigates: set[tuple[str, str]] = set()
        uses: set[tuple[str, str]] = set()
        for obj in bundle.get("objects", []):
            if obj.get("type") != "relationship":
                continue
            source = by_stix.get(obj.get("source_ref"), {})
            target = by_stix.get(obj.get("target_ref"), {})
            source_id = _attack_external_id(source)
            target_id = _attack_external_id(target)
            if not source_id or not target_id:
                continue
            if obj.get("relationship_type") == "mitigates":
                # STIX direction is course-of-action -> attack-pattern.
                if source.get("type") == "course-of-action" and target.get("type") == "attack-pattern":
                    mitigates.add((target_id, source_id))
            elif obj.get("relationship_type") == "uses":
                # STIX direction is intrusion-set -> attack-pattern.
                if source.get("type") == "intrusion-set" and target.get("type") == "attack-pattern":
                    uses.add((target_id, source_id))
        return by_attack_id, mitigates, uses


def _attack_external_id(obj: dict[str, Any]) -> str | None:
    for reference in obj.get("external_references") or []:
        if reference.get("source_name") == "mitre-attack":
            return reference.get("external_id")
    return None


def _nvd_descriptions(record: dict[str, Any]) -> str:
    return " ".join(
        item.get("value", "")
        for item in record.get("descriptions", [])
        if item.get("lang") == "en"
    ).strip()


def _nvd_weaknesses(record: dict[str, Any]) -> set[str]:
    values: set[str] = set()
    for weakness in record.get("weaknesses", []):
        for description in weakness.get("description", []):
            value = str(description.get("value") or "")
            if value.startswith("CWE-"):
                values.add(value)
    return values


def _node_props(session, label: str, identifier: str) -> dict[str, Any]:
    row = session.run(
        f"MATCH (n:{label} {{id: $id}}) RETURN properties(n) AS props",
        id=identifier,
    ).single()
    return {} if row is None else dict(row["props"])


def _check(kind: str, identifier: str, ok: bool, detail: Any) -> dict[str, Any]:
    return {"kind": kind, "id": identifier, "ok": bool(ok), "detail": detail}


def _sample(session, label: str, size: int, seed: int) -> list[str]:
    rows = session.run(
        f"MATCH (n:{label}) RETURN n.id AS id ORDER BY id"
    ).data()
    identifiers = [row["id"] for row in rows if row["id"]]
    return random.Random(seed).sample(identifiers, min(size, len(identifiers)))


def _verify_cves(session, sources: Sources, count: int, seed: int) -> list[dict[str, Any]]:
    checks: list[dict[str, Any]] = []
    rows = session.run(
        "MATCH (c:CVE) WHERE coalesce(c.stub, false) = false "
        "AND c.description IS NOT NULL AND c.description <> '' "
        "RETURN c.id AS id ORDER BY c.id"
    ).data()
    identifiers = [row["id"] for row in rows]
    for cve_id in random.Random(seed).sample(identifiers, min(count, len(identifiers))):
        props = _node_props(session, "CVE", cve_id)
        record = sources.nvd.get(cve_id)
        raw_description = _nvd_descriptions(record) if record else ""
        description_ok = bool(record) and str(props.get("description") or "").strip() == raw_description
        source_ok = props.get("source") == "NVD" and str(props.get("source_url") or "").endswith(
            f"/{cve_id}"
        )
        kev_record = sources.kev.get(cve_id)
        kev_ok = bool(props.get("kev_status")) == bool(kev_record)
        epss_expected = sources.epss.get(cve_id)
        epss_actual = props.get("epss_score")
        epss_ok = epss_expected is None or (
            isinstance(epss_actual, (int, float))
            and abs(float(epss_actual) - epss_expected) < 1e-9
        )
        checks.append(
            _check(
                "CVE",
                cve_id,
                description_ok and source_ok and kev_ok and epss_ok,
                {
                    "nvd_record": bool(record),
                    "description_match": description_ok,
                    "source_ok": source_ok,
                    "kev_status_match": kev_ok,
                    "epss_match": epss_ok,
                    "epss_expected": epss_expected,
                    "epss_actual": epss_actual,
                },
            )
        )
    return checks


def _verify_cwes(session, sources: Sources, count: int, seed: int) -> list[dict[str, Any]]:
    checks: list[dict[str, Any]] = []
    for cwe_id in _sample(session, "CWE", count, seed):
        props = _node_props(session, "CWE", cwe_id)
        element = sources.cwe.get(cwe_id)
        expected_name = "" if element is None else element.get("Name") or ""
        name_ok = element is not None and props.get("name") == expected_name
        checks.append(
            _check(
                "CWE",
                cwe_id,
                name_ok,
                {
                    "name": props.get("name"),
                    "source_name": expected_name,
                    "name_match": name_ok,
                    "source_url": props.get("source_url"),
                },
            )
        )
    return checks


def _verify_capecs(session, sources: Sources, count: int, seed: int) -> list[dict[str, Any]]:
    checks: list[dict[str, Any]] = []
    for capec_id in _sample(session, "CAPEC", count, seed):
        props = _node_props(session, "CAPEC", capec_id)
        element = sources.capec.get(capec_id)
        expected_name = "" if element is None else element.get("Name") or ""
        name_ok = element is not None and props.get("name") == expected_name
        checks.append(
            _check(
                "CAPEC",
                capec_id,
                name_ok,
                {
                    "name": props.get("name"),
                    "source_name": expected_name,
                    "name_match": name_ok,
                    "source_url": props.get("source_url"),
                },
            )
        )
    return checks


def _verify_techniques(session, sources: Sources, count: int, seed: int) -> list[dict[str, Any]]:
    checks: list[dict[str, Any]] = []
    for technique_id in _sample(session, "Technique", count, seed):
        props = _node_props(session, "Technique", technique_id)
        element = sources.attack.get(technique_id)
        expected_name = "" if element is None else element.get("name") or ""
        name_ok = bool(element) and props.get("name") == expected_name
        checks.append(
            _check(
                "Technique",
                technique_id,
                name_ok,
                {
                    "name": props.get("name"),
                    "source_name": expected_name,
                    "name_match": name_ok,
                    "source_url": props.get("source_url"),
                },
            )
        )
    return checks


def _relationship_rows(session, rel_type: str, count: int, seed: int) -> list[dict[str, Any]]:
    rows = session.run(
        f"MATCH (a)-[r:{rel_type}]->(b) "
        "RETURN a.id AS source, b.id AS target, properties(r) AS props "
        "ORDER BY a.id, b.id"
    ).data()
    return random.Random(seed + sum(map(ord, rel_type))).sample(
        rows, min(count, len(rows))
    )


def _verify_has_weakness(session, sources: Sources, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        record = sources.nvd.get(row["source"])
        declared = _nvd_weaknesses(record) if record else set()
        ok = row["target"] in declared
        checks.append(
            _check(
                "HAS_WEAKNESS",
                f"{row['source']}->{row['target']}",
                ok,
                {
                    "declared_in_nvd": sorted(declared),
                    "source": row["props"].get("source"),
                    "confidence": row["props"].get("confidence"),
                },
            )
        )
    return checks


def _verify_exploited_by(session, sources: Sources, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        cwe_id, capec_id = row["source"], row["target"]
        declared = capec_id in sources.cwe_capec.get(cwe_id, set()) or cwe_id in sources.capec_cwe.get(
            capec_id, set()
        )
        checks.append(
            _check(
                "EXPLOITED_BY",
                f"{cwe_id}->{capec_id}",
                declared,
                {
                    "declared_in": row["props"].get("declared_in"),
                    "source": row["props"].get("source"),
                    "confidence": row["props"].get("confidence"),
                },
            )
        )
    return checks


def _verify_maps_to(session, sources: Sources, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        capec_id, technique_id = row["source"], row["target"]
        declared = technique_id in sources.capec_attack.get(capec_id, set())
        checks.append(
            _check(
                "MAPS_TO",
                f"{capec_id}->{technique_id}",
                declared,
                {
                    "declared_in": row["props"].get("declared_in"),
                    "source": row["props"].get("source"),
                    "confidence": row["props"].get("confidence"),
                },
            )
        )
    return checks


def _verify_mitigated_by(session, sources: Sources, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        technique_id, mitigation_id = row["source"], row["target"]
        declared = (technique_id, mitigation_id) in sources.attack_mitigates
        checks.append(
            _check(
                "MITIGATED_BY",
                f"{technique_id}->{mitigation_id}",
                declared,
                {
                    "source": row["props"].get("source"),
                    "confidence": row["props"].get("confidence"),
                    "evidence_present": bool(row["props"].get("evidence")),
                },
            )
        )
    return checks


def _verify_used_by(session, sources: Sources, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        technique_id, group_id = row["source"], row["target"]
        declared = (technique_id, group_id) in sources.attack_uses
        checks.append(
            _check(
                "USED_BY",
                f"{technique_id}->{group_id}",
                declared,
                {
                    "source": row["props"].get("source"),
                    "confidence": row["props"].get("confidence"),
                    "evidence_present": bool(row["props"].get("evidence")),
                },
            )
        )
    return checks


def _verify_affects(session, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    checks = []
    for row in rows:
        cve_id, package_id = row["source"], row["target"]
        source_url = str(row["props"].get("source_url") or "")
        osv_id = source_url.rsplit("/", 1)[-1]
        try:
            with httpx.Client(timeout=30.0) as client:
                response = client.get(f"https://api.osv.dev/v1/vulns/{osv_id}")
                response.raise_for_status()
                payload = response.json()
            identifiers = {str(payload.get("id", "")).upper()}
            identifiers.update(str(alias).upper() for alias in payload.get("aliases") or [])
            package = session.run(
                "MATCH (p:Package {id: $id}) RETURN properties(p) AS props",
                id=package_id,
            ).single()
            package_props = {} if package is None else dict(package["props"])
            package_names = {
                str(package_props.get("name") or ""),
                str(package_props.get("purl") or ""),
                package_id,
            }
            declared = cve_id.upper() in identifiers and any(
                (affected.get("package") or {}).get("name") in package_names
                or (affected.get("package") or {}).get("purl") in package_names
                for affected in payload.get("affected") or []
            )
            checks.append(
                _check(
                    "AFFECTS",
                    f"{cve_id}->{package_id}",
                    declared,
                    {
                        "osv_id": osv_id,
                        "osv_cve_declared": cve_id.upper() in identifiers,
                        "package_names": sorted(name for name in package_names if name),
                        "source": row["props"].get("source"),
                        "confidence": row["props"].get("confidence"),
                    },
                )
            )
        except Exception as exc:  # noqa: BLE001 - report the failure, do not hide it
            checks.append(
                _check(
                    "AFFECTS",
                    f"{cve_id}->{package_id}",
                    False,
                    {"osv_id": osv_id, "error": str(exc)},
                )
            )
    return checks


def verify() -> dict[str, Any]:
    settings = get_settings()
    driver = get_driver()
    sources = Sources()
    checks: list[dict[str, Any]] = []
    with driver.session(database=settings.neo4j_database) as session:
        checks.extend(_verify_cves(session, sources, 10, SAMPLE_SEED))
        checks.extend(_verify_cwes(session, sources, 5, SAMPLE_SEED + 1))
        checks.extend(_verify_capecs(session, sources, 5, SAMPLE_SEED + 2))
        checks.extend(_verify_techniques(session, sources, 5, SAMPLE_SEED + 3))
        checks.extend(
            _verify_has_weakness(
                session, sources, _relationship_rows(session, "HAS_WEAKNESS", 5, SAMPLE_SEED)
            )
        )
        checks.extend(
            _verify_exploited_by(
                session, sources, _relationship_rows(session, "EXPLOITED_BY", 5, SAMPLE_SEED)
            )
        )
        checks.extend(
            _verify_maps_to(
                session, sources, _relationship_rows(session, "MAPS_TO", 5, SAMPLE_SEED)
            )
        )
        checks.extend(
            _verify_mitigated_by(
                session, sources, _relationship_rows(session, "MITIGATED_BY", 5, SAMPLE_SEED)
            )
        )
        checks.extend(
            _verify_used_by(
                session, sources, _relationship_rows(session, "USED_BY", 5, SAMPLE_SEED)
            )
        )
        checks.extend(
            _verify_affects(
                session, _relationship_rows(session, "AFFECTS", 5, SAMPLE_SEED)
            )
        )
    driver.close()
    failed = [check for check in checks if not check["ok"]]
    return {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "seed": SAMPLE_SEED,
        "passed": not failed,
        "checks": len(checks),
        "failed_checks": len(failed),
        "details": checks,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", type=Path, default=None)
    args = parser.parse_args()
    report = verify()
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"JSON: {args.json}")
    for check in report["details"]:
        status = "PASS" if check["ok"] else "FAIL"
        print(f"[{status}] {check['kind']} {check['id']}")
        if not check["ok"]:
            print(json.dumps(check["detail"], indent=2, ensure_ascii=False))
    print(f"{report['checks'] - report['failed_checks']}/{report['checks']} checks passed")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
