"""Vector + fulltext retrieval and read-only graph query services."""
from __future__ import annotations

import logging
import re
import threading
import time
from dataclasses import dataclass, field
from typing import Any

from neo4j import Driver
from neo4j.exceptions import DriverError, Neo4jError

from app.config import get_settings
from app.db.neo4j_client import node_to_dict, rel_to_dict
from app.ingestion.download import manifest_summary
from app.ingestion.loaders import latest_ingestion
from app.models.api import (
    EntityResponse,
    GraphEdgeRef,
    GraphNodeRef,
    GraphPathModel,
    PathResponse,
    RelationshipModel,
    RelatedNode,
    SearchResponse,
    SearchResult,
    SourceRef,
    StatisticsResponse,
)
from app.models.evidence import Seed
from app.services.embedding import EmbeddingService, EmbeddingUnavailable
from app.services.query_processing import process

logger = logging.getLogger(__name__)

VECTOR_INDEXES = {
    "CVE": "cve_embedding",
    "CWE": "cwe_embedding",
    "CAPEC": "capec_embedding",
    "Technique": "technique_embedding",
    "Mitigation": "mitigation_embedding",
    "Group": "group_embedding",
}
LABELS = ("CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group", "Package")
PATH_RELATIONSHIPS = ["HAS_WEAKNESS", "EXPLOITED_BY", "MAPS_TO", "MITIGATED_BY", "USED_BY", "AFFECTS"]
LUCENE_SPECIAL = re.compile(r'([+\-&|!(){}\[\]^"~*?:\\/])')


class GraphUnavailable(RuntimeError):
    pass


@dataclass
class RetrievalResult:
    seeds: list[Seed] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    vector_used: bool = False
    fulltext_used: bool = False


def _sanitize_lucene(text: str) -> str:
    text = text.strip()
    if not text:
        return ""
    return LUCENE_SPECIAL.sub(r"\\\1", text)


def label_for_id(identifier: str) -> str | None:
    identifier = identifier.strip().upper()
    if re.fullmatch(r"CVE-\d{4}-\d{4,}", identifier):
        return "CVE"
    if re.fullmatch(r"CWE-\d+", identifier):
        return "CWE"
    if re.fullmatch(r"CAPEC-\d+", identifier):
        return "CAPEC"
    if re.fullmatch(r"T\d{4}(?:\.\d{3})?", identifier):
        return "Technique"
    if re.fullmatch(r"M\d{4}", identifier):
        return "Mitigation"
    if re.fullmatch(r"G\d{4}", identifier):
        return "Group"
    if identifier.startswith("PKG:") or ":" in identifier or "/" in identifier:
        return "Package"
    return None


def _strip_embedding(props: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in props.items() if key != "embedding"}


