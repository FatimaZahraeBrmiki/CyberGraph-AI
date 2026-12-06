"""Run the CyberGraph AI benchmark (Chapter 14.3).

The default mode is retrieval-only: it exercises the same Retriever,
GraphExpander and GraphService used by the API, measures Recall@10 / MRR and
verifies every frozen relationship, path and property against Neo4j. It writes
a per-question CSV plus a JSON summary.

    python backend/tests/eval/run_benchmark.py
    python backend/tests/eval/run_benchmark.py --strict --output reports/benchmark

Optional live chat checks (slow on CPU-only Ollama):

    python backend/tests/eval/run_benchmark.py --chat-ids q21 q22 q23 q24

Expected values in benchmark.yaml were frozen from Cypher at creation time.
The runner never edits the YAML; refresh it deliberately after a data update.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import re
import statistics
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import yaml

EVAL_DIR = Path(__file__).resolve().parent
BACKEND_DIR = EVAL_DIR.parents[1]
PROJECT_DIR = BACKEND_DIR.parent
sys.path.insert(0, str(BACKEND_DIR))

from app.config import get_settings  # noqa: E402
from app.db.neo4j_client import get_driver  # noqa: E402
from app.services.embedding import EmbeddingService  # noqa: E402
from app.services.query_processing import process  # noqa: E402
from app.services.retrieval import GraphService, Retriever  # noqa: E402
from app.services.traversal import GraphExpander  # noqa: E402

MARKER_RE = re.compile(r"\[E(\d+)\]")
IDENTIFIER_RE = re.compile(
    r"\b(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|M\d{4}|G\d{4})\b"
)

COUNT_QUERIES = {
    "epss_above_0_9": (
        "MATCH (c:CVE) WHERE c.epss_score > 0.9 RETURN count(c)"
    ),
    "kev_cwe_79": (
        "MATCH (c:CVE)-[:HAS_WEAKNESS]->(:CWE {id:'CWE-79'}) "
        "WHERE c.kev_status = true RETURN count(c)"
    ),
}


def _frac(hits: int, total: int) -> float | None:
    return None if total == 0 else hits / total


def _mean(values: list[float]) -> float | None:
    return None if not values else round(sum(values) / len(values), 4)


def _percentile(values: list[int], fraction: float) -> int | None:
    if not values:
        return None
    ordered = sorted(values)
    index = min(len(ordered) - 1, max(0, int(round(fraction * (len(ordered) - 1)))))
    return ordered[index]


def _edge_exists(session, source: str, target: str, rel_type: str | None) -> bool:
    type_clause = f":{rel_type}" if rel_type else ""
    query = (
        "MATCH (a)-[r" + type_clause + "]->(b) "
        "WHERE a.id = $source AND b.id = $target RETURN count(r) AS n"
    )
    row = session.run(query, source=source, target=target).single()
    return bool(row and row["n"])


def _shortest_chain(session, start: str, end: str | None, rel_types: list[str], max_depth: int) -> list[str] | None:
    type_clause = "|".join(rel_types)
    if end:
        query = (
            f"MATCH p=shortestPath((a {{id:$start}})-[:{type_clause}*1..{max_depth}]->"
            f"(b {{id:$end}})) RETURN [n IN nodes(p) | n.id] AS ids LIMIT 1"
        )
        row = session.run(query, start=start, end=end).single()
    else:
        query = (
            f"MATCH p=shortestPath((a {{id:$start}})-[:{type_clause}*1..{max_depth}]->"
            f"(:Technique)) RETURN [n IN nodes(p) | n.id] AS ids LIMIT 1"
        )
        row = session.run(query, start=start).single()
    return None if row is None else list(row["ids"])


def _property_ok(props: dict[str, Any], key: str, expected: Any) -> tuple[bool, Any]:
    if key.endswith("_contains"):
        actual_key = key[: -len("_contains")]
        actual = props.get(actual_key)
        return (
            isinstance(actual, str) and str(expected).lower() in actual.lower(),
            actual,
        )
    actual = props.get(key)
    if isinstance(expected, float) and isinstance(actual, (int, float)):
        return abs(float(actual) - expected) < 1e-9, actual
    return actual == expected, actual


def evaluate_question(
    item: dict[str, Any],
    session,
    graph: GraphService,
    retriever: Retriever,
    expander: GraphExpander,
    max_depth: int,
) -> dict[str, Any]:
    question = item["question"]
    processed = process(question)
    started = time.perf_counter()
    result: dict[str, Any] = {
        "id": item["id"],
        "category": item.get("category", "lookup"),
        "question": question,
        "query_type": processed.query_type,
        "notes": item.get("notes", ""),
        "seed_hits": 0,
        "seed_total": 0,
        "recall_at_10": None,
        "mrr": None,
        "traversal_hits": 0,
        "traversal_total": 0,
        "traversal_recall": None,
        "edges_ok": None,
        "paths_ok": None,
        "properties_ok": None,
        "counts_ok": None,
        "classification_ok": None,
        "no_path_ok": None,
        "no_direct_edge_ok": None,
        "gap_phrases_ok": None,
        "retrieved_seeds": [],
        "missing_seeds": [],
        "missing_traversal": [],
        "missing_gap_phrases": [],
        "failed_edges": [],
        "failed_properties": [],
        "failed_paths": [],
        "unknown_path_edges": [],
    }

    expected_type = item.get("expected_query_type")
    if expected_type:
        result["classification_ok"] = processed.query_type == expected_type
        result["latency_ms"] = int((time.perf_counter() - started) * 1000)
        return result

    expected_seeds = item.get("expected_seeds") or []
    expected_traversal = item.get("expected_traversal") or []
    expected_no_results = bool(item.get("expected_no_results"))

    seeds = retriever.retrieve(question).seeds
    retrieved = [seed.id for seed in seeds]
    result["retrieved_seeds"] = retrieved[:10]
    if expected_seeds:
        top10 = retrieved[:10]
        hits = [identifier for identifier in expected_seeds if identifier in top10]
        result["seed_hits"] = len(hits)
        result["seed_total"] = len(expected_seeds)
        result["recall_at_10"] = round(len(hits) / len(expected_seeds), 4)
        reciprocal = 0.0
        for rank, identifier in enumerate(retrieved, start=1):
            if identifier in expected_seeds:
                reciprocal = 1.0 / rank
                break
        result["mrr"] = round(reciprocal, 4)
        result["missing_seeds"] = [
            identifier for identifier in expected_seeds if identifier not in top10
        ]

    traversal = expander.expand(
        processed, seeds, max_depth=max_depth, include_derived=False
    )
    node_ids = set(traversal.nodes)
    result["traversal_nodes"] = len(traversal.nodes)
    result["traversal_edges"] = len(traversal.edges)
    result["traversal_gaps"] = len(traversal.gaps)
    gap_phrases = item.get("gap_phrases") or []
    if gap_phrases:
        gap_text = "\n".join(traversal.gaps or [])
        missing_gaps = [phrase for phrase in gap_phrases if phrase not in gap_text]
        result["gap_phrases_ok"] = not missing_gaps
        result["missing_gap_phrases"] = missing_gaps
    if expected_traversal:
        hits = [identifier for identifier in expected_traversal if identifier in node_ids]
        result["traversal_hits"] = len(hits)
        result["traversal_total"] = len(expected_traversal)
        result["traversal_recall"] = round(len(hits) / len(expected_traversal), 4)
        result["missing_traversal"] = [
            identifier for identifier in expected_traversal if identifier not in node_ids
        ]
    elif expected_no_results:
        unexpected = [
            node.id
            for node in traversal.nodes.values()
            if node.label in {"CVE"} and node.id not in set(expected_seeds)
        ]
        result["traversal_total"] = 0
        result["traversal_recall"] = 1.0 if not unexpected else 0.0
        if unexpected:
            result["missing_traversal"] = []

    # --- frozen properties ---------------------------------------------
    property_checks: list[bool] = []
    for entity_id, wanted in (item.get("expected_properties") or {}).items():
        try:
            entity = graph.entity(entity_id)
        except ValueError:
            entity = None
        props = dict(entity.properties) if entity else {}
        for key, expected in wanted.items():
            ok, actual = _property_ok(props, key, expected)
            property_checks.append(ok)
            if not ok:
                result["failed_properties"].append(
                    {"id": entity_id, "key": key, "expected": expected, "actual": actual}
                )
    result["properties_ok"] = all(property_checks) if property_checks else None

    # --- frozen edges ---------------------------------------------------
    edge_checks: list[bool] = []
    for edge in item.get("expected_edges") or []:
        ok = _edge_exists(session, edge["from"], edge["to"], edge.get("type"))
        edge_checks.append(ok)
        if not ok:
            result["failed_edges"].append(edge)
    result["edges_ok"] = all(edge_checks) if edge_checks else None

    # --- frozen paths ---------------------------------------------------
    path_checks: list[bool] = []
    for path in item.get("expected_paths") or []:
        if len(path) < 2:
            path_checks.append(False)
            continue
        chain_ok = True
        for source, target in zip(path, path[1:]):
            if not _edge_exists(session, source, target, None):
                chain_ok = False
                result["failed_paths"].append({"path": path, "missing_edge": [source, target]})
                break
        if chain_ok:
            # Exercise the same GraphService path call used by /api/graph/path.
            response = graph.path(path[0], path[-1], max_depth=min(max_depth, 5))
            returned = [
                [node.id for node in graph_path.nodes]
                for graph_path in response.paths
            ]
            chain_ok = path in returned
            if not chain_ok:
                result["failed_paths"].append(
                    {"path": path, "returned_lengths": [len(item) for item in returned]}
                )
            for graph_path in response.paths:
                for edge_ref, source_node, target_node in zip(
                    graph_path.edges, graph_path.nodes, graph_path.nodes[1:]
                ):
                    if not _edge_exists(
                        session, source_node.id, target_node.id, edge_ref.type
                    ):
                        result["unknown_path_edges"].append(
                            {
                                "from": source_node.id,
                                "to": target_node.id,
                                "type": edge_ref.type,
                            }
                        )
        path_checks.append(chain_ok)
    result["paths_ok"] = all(path_checks) if path_checks else None

    if item.get("expected_no_path"):
        chain = _shortest_chain(
            session,
            "CWE-502",
            None,
            ["EXPLOITED_BY", "MAPS_TO"],
            4,
        )
        result["no_path_ok"] = chain is None
        if chain:
            result["unknown_path_edges"].append({"unexpected_path": chain})

    if item.get("expected_no_direct_edge"):
        pair = expected_seeds
        if len(pair) == 2:
            row = session.run(
                "MATCH (a {id:$a})-[r]-(b {id:$b}) RETURN count(r) AS n",
                a=pair[0],
                b=pair[1],
            ).single()
            result["no_direct_edge_ok"] = bool(row and row["n"] == 0)

    # --- frozen counts --------------------------------------------------
    count_checks: list[bool] = []
    for key, expected in (item.get("expected_counts") or {}).items():
        query = COUNT_QUERIES.get(key)
        if query is None:
            count_checks.append(False)
            continue
        row = session.run(query).single()
        actual = int(row[0]) if row else None
        ok = actual == expected
        count_checks.append(ok)
        if not ok:
            result["failed_properties"].append(
                {"count": key, "expected": expected, "actual": actual}
            )
    result["counts_ok"] = all(count_checks) if count_checks else None

    result["latency_ms"] = int((time.perf_counter() - started) * 1000)
    return result


def chat_checks(
    item: dict[str, Any],
    base_url: str,
    api_key: str,
    timeout: float,
) -> dict[str, Any]:
    import httpx

    started = time.perf_counter()
    with httpx.Client(base_url=base_url, timeout=timeout) as client:
        response = client.post(
            "/api/chat",
            headers={"X-API-Key": api_key},
            json={"message": item["question"], "options": {"max_depth": 4}},
        )
    elapsed = int((time.perf_counter() - started) * 1000)
    row: dict[str, Any] = {
        "id": item["id"],
        "http_status": response.status_code,
        "latency_ms": elapsed,
    }
    if response.status_code != 200:
        row["error"] = response.text[:400]
        return row
    payload = response.json()
    answer = payload.get("answer_markdown") or ""
    cited_markers = {f"E{match.group(1)}" for match in MARKER_RE.finditer(answer)}
    citation_markers = {
        str(citation.get("marker")) for citation in payload.get("citations", [])
    }
    row.update(
        {
            "query_type": payload.get("query_type"),
            "answer": answer,
            "citations": sorted(citation_markers),
            "unknown_markers": sorted(cited_markers - citation_markers),
            "warnings": payload.get("warnings", []),
            "gaps": len(payload.get("gaps", [])),
            "paths": len(payload.get("graph_paths", [])),
        }
    )
    expected_phrases = [phrase.lower() for phrase in item.get("expected_phrases") or []]
    row["phrases_ok"] = (
        all(phrase in answer.lower() for phrase in expected_phrases)
        if expected_phrases
        else None
    )
    if item.get("expected_query_type"):
        row["classification_ok"] = payload.get("query_type") == item["expected_query_type"]
    answer_ids = set(IDENTIFIER_RE.findall(answer))
    row["identifiers_outside_evidence"] = sorted(
        identifier
        for identifier in answer_ids
        if identifier
        not in {
            citation.get("entity_id")
            for citation in payload.get("citations", [])
        }
    )
    return row


def summarise(rows: list[dict[str, Any]]) -> dict[str, Any]:
    latencies = [row["latency_ms"] for row in rows if row.get("latency_ms") is not None]
    recalls = [row["recall_at_10"] for row in rows if row.get("recall_at_10") is not None]
    mrrs = [row["mrr"] for row in rows if row.get("mrr") is not None]
    traversal = [
        row["traversal_recall"]
        for row in rows
        if row.get("traversal_recall") is not None
    ]
    edge_values = [row["edges_ok"] for row in rows if row.get("edges_ok") is not None]
    path_values = [row["paths_ok"] for row in rows if row.get("paths_ok") is not None]
    property_values = [
        row["properties_ok"] for row in rows if row.get("properties_ok") is not None
    ]
    count_values = [row["counts_ok"] for row in rows if row.get("counts_ok") is not None]
    classification = [
        row["classification_ok"]
        for row in rows
        if row.get("classification_ok") is not None
    ]
    no_path = [row["no_path_ok"] for row in rows if row.get("no_path_ok") is not None]
    no_direct = [
        row["no_direct_edge_ok"]
        for row in rows
        if row.get("no_direct_edge_ok") is not None
    ]
    gap_phrases = [
        row["gap_phrases_ok"]
        for row in rows
        if row.get("gap_phrases_ok") is not None
    ]
    unknown_path_edges = sum(len(row.get("unknown_path_edges") or []) for row in rows)

    def pass_rate(values: list[bool]) -> float | None:
        return None if not values else round(sum(1 for value in values if value) / len(values), 4)

    return {
        "questions": len(rows),
        "entity_recall_at_10": _mean(recalls),
        "mrr": _mean(mrrs),
        "traversal_coverage": _mean(traversal),
        "edge_verification_pass_rate": pass_rate(edge_values),
        "path_verification_pass_rate": pass_rate(path_values),
        "property_verification_pass_rate": pass_rate(property_values),
        "count_verification_pass_rate": pass_rate(count_values),
        "classification_pass_rate": pass_rate(classification),
        "no_path_pass_rate": pass_rate(no_path),
        "no_direct_edge_pass_rate": pass_rate(no_direct),
        "gap_phrase_pass_rate": pass_rate(gap_phrases),
        "unverified_returned_path_edges": unknown_path_edges,
        "latency_ms_p50": _percentile(latencies, 0.50),
        "latency_ms_p95": _percentile(latencies, 0.95),
        "latency_ms_mean": round(statistics.mean(latencies), 1) if latencies else None,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="CyberGraph AI benchmark runner")
    parser.add_argument(
        "--benchmark",
        type=Path,
        default=EVAL_DIR / "benchmark.yaml",
        help="benchmark YAML file",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=PROJECT_DIR / "reports" / "benchmark",
        help="output prefix (writes .csv and .json)",
    )
    parser.add_argument("--max-depth", type=int, default=4)
    parser.add_argument(
        "--no-vector",
        action="store_true",
        help="disable semantic retrieval (fulltext + explicit IDs only)",
    )
    parser.add_argument(
        "--strict",
        action="store_true",
        help="exit non-zero when Recall@10 < target or a verification fails",
    )
    parser.add_argument(
        "--chat-ids",
        nargs="*",
        default=[],
        help="question IDs to also test against a running /api/chat",
    )
    parser.add_argument("--base-url", default="http://127.0.0.1:8000")
    parser.add_argument("--api-key", default=os.environ.get("APP_API_KEY", ""))
    parser.add_argument("--chat-timeout", type=float, default=900.0)
    args = parser.parse_args(argv)

    benchmark = yaml.safe_load(args.benchmark.read_text(encoding="utf-8"))
    questions = benchmark.get("questions") or []
    if len(questions) < 20:
        print(f"ERROR: benchmark has {len(questions)} questions; Chapter 14 requires at least 20")
        return 2

    settings = get_settings()
    driver = get_driver()
    embedding = None if args.no_vector else EmbeddingService()
    rows: list[dict[str, Any]] = []
    try:
        with driver.session(database=settings.neo4j_database) as session:
            graph = GraphService(driver)
            retriever = Retriever(driver, embedding)
            expander = GraphExpander(driver)
            for item in questions:
                row = evaluate_question(
                    item, session, graph, retriever, expander, args.max_depth
                )
                rows.append(row)
                status = "PASS"
                problems = []
                for key in (
                    "recall_at_10",
                    "traversal_recall",
                    "edges_ok",
                    "paths_ok",
                    "properties_ok",
                    "counts_ok",
                    "classification_ok",
                    "no_path_ok",
                    "no_direct_edge_ok",
                ):
                    value = row.get(key)
                    if value is False or (key == "recall_at_10" and value is not None and value < 1.0):
                        problems.append(key)
                if problems:
                    status = "WARN:" + ",".join(problems)
                print(
                    f"{row['id']:>4} {row['category']:<15} {status:<35} "
                    f"seeds {row['seed_hits']}/{row['seed_total']} "
                    f"traversal {row['traversal_hits']}/{row['traversal_total']} "
                    f"{row['latency_ms']}ms"
                )
    finally:
        driver.close()

    summary = summarise(rows)
    payload = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "benchmark": str(args.benchmark),
        "graph_snapshot": benchmark.get("graph_snapshot", {}),
        "summary": summary,
        "questions": rows,
    }

    args.output.parent.mkdir(parents=True, exist_ok=True)
    csv_path = args.output.with_suffix(".csv")
    json_path = args.output.with_suffix(".json")
    fieldnames = [
        "id",
        "category",
        "question",
        "query_type",
        "seed_hits",
        "seed_total",
        "recall_at_10",
        "mrr",
        "traversal_hits",
        "traversal_total",
        "traversal_recall",
        "edges_ok",
        "paths_ok",
        "properties_ok",
        "counts_ok",
        "classification_ok",
        "no_path_ok",
        "no_direct_edge_ok",
        "gap_phrases_ok",
        "latency_ms",
        "missing_seeds",
        "missing_traversal",
        "missing_gap_phrases",
        "failed_edges",
        "failed_properties",
        "failed_paths",
        "unknown_path_edges",
        "notes",
    ]
    with csv_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    json_path.write_text(
        json.dumps(payload, indent=2, ensure_ascii=False, default=str),
        encoding="utf-8",
    )

    print("-" * 72)
    for key, value in summary.items():
        print(f"{key}: {value}")
    print(f"CSV:  {csv_path}")
    print(f"JSON: {json_path}")

    if args.chat_ids:
        if not args.api_key:
            print("ERROR: --chat-ids requires APP_API_KEY in the environment or --api-key")
            return 2
        chat_rows = [
            chat_checks(
                item,
                args.base_url,
                args.api_key,
                args.chat_timeout,
            )
            for item in questions
            if item["id"] in set(args.chat_ids)
        ]
        chat_csv = args.output.with_name(args.output.name + "-chat.csv")
        chat_json = args.output.with_name(args.output.name + "-chat.json")
        with chat_csv.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(
                handle,
                fieldnames=[
                    "id",
                    "http_status",
                    "latency_ms",
                    "query_type",
                    "citations",
                    "unknown_markers",
                    "warnings",
                    "gaps",
                    "paths",
                    "phrases_ok",
                    "classification_ok",
                    "identifiers_outside_evidence",
                    "answer",
                    "error",
                ],
                extrasaction="ignore",
            )
            writer.writeheader()
            writer.writerows(chat_rows)
        chat_json.write_text(
            json.dumps(chat_rows, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        print(f"Chat CSV:  {chat_csv}")
        print(f"Chat JSON: {chat_json}")
        for row in chat_rows:
            print(
                f"chat {row['id']}: HTTP {row.get('http_status')} "
                f"phrases_ok={row.get('phrases_ok')} "
                f"unknown_markers={row.get('unknown_markers')}"
            )

    if args.strict:
        failures = []
        target = float(benchmark.get("entity_recall_target", 0.8))
        if summary["entity_recall_at_10"] is not None and summary["entity_recall_at_10"] < target:
            failures.append(
                f"Recall@10 {summary['entity_recall_at_10']} < {target}"
            )
        for row in rows:
            for key in (
                "edges_ok",
                "paths_ok",
                "properties_ok",
                "counts_ok",
                "classification_ok",
                "no_path_ok",
                "no_direct_edge_ok",
                "gap_phrases_ok",
            ):
                if row.get(key) is False:
                    failures.append(f"{row['id']} {key} failed")
            if row.get("unknown_path_edges"):
                failures.append(f"{row['id']} returned unverified path edges")
        if args.chat_ids:
            for row in chat_rows:
                if row.get("http_status") != 200:
                    failures.append(f"chat {row['id']} HTTP {row.get('http_status')}")
                for key in ("phrases_ok", "classification_ok"):
                    if row.get(key) is False:
                        failures.append(f"chat {row['id']} {key} failed")
                if row.get("unknown_markers"):
                    failures.append(
                        f"chat {row['id']} returned unknown citation markers"
                    )
        if failures:
            print("STRICT FAILURES:")
            for failure in failures:
                print(" -", failure)
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
