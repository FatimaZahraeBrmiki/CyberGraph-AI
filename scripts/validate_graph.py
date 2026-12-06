"""Validate the ingested CyberGraph AI graph.

Run after every ingestion from the repository root:

    python scripts/validate_graph.py
    python scripts/validate_graph.py --json reports/graph-validation.json

Exit code 0 means every hard check passed. Informational checks (orphan
nodes, stub CVEs, sparse relationship types) are reported but do not fail the
run. Use ``--require-relationship-type`` to make a specific relationship type
mandatory for a deployment.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

PROJECT_DIR = Path(__file__).resolve().parent.parent
BACKEND_DIR = PROJECT_DIR / "backend"
sys.path.insert(0, str(BACKEND_DIR))

from app.config import get_settings  # noqa: E402
from app.db.neo4j_client import get_driver  # noqa: E402

REQUIRED_LABELS = ("CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group", "Package")
REQUIRED_RELATIONSHIPS = (
    "HAS_WEAKNESS",
    "EXPLOITED_BY",
    "MAPS_TO",
    "MITIGATED_BY",
    "USED_BY",
    "AFFECTS",
)
ID_PATTERNS = {
    "CVE": re.compile(r"^CVE-\d{4}-\d{4,}$"),
    "CWE": re.compile(r"^CWE-\d+$"),
    "CAPEC": re.compile(r"^CAPEC-\d+$"),
    "Technique": re.compile(r"^T\d{4}(?:\.\d{3})?$"),
    "Mitigation": re.compile(r"^M\d{4}$"),
    "Group": re.compile(r"^G\d{4}$"),
}
EMBEDDING_DIMENSIONS = 384
VECTOR_INDEX_LABEL = {
    "cve_embedding": "CVE",
    "cwe_embedding": "CWE",
    "capec_embedding": "CAPEC",
    "technique_embedding": "Technique",
    "mitigation_embedding": "Mitigation",
    "group_embedding": "Group",
}


class Report:
    def __init__(self) -> None:
        self.checks: list[dict[str, Any]] = []

    def add(
        self,
        name: str,
        ok: bool,
        detail: Any,
        *,
        severity: str = "error",
    ) -> None:
        self.checks.append(
            {"name": name, "ok": bool(ok), "severity": severity, "detail": detail}
        )

    @property
    def failed(self) -> list[dict[str, Any]]:
        return [
            check
            for check in self.checks
            if not check["ok"] and check["severity"] == "error"
        ]

    def to_dict(self) -> dict[str, Any]:
        return {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "passed": not self.failed,
            "failed_checks": len(self.failed),
            "checks": self.checks,
        }


def _scalar(session, query: str, **params: Any) -> Any:
    record = session.run(query, **params).single()
    return None if record is None else record[0]


def _rows(session, query: str, **params: Any) -> list[dict[str, Any]]:
    return session.run(query, **params).data()


def validate(session, require_relationship_types: tuple[str, ...]) -> Report:
    report = Report()

    # ---- node coverage -------------------------------------------------
    node_rows = _rows(
        session,
        "MATCH (n) UNWIND labels(n) AS label "
        "RETURN label, count(*) AS count ORDER BY label",
    )
    node_counts = {
        row["label"]: row["count"]
        for row in node_rows
        if row["label"] != "IngestionRun"
    }
    for label in REQUIRED_LABELS:
        count = node_counts.get(label, 0)
        report.add(
            f"node type {label} present",
            count > 0,
            {"label": label, "count": count},
        )

    # ---- relationships -------------------------------------------------
    rel_rows = _rows(
        session,
        "MATCH ()-[r]->() RETURN type(r) AS type, count(*) AS count ORDER BY type",
    )
    rel_counts = {row["type"]: row["count"] for row in rel_rows}
    for rel_type in sorted(set(REQUIRED_RELATIONSHIPS) | set(require_relationship_types)):
        count = rel_counts.get(rel_type, 0)
        report.add(
            f"relationship type {rel_type} present",
            count > 0,
            {"type": rel_type, "count": count},
        )

    missing_provenance = _rows(
        session,
        "MATCH ()-[r]->() WHERE r.source IS NULL OR r.source = '' "
        "OR r.confidence IS NULL OR r.confidence = '' "
        "RETURN type(r) AS type, count(*) AS count ORDER BY count DESC",
    )
    report.add(
        "all relationships carry source + confidence",
        not missing_provenance,
        missing_provenance,
    )

    empty_sources = _rows(
        session,
        "MATCH ()-[r]->() WHERE trim(toString(r.source)) = '' "
        "RETURN type(r) AS type, count(*) AS count",
    )
    report.add("relationship sources are non-empty", not empty_sources, empty_sources)

    # ---- identifiers ---------------------------------------------------
    duplicate_rows: list[dict[str, Any]] = []
    for label in REQUIRED_LABELS:
        duplicate_rows.extend(
            _rows(
                session,
                f"MATCH (n:{label}) WITH n.id AS id, count(*) AS count "
                "WHERE count > 1 RETURN $label AS label, id, count",
                label=label,
            )
        )
    report.add("no duplicate node IDs", not duplicate_rows, duplicate_rows)

    malformed: list[dict[str, Any]] = []
    for label, pattern in ID_PATTERNS.items():
        rows = _rows(
            session,
            f"MATCH (n:{label}) WHERE n.id IS NULL OR NOT n.id =~ $pattern "
            "RETURN n.id AS id LIMIT 20",
            pattern=pattern.pattern,
        )
        for row in rows:
            malformed.append({"label": label, "id": row["id"]})
    report.add("identifiers follow official formats", not malformed, malformed)

    null_ids = _rows(
        session,
        "MATCH (n) WHERE n.id IS NULL AND NOT n:IngestionRun "
        "RETURN labels(n)[0] AS label, count(*) AS count",
    )
    report.add("every graph entity has an id", not null_ids, null_ids)

    # ---- schema --------------------------------------------------------
    constraints = _rows(
        session,
        "SHOW CONSTRAINTS YIELD name, type, labelsOrTypes, properties "
        "RETURN name, type, labelsOrTypes, properties ORDER BY name",
    )
    constraint_labels = {
        label
        for row in constraints
        for label in (row.get("labelsOrTypes") or [])
    }
    missing_constraints = [label for label in REQUIRED_LABELS if label not in constraint_labels]
    report.add(
        "unique constraints exist for every required label",
        not missing_constraints,
        {"constraints": len(constraints), "missing_labels": missing_constraints},
    )

    indexes = _rows(
        session,
        "SHOW INDEXES YIELD name, type, labelsOrTypes, properties, state, "
        "indexProvider, options RETURN *",
    )
    fulltext = [row for row in indexes if row["type"] == "FULLTEXT"]
    report.add(
        "fulltext entity_text index ONLINE",
        any(
            row["name"] == "entity_text" and row["state"] == "ONLINE"
            for row in fulltext
        ),
        [
            {"name": row["name"], "state": row["state"]}
            for row in fulltext
        ],
    )

    vector_indexes = {row["name"]: row for row in indexes if row["type"] == "VECTOR"}
    vector_ok = True
    vector_detail: list[dict[str, Any]] = []
    for name, label in VECTOR_INDEX_LABEL.items():
        row = vector_indexes.get(name)
        state = None if row is None else row.get("state")
        options = (row or {}).get("options") or {}
        config = options.get("indexConfig") or {}
        dimensions = config.get("vector.dimensions")
        if dimensions is None and isinstance(config, dict):
            dimensions = config.get("vector_dimensions")
        online = state == "ONLINE"
        correct_dim = dimensions == EMBEDDING_DIMENSIONS
        vector_ok = vector_ok and online and correct_dim
        vector_detail.append(
            {
                "name": name,
                "label": label,
                "state": state,
                "dimensions": dimensions,
                "online": online,
                "dimensions_ok": correct_dim,
            }
        )
    report.add(
        "all six 384-dimensional vector indexes ONLINE",
        vector_ok,
        vector_detail,
    )

    # ---- embedding coverage -------------------------------------------
    embedded = _rows(
        session,
        "MATCH (n) WHERE n.embedding IS NOT NULL "
        "RETURN labels(n)[0] AS label, count(*) AS count ORDER BY label",
    )
    embed_counts = {row["label"]: row["count"] for row in embedded}
    coverage = {
        label: {
            "embedded": embed_counts.get(label, 0),
            "nodes": node_counts.get(label, 0),
        }
        for label in VECTOR_INDEX_LABEL.values()
    }
    missing_embeddings = {
        label: values
        for label, values in coverage.items()
        if values["nodes"] > 0 and values["embedded"] < values["nodes"]
    }
    report.add(
        "every vector-indexed node has an embedding",
        not missing_embeddings,
        coverage,
    )

    # ---- data quality (informational) ---------------------------------
    orphans = _rows(
        session,
        "MATCH (n) WHERE NOT (n)--() "
        "RETURN labels(n)[0] AS label, count(*) AS count ORDER BY count DESC",
    )
    report.add("orphan nodes (informational)", True, orphans, severity="info")

    stubs = _scalar(session, "MATCH (c:CVE {stub:true}) RETURN count(c)")
    report.add(
        "stub CVEs (KEV entries without NVD data, informational)",
        True,
        {"count": stubs or 0},
        severity="info",
    )

    unknown_confidence = _rows(
        session,
        "MATCH ()-[r]->() WHERE r.confidence IS NOT NULL "
        "RETURN DISTINCT r.confidence AS confidence ORDER BY confidence",
    )
    report.add(
        "confidence vocabulary",
        True,
        [row["confidence"] for row in unknown_confidence],
        severity="info",
    )

    return report


def spot_check_nvd(session, api_key: str) -> list[dict[str, Any]]:
    """Compare 10 random non-stub CVEs with the live NVD API.

    Network access is optional and intentionally opt-in because the official
    API is rate limited and may be unreachable in offline test environments.
    """
    import httpx

    rows = _rows(
        session,
        "MATCH (c:CVE) WHERE coalesce(c.stub,false) = false "
        "RETURN c.id AS id, c.cvss_score AS cvss, c.published AS published "
        "ORDER BY rand() LIMIT 10",
    )
    results: list[dict[str, Any]] = []
    headers = {"apiKey": api_key} if api_key else {}
    with httpx.Client(timeout=30, headers=headers) as client:
        for row in rows:
            response = client.get(
                "https://services.nvd.nist.gov/rest/json/cves/2.0",
                params={"cveId": row["id"]},
            )
            entry: dict[str, Any] = {"id": row["id"], "http_status": response.status_code}
            if response.status_code == 200:
                payload = response.json()
                vulnerabilities = payload.get("vulnerabilities") or []
                if vulnerabilities:
                    cve = vulnerabilities[0]["cve"]
                    entry["nvd_published"] = cve.get("published")
                    metrics = cve.get("metrics") or {}
                    scores = []
                    for key in ("cvssMetricV31", "cvssMetricV30", "cvssMetricV2"):
                        for metric in metrics.get(key, []):
                            score = (metric.get("cvssData") or {}).get("baseScore")
                            if score is not None:
                                scores.append(score)
                    entry["nvd_cvss"] = min(scores) if scores else None
                    entry["local_cvss"] = row["cvss"]
            results.append(entry)
    return results


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate the CyberGraph AI graph")
    parser.add_argument("--json", type=Path, help="write the complete report as JSON")
    parser.add_argument(
        "--require-relationship-type",
        action="append",
        default=[],
        help="extra relationship type that must exist (repeatable)",
    )
    parser.add_argument(
        "--spot-check-nvd",
        action="store_true",
        help="compare 10 random CVEs with the live NVD API (network required)",
    )
    args = parser.parse_args(argv)

    settings = get_settings()
    driver = get_driver()
    report: Report
    try:
        with driver.session(database=settings.neo4j_database) as session:
            report = validate(session, tuple(args.require_relationship_type))
            if args.spot_check_nvd:
                try:
                    spot = spot_check_nvd(session, settings.nvd_api_key or "")
                    report.add(
                        "NVD spot check (manual review required)",
                        True,
                        spot,
                        severity="info",
                    )
                except Exception as exc:  # noqa: BLE001 - offline is not a hard failure
                    report.add(
                        "NVD spot check unavailable",
                        True,
                        {"error": f"{type(exc).__name__}: {exc}"},
                        severity="info",
                    )
    finally:
        driver.close()

    print("CyberGraph AI graph validation")
    print("=" * 72)
    for check in report.checks:
        marker = "PASS" if check["ok"] else ("FAIL" if check["severity"] == "error" else "INFO")
        detail = check["detail"]
        detail_text = json.dumps(detail, ensure_ascii=False, default=str)
        if len(detail_text) > 300:
            detail_text = detail_text[:297] + "..."
        print(f"[{marker}] {check['name']}: {detail_text}")

    print("=" * 72)
    if report.failed:
        print(f"RESULT: FAIL ({len(report.failed)} hard check(s) failed)")
    else:
        print("RESULT: PASS (all hard checks passed)")

    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(
            json.dumps(report.to_dict(), indent=2, ensure_ascii=False),
            encoding="utf-8",
        )
        print(f"Report written to {args.json}")

    return 1 if report.failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