class Retriever:
    def __init__(self, driver: Driver, embedding: EmbeddingService | None = None) -> None:
        self.driver = driver
        self.embedding = embedding
        self.settings = get_settings()

    def retrieve(self, message: str, *, max_seeds: int | None = None) -> RetrievalResult:
        processed = process(message)
        result = RetrievalResult()
        limit = max_seeds or self.settings.max_seeds
        scores: dict[str, dict[str, Any]] = {}

        with self.driver.session(database=self.settings.neo4j_database) as session:
            # 1. Explicit IDs always win.
            for identifier, label in processed.ids:
                row = session.execute_read(self._fetch_node, label, identifier)
                if row:
                    scores[identifier] = {
                        "id": identifier,
                        "label": row["_label"],
                        "props": _strip_embedding(row),
                        "score": 1.0,
                        "reason": "explicit ID",
                    }

            # 2. Fulltext (works even when no embedding model is installed).
            # A missing index fails the whole transaction at commit time, so the
            # failure must be handled here rather than only inside _fulltext.
            try:
                fulltext_hits = session.execute_read(self._fulltext, processed.search_text)
            except (Neo4jError, DriverError) as exc:
                logger.warning("Fulltext retrieval unavailable: %s", exc)
                result.warnings.append("fulltext_search_unavailable")
                fulltext_hits = []
            if fulltext_hits:
                result.fulltext_used = True
                max_score = max((hit["score"] for hit in fulltext_hits), default=1.0) or 1.0
                for hit in fulltext_hits:
                    score = 0.60 + 0.20 * min(hit["score"] / max_score, 1.0)
                    self._merge(scores, hit, score, "fulltext")

            # 3. Vector search across all six indexed labels.
            if self.embedding is not None:
                try:
                    query_vector = self.embedding.embed_query(processed.search_text)
                except EmbeddingUnavailable as exc:
                    logger.warning("Vector retrieval disabled: %s", exc)
                    result.warnings.append("vector_search_unavailable")
                else:
                    for label in VECTOR_INDEXES:
                        try:
                            hits = session.execute_read(
                                self._vector_query, label, query_vector, self.settings.vector_k_per_index
                            )
                        except (Neo4jError, GraphUnavailable) as exc:
                            logger.warning("Vector index %s unavailable: %s", label, exc)
                            if "vector_search_unavailable" not in result.warnings:
                                result.warnings.append("vector_search_unavailable")
                            continue
                        result.vector_used = result.vector_used or bool(hits)
                        for hit in hits:
                            if hit["score"] >= self.settings.vector_threshold:
                                self._merge(scores, hit, float(hit["score"]), "vector")

        wants_kev = processed.flags.get("wants_kev")
        if wants_kev:
            for item in scores.values():
                if item["label"] == "CVE" and item["props"].get("kev_status"):
                    item["score"] = min(1.0, item["score"] + 0.08)

        ordered = sorted(scores.values(), key=lambda item: item["score"], reverse=True)
        explicit_count = sum(1 for item in ordered if item["reason"] == "explicit ID")
        cap = max(limit, explicit_count)
        result.seeds = [
            Seed(
                id=item["id"],
                label=item["label"],
                score=round(float(item["score"]), 4),
                reason=item["reason"],
                properties=item["props"],
            )
            for item in ordered[:cap]
        ]
        return result

    @staticmethod
    def _merge(scores: dict[str, dict[str, Any]], hit: dict[str, Any], score: float, reason: str) -> None:
        identifier = hit["id"]
        existing = scores.get(identifier)
        if existing:
            if score > existing["score"]:
                existing["score"] = score
                existing["reason"] = reason
            elif reason not in existing["reason"]:
                existing["reason"] = f"{existing['reason']}+{reason}"
        else:
            scores[identifier] = {
                "id": identifier,
                "label": hit["label"],
                "props": _strip_embedding(hit["props"]),
                "score": score,
                "reason": reason,
            }

    @staticmethod
    def _fetch_node(tx, label: str, identifier: str) -> dict[str, Any] | None:
        if label not in LABELS:
            return None
        record = tx.run(f"MATCH (n:{label} {{id: $id}}) RETURN n", id=identifier).single()
        return node_to_dict(record["n"]) if record else None

    def _fulltext(self, tx, query: str) -> list[dict[str, Any]]:
        sanitized = _sanitize_lucene(query)
        if not sanitized:
            return []
        try:
            result = tx.run(
                """
                CALL db.index.fulltext.queryNodes('entity_text', $search, {limit: 40})
                YIELD node, score
                RETURN node, score
                """,
                search=sanitized,
            )
            hits = []
            for record in result:
                node = record["node"]
                props = node_to_dict(node)
                hits.append(
                    {
                        "id": props["id"],
                        "label": props["_label"],
                        "props": props,
                        "score": float(record["score"]),
                    }
                )
            return hits
        except Neo4jError as exc:
            logger.warning("Fulltext query failed: %s", exc)
            return []

    @staticmethod
    def _vector_query(tx, label: str, vector: list[float], k: int) -> list[dict[str, Any]]:
        index = VECTOR_INDEXES[label]
        result = tx.run(
            f"""
            CALL db.index.vector.queryNodes('{index}', $k, $vector)
            YIELD node, score
            RETURN node, score
            """,
            k=k,
            vector=vector,
        )
        hits = []
        for record in result:
            props = node_to_dict(record["node"])
            hits.append(
                {
                    "id": props["id"],
                    "label": props["_label"],
                    "props": props,
                    "score": float(record["score"]),
                }
            )
        return hits


