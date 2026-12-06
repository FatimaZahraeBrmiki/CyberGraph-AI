"""Idempotent Cypher batch loaders.

Every relationship written here carries ``source`` and ``confidence``.
Relationship endpoints that do not exist are not created; callers report them
as unresolved references.
"""
from __future__ import annotations

import json
import logging
from typing import Any, Iterable, Sequence

from neo4j import Session

from app.config import get_settings
from app.services.node_text import node_text

logger = logging.getLogger(__name__)

NODE_LABELS = {"CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group", "Package"}
VECTOR_LABELS = ("CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group")


def batched(rows: Sequence[dict[str, Any]], size: int = 500) -> Iterable[list[dict[str, Any]]]:
    for index in range(0, len(rows), size):
        yield list(rows[index : index + size])


def _run_batches(
    session: Session,
    query: str,
    rows: Sequence[dict[str, Any]],
    batch_size: int = 500,
) -> int:
    total = 0

    def work(tx, batch):
        result = tx.run(query, rows=batch)
        record = result.single()
        return int(record["n"]) if record and record.get("n") is not None else len(batch)

    for batch in batched(rows, batch_size):
        total += session.execute_write(work, batch)
    return total


def _node_rows(label: str, models: Sequence[Any], source: str) -> list[dict[str, Any]]:
    rows = []
    for model in models:
        props = model.model_dump() if hasattr(model, "model_dump") else dict(model)
        props["name"] = props.get("name") or props.get("id")
        props["source"] = source
        props["text_for_embedding"] = node_text(label, props)
        rows.append(props)
    return rows


_NODE_QUERY = """
UNWIND $rows AS r
MERGE (n:%s {id: r.id})
WITH n, r, n.text_for_embedding AS previous
SET n += r
SET n.ingested_at = datetime()
FOREACH (_ IN CASE WHEN previous IS NULL OR previous <> r.text_for_embedding THEN [1] ELSE [] END |
  SET n.embedding = null
)
RETURN count(n) AS n
"""


def load_cwe(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "CWE", _node_rows("CWE", models, "MITRE CWE"))


def load_capec(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "CAPEC", _node_rows("CAPEC", models, "MITRE CAPEC"))


def load_techniques(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "Technique", _node_rows("Technique", models, "MITRE ATT&CK"))


def load_mitigations(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "Mitigation", _node_rows("Mitigation", models, "MITRE ATT&CK"))


def load_groups(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "Group", _node_rows("Group", models, "MITRE ATT&CK"))


def load_cves(session: Session, models: Sequence[Any]) -> int:
    rows = _node_rows("CVE", models, "NVD")
    for row in rows:
        row["stub"] = False
    query = _NODE_QUERY % "CVE"
    # Mark real NVD records as non-stubs after the generic upsert.
    query = query.replace("RETURN count(n) AS n", "SET n.stub = false\nRETURN count(n) AS n")
    return _run_batches(session, query, rows)


def load_packages(session: Session, models: Sequence[Any]) -> int:
    return _run_batches(session, _NODE_QUERY % "Package", _node_rows("Package", models, "OSV"))