class GraphService:
    """Read-only operations used by the API and by tests."""

    def __init__(self, driver: Driver, embedding: EmbeddingService | None = None) -> None:
        self.driver = driver
        self.embedding = embedding
        self.settings = get_settings()
        self._stats_cache: tuple[float, StatisticsResponse] | None = None
        self._stats_lock = threading.Lock()

    # --- search ---------------------------------------------------------
    def search(self, query: str, type_filter: str | None = None, limit: int = 10) -> SearchResponse:
        if type_filter and type_filter not in LABELS:
            raise ValueError("invalid entity type")
        scores: dict[str, SearchResult] = {}
        processed = process(query)
        search_text = processed.search_text or query
        with self.driver.session(database=self.settings.neo4j_database) as session:
            normalized = query.strip().upper()
            exact: list[tuple[str, str]] = []
            label = label_for_id(normalized)
            if label:
                exact.append((normalized, label))
            for identifier, id_label in processed.ids:
                if identifier not in {item[0] for item in exact}:
                    exact.append((identifier, id_label))
            for identifier, id_label in exact:
                if type_filter and type_filter != id_label:
                    continue
                row = session.execute_read(Retriever._fetch_node, id_label, identifier)
                if row:
                    scores[row["id"]] = SearchResult(
                        id=row["id"],
                        type=row["_label"],
                        name=row.get("name"),
                        snippet=(row.get("description") or "")[:240] or None,
                        score=1.0,
                    )
            retriever = Retriever(self.driver)
            sanitized = _sanitize_lucene(search_text)
            if sanitized:
                try:
                    hits = session.execute_read(retriever._fulltext, search_text)
                except (Neo4jError, DriverError) as exc:
                    # Missing fulltext index on an not-yet-ingested database: an
                    # empty result set is more useful than a 500 and preserves
                    # the response contract.
                    logger.warning("Fulltext search unavailable: %s", exc)
                    hits = []
                max_score = max((hit["score"] for hit in hits), default=1.0) or 1.0
                for hit in hits:
                    if type_filter and hit["label"] != type_filter:
                        continue
                    score = 0.55 + 0.35 * min(hit["score"] / max_score, 1.0)
                    self._merge_search(scores, hit, score)
            if self.embedding is not None:
                try:
                    query_vector = self.embedding.embed_query(search_text)
                except EmbeddingUnavailable as exc:
                    logger.warning("Vector search unavailable: %s", exc)
                else:
                    for vector_label in VECTOR_INDEXES:
                        if type_filter and type_filter != vector_label:
                            continue
                        try:
                            hits = session.execute_read(
                                Retriever._vector_query,
                                vector_label,
                                query_vector,
                                self.settings.vector_k_per_index,
                            )
                        except (Neo4jError, GraphUnavailable) as exc:
                            logger.warning("Vector search index %s unavailable: %s", vector_label, exc)
                            continue
                        for hit in hits:
                            if hit["score"] >= self.settings.vector_threshold:
                                # Semantic hits rank below exact matches and strong
                                # fulltext matches but can still surface entities
                                # whose wording differs from the query.
                                score = 0.50 + 0.35 * min(max(float(hit["score"]), 0.0), 1.0)
                                self._merge_search(scores, hit, score)
        ordered = sorted(scores.values(), key=lambda item: item.score, reverse=True)
        return SearchResponse(results=ordered[:limit])

    @staticmethod
    def _merge_search(scores: dict[str, SearchResult], hit: dict[str, Any], score: float) -> None:
        identifier = hit["id"]
        if identifier in scores:
            scores[identifier].score = max(scores[identifier].score, round(score, 4))
            return
        props = hit["props"]
        scores[identifier] = SearchResult(
            id=identifier,
            type=hit["label"],
            name=props.get("name"),
            snippet=(props.get("description") or "")[:240] or None,
            score=round(score, 4),
        )

    # --- entity ---------------------------------------------------------
    def entity(self, entity_id: str) -> EntityResponse | None:
        label = label_for_id(entity_id)
        if not label:
            raise ValueError("invalid entity identifier")
        with self.driver.session(database=self.settings.neo4j_database) as session:
            record = session.run(
                f"MATCH (n:{label} {{id: $id}}) RETURN n", id=entity_id
            ).single()
            if not record:
                return None
            node = record["n"]
            props = node_to_dict(node)
            rows = list(
                session.run(
                    f"""
                    MATCH (n:{label} {{id: $id}})-[r]->(m)
                    RETURN type(r) AS type, 'out' AS direction, m AS node, r AS rel
                    UNION ALL
                    MATCH (n:{label} {{id: $id}})<-[r]-(m)
                    RETURN type(r) AS type, 'in' AS direction, m AS node, r AS rel
                    LIMIT 101
                    """,
                    id=entity_id,
                )
            )
        relationships: list[RelationshipModel] = []
        sources: dict[str, SourceRef] = {}
        source_url = props.get("source_url")
        if source_url:
            sources[source_url] = SourceRef(name=str(props.get("source") or label), url=source_url)
        truncated = len(rows) > 100
        for row in rows[:100]:
            target = node_to_dict(row["node"])
            rel = rel_to_dict(row["rel"])
            evidence = rel.get("evidence") or rel.get("declared_in")
            # CWE/CAPEC relationships store a list of upstream taxonomy names;
            # the API model exposes a single human-readable evidence string.
            if isinstance(evidence, (list, tuple, set)):
                evidence = ", ".join(str(item) for item in evidence)
            elif evidence is not None and not isinstance(evidence, str):
                evidence = str(evidence)
            relationships.append(
                RelationshipModel(
                    type=row["type"],
                    direction=row["direction"],
                    target=RelatedNode(
                        id=target["id"],
                        type=target["_label"],
                        name=target.get("name"),
                    ),
                    source=rel.get("source"),
                    confidence=rel.get("confidence"),
                    evidence=evidence,
                )
            )
            target_url = target.get("source_url")
            if target_url and target_url not in sources:
                sources[target_url] = SourceRef(name=str(target.get("source") or target["_label"]), url=target_url)
        properties = {key: value for key, value in props.items() if not key.startswith("_")}
        properties.pop("embedding", None)
        return EntityResponse(
            id=props["id"],
            type=props["_label"],
            name=props.get("name"),
            description=props.get("description"),
            properties=properties,
            relationships=relationships,
            sources=list(sources.values()),
            truncated=truncated,
        )

    # --- path -----------------------------------------------------------
    def has_direct_relationship(self, from_id: str, to_id: str) -> bool:
        """True only when an explicit, single-hop edge exists in either direction."""
        with self.driver.session(database=self.settings.neo4j_database) as session:
            row = session.run(
                "MATCH (a {id: $from})-[r]-(b {id: $to}) RETURN count(r) AS n",
                {"from": from_id, "to": to_id},
            ).single()
        return bool(row and row["n"] > 0)

    def path(self, from_id: str, to_id: str, max_depth: int = 4) -> PathResponse:
        from_label = label_for_id(from_id)
        to_label = label_for_id(to_id)
        if not from_label or not to_label:
            raise ValueError("invalid path endpoint")
        if not 1 <= max_depth <= 5:
            raise ValueError("max_depth must be between 1 and 5")
        relationships = "|".join(PATH_RELATIONSHIPS)
        query = f"""
        MATCH p = allShortestPaths((a:{from_label} {{id: $from}})-[:{relationships}*1..{max_depth}]-(b:{to_label} {{id: $to}}))
        RETURN p
        LIMIT 10
        """
        with self.driver.session(database=self.settings.neo4j_database) as session:
            records = list(session.run(query, **{"from": from_id, "to": to_id}))
        paths: list[GraphPathModel] = []
        seen: set[tuple[str, ...]] = set()
        for record in records:
            path = record["p"]
            node_ids = tuple(node["id"] for node in path.nodes)
            if node_ids in seen:
                continue
            seen.add(node_ids)
            nodes = [GraphNodeRef(id=node["id"], type=next(iter(node.labels), "Unknown")) for node in path.nodes]
            edges = []
            for rel in path.relationships:
                rel_props = rel_to_dict(rel)
                edges.append(
                    GraphEdgeRef(
                        type=rel.type,
                        source=rel_props.get("source"),
                        confidence=rel_props.get("confidence"),
                    )
                )
            paths.append(GraphPathModel(nodes=nodes, edges=edges))
        return PathResponse(paths=paths, truncated=len(records) >= 10)

    # --- statistics -----------------------------------------------------
    def statistics(self, use_cache: bool = True) -> StatisticsResponse:
        with self._stats_lock:
            if use_cache and self._stats_cache and time.time() - self._stats_cache[0] < 60:
                return self._stats_cache[1]
        with self.driver.session(database=self.settings.neo4j_database) as session:
            node_rows = session.run(
                "MATCH (n) UNWIND labels(n) AS label RETURN label, count(*) AS count ORDER BY label"
            ).data()
            rel_rows = session.run(
                "MATCH ()-[r]->() RETURN type(r) AS type, count(*) AS count ORDER BY type"
            ).data()
            latest = latest_ingestion(session)
        nodes = {row["label"]: row["count"] for row in node_rows if row["label"] != "IngestionRun"}
        relationships = {row["type"]: row["count"] for row in rel_rows}
        sources = []
        try:
            seen = set()
            for entry in manifest_summary():
                source = entry.get("source")
                if source and source not in seen:
                    seen.add(source)
                    sources.append(
                        {
                            "name": source,
                            "version_or_date": entry.get("downloaded_at"),
                            "sha256": entry.get("sha256"),
                        }
                    )
        except Exception:  # noqa: BLE001 - statistics must remain available
            logger.exception("manifest summary failed")
        response = StatisticsResponse(
            nodes=nodes,
            relationships=relationships,
            last_ingestion=(latest or {}).get("finished_at") if latest else None,
            sources=sources,
            models={
                "llm": self.settings.ollama_model,
                "embedding": self.settings.embedding_model,
            },
        )
        with self._stats_lock:
            self._stats_cache = (time.time(), response)
        return response

    def invalidate_statistics(self) -> None:
        with self._stats_lock:
            self._stats_cache = None

    # --- health helpers -------------------------------------------------
    def vector_index_names(self) -> list[str]:
        with self.driver.session(database=self.settings.neo4j_database) as session:
            rows = session.run(
                "SHOW INDEXES YIELD name, type, state WHERE type = 'VECTOR' RETURN name, state ORDER BY name"
            ).data()
        return [row["name"] for row in rows]

    def ping(self) -> bool:
        try:
            with self.driver.session(database=self.settings.neo4j_database) as session:
                session.run("RETURN 1").consume()
            return True
        except Exception:  # noqa: BLE001
            return False