def load_has_weakness(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (c:CVE {id: r.cve})
    MATCH (w:CWE {id: r.cwe})
    MERGE (c)-[x:HAS_WEAKNESS]->(w)
    SET x.source = 'NVD', x.confidence = 'official', x.source_url = r.source_url,
        x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_exploited_by(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (w:CWE {id: r.cwe})
    MATCH (p:CAPEC {id: r.capec})
    MERGE (w)-[x:EXPLOITED_BY]->(p)
    SET x.source = r.source, x.confidence = 'official',
        x.declared_in = r.declared_in, x.source_url = r.source_url,
        x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_maps_to(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (p:CAPEC {id: r.capec})
    MATCH (t:Technique {id: r.technique})
    MERGE (p)-[x:MAPS_TO]->(t)
    SET x.source = r.source, x.confidence = 'official',
        x.declared_in = r.declared_in, x.source_url = r.source_url,
        x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_mitigates(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (t:Technique {id: r.technique})
    MATCH (m:Mitigation {id: r.mitigation})
    MERGE (t)-[x:MITIGATED_BY]->(m)
    SET x.source = 'MITRE ATT&CK', x.confidence = 'official',
        x.evidence = r.evidence, x.source_url = r.source_url,
        x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_uses(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (t:Technique {id: r.technique})
    MATCH (g:Group {id: r.group})
    MERGE (t)-[x:USED_BY]->(g)
    SET x.source = 'MITRE ATT&CK', x.confidence = 'official',
        x.evidence = r.evidence, x.source_url = r.source_url,
        x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_affects(session: Session, rows: Sequence[dict[str, Any]]) -> int:
    query = """
    UNWIND $rows AS r
    MATCH (c:CVE {id: r.cve})
    MATCH (p:Package {id: r.package_id})
    MERGE (c)-[x:AFFECTS]->(p)
    SET x.source = 'OSV', x.confidence = 'official', x.ranges = r.ranges,
        x.source_url = r.source_url, x.ingested_at = datetime()
    RETURN count(x) AS n
    """
    return _run_batches(session, query, rows)


def load_kev(session: Session, records: Sequence[Any]) -> int:
    rows = []
    for record in records:
        props = record.model_dump()
        rows.append(
            {
                "id": props["cve_id"],
                "name": props["cve_id"],
                "source_url": props["source_url"],
                "kev_date_added": props.get("date_added"),
                "kev_due_date": props.get("due_date"),
                "kev_required_action": props.get("required_action"),
                "kev_vendor": props.get("vendor_project"),
                "kev_product": props.get("product"),
                "kev_vulnerability_name": props.get("name"),
                "kev_ransomware": (props.get("known_ransomware_campaign_use") or "").lower() == "known",
                "kev_ransomware_status": props.get("known_ransomware_campaign_use"),
            }
        )
    query = """
    UNWIND $rows AS r
    MERGE (c:CVE {id: r.id})
    ON CREATE SET c.name = r.id, c.description = '', c.source = 'CISA KEV',
                  c.source_url = r.source_url, c.stub = true,
                  c.text_for_embedding = r.id + '. Known exploited vulnerability.',
                  c.ingested_at = datetime()
    SET c.kev_status = true, c.kev_date_added = r.kev_date_added,
        c.kev_due_date = r.kev_due_date, c.kev_required_action = r.kev_required_action,
        c.kev_vendor = r.kev_vendor, c.kev_product = r.kev_product,
        c.kev_vulnerability_name = r.kev_vulnerability_name,
        c.kev_ransomware = r.kev_ransomware,
        c.kev_ransomware_status = r.kev_ransomware_status, c.kev_source_url = r.source_url
    RETURN count(c) AS n
    """
    return _run_batches(session, query, rows)


def load_epss(session: Session, records: Sequence[Any]) -> int:
    rows = [
        {
            "id": record.cve_id,
            "epss_score": record.score,
            "epss_percentile": record.percentile,
            "epss_date": record.date,
        }
        for record in records
    ]
    query = """
    UNWIND $rows AS r
    MATCH (c:CVE {id: r.id})
    SET c.epss_score = r.epss_score, c.epss_percentile = r.epss_percentile,
        c.epss_date = r.epss_date
    RETURN count(c) AS n
    """
    return _run_batches(session, query, rows)


def fetch_loaded_cve_ids(session: Session, limit: int | None = None) -> list[str]:
    # Non-stub NVD records first, then by severity/exploitation signals. This
    # makes a limited OSV run cover the most relevant CVEs (e.g. Log4Shell).
    query = (
        "MATCH (c:CVE) RETURN c.id AS id "
        "ORDER BY coalesce(c.stub, false) ASC, coalesce(c.cvss_score, 0.0) DESC, "
        "c.kev_status DESC, c.id"
    )
    if limit:
        query += " LIMIT $limit"
        rows = session.run(query, limit=limit).data()
    else:
        rows = session.run(query).data()
    return [row["id"] for row in rows]


def get_last_nvd_sync(session: Session) -> str | None:
    record = session.run(
        """
        MATCH (r:IngestionRun)
        WHERE r.last_nvd_sync IS NOT NULL
        RETURN r.last_nvd_sync AS sync
        ORDER BY r.finished_at DESC
        LIMIT 1
        """
    ).single()
    return record["sync"] if record else None


def load_ingestion_run(session: Session, run: dict[str, Any]) -> None:
    query = """
    MERGE (r:IngestionRun {run_id: $run_id})
    SET r.status = $status, r.sources = $sources, r.stats = $stats,
        r.error = $error, r.started_at = datetime($started_at),
        r.finished_at = datetime($finished_at),
        r.last_nvd_sync = $last_nvd_sync
    """
    session.execute_write(
        lambda tx: tx.run(
            query,
            run_id=run["run_id"],
            status=run["status"],
            sources=run.get("sources", []),
            stats=json.dumps(run.get("stats", {}), sort_keys=True, default=str),
            error=run.get("error"),
            started_at=run["started_at"],
            finished_at=run["finished_at"],
            last_nvd_sync=run.get("last_nvd_sync"),
        ).consume()
    )


def get_ingestion_run(session: Session, run_id: str) -> dict[str, Any] | None:
    record = session.run(
        """
        MATCH (r:IngestionRun {run_id: $run_id})
        RETURN r {.*, started_at: toString(r.started_at), finished_at: toString(r.finished_at)} AS run
        """,
        run_id=run_id,
    ).single()
    if not record:
        return None
    run = dict(record["run"])
    try:
        run["stats"] = json.loads(run.get("stats") or "{}")
    except json.JSONDecodeError:
        run["stats"] = {}
    return run


def latest_ingestion(session: Session) -> dict[str, Any] | None:
    record = session.run(
        """
        MATCH (r:IngestionRun)
        RETURN r {.*, started_at: toString(r.started_at), finished_at: toString(r.finished_at)} AS run
        ORDER BY r.finished_at DESC
        LIMIT 1
        """
    ).single()
    if not record:
        return None
    run = dict(record["run"])
    try:
        run["stats"] = json.loads(run.get("stats") or "{}")
    except json.JSONDecodeError:
        run["stats"] = {}
    return run
