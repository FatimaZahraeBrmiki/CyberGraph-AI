"""Bounded, seed-type-aware graph expansion.

The traversal only follows the official attack-chain relationship types. Groups
and mitigations are never used as hubs to reach unrelated techniques.
"""
from __future__ import annotations

import logging
from collections import defaultdict
from typing import Any

from neo4j import Driver

from app.config import get_settings
from app.db.neo4j_client import node_to_dict, rel_to_dict
from app.models.evidence import (
    AnalyticsFact,
    EdgeEvidence,
    NodeEvidence,
    PathEvidence,
    Seed,
    TraversalResult,
)
from app.services.query_processing import ProcessedQuery

logger = logging.getLogger(__name__)

CHAIN = ["HAS_WEAKNESS", "EXPLOITED_BY", "MAPS_TO"]


def _node_evidence(node: Any) -> NodeEvidence:
    props = node_to_dict(node)
    return NodeEvidence(
        id=props["id"],
        label=props["_label"],
        name=props.get("name") or props["id"],
        properties={k: v for k, v in props.items() if not k.startswith("_") and k != "embedding"},
    )


def _edge_evidence(rel: Any, source_label: str, target_label: str) -> EdgeEvidence:
    props = rel_to_dict(rel)
    return EdgeEvidence(
        type=rel.type,
        source_id=props.get("_source_id", ""),
        source_label=source_label,
        target_id=props.get("_target_id", ""),
        target_label=target_label,
        source=props.get("source"),
        confidence=props.get("confidence"),
        properties={k: v for k, v in props.items() if k not in {"_source_id", "_target_id"}},
    )


class GraphExpander:
    def __init__(self, driver: Driver) -> None:
        self.driver = driver
        self.settings = get_settings()

    def expand(
        self,
        processed: ProcessedQuery,
        seeds: list[Seed],
        *,
        max_depth: int = 4,
        include_derived: bool = False,
    ) -> TraversalResult:
        max_depth = max(1, min(max_depth, 5))
        with self.driver.session(database=self.settings.neo4j_database) as session:
            result = session.execute_read(
                self._expand_tx, processed, seeds, max_depth, include_derived
            )
        return result

    # ------------------------------------------------------------------
    def _expand_tx(self, tx, processed, seeds, max_depth, include_derived):
        result = TraversalResult(seeds=seeds)
        for seed in seeds:
            try:
                node = NodeEvidence(
                    id=seed.id,
                    label=seed.label,
                    name=seed.properties.get("name") or seed.id,
                    properties={k: v for k, v in seed.properties.items() if k != "embedding"},
                )
                result.add_node(node, self.settings.max_nodes)
            except Exception:  # noqa: BLE001
                logger.exception("Could not add seed %s", seed.id)

        # Analytics answers (aggregations such as "top techniques by
        # mitigations") must be included before broad seed expansion can use up
        # the node budget; they are the direct answer to the question.
        analytics = processed.flags.get("analytics") or {}
        if analytics:
            try:
                self._analytics(tx, result, analytics)
            except Exception:  # noqa: BLE001
                logger.exception("Analytics query failed")

        for seed in seeds:
            if len(result.nodes) >= self.settings.max_nodes:
                result.truncated = True
                break
            try:
                if seed.label == "CVE":
                    self._from_cve(tx, result, seed.id, max_depth)
                elif seed.label == "CWE":
                    self._from_cwe(tx, result, seed.id, max_depth)
                elif seed.label == "CAPEC":
                    self._from_capec(tx, result, seed.id, max_depth)
                elif seed.label == "Technique":
                    self._from_technique(tx, result, seed.id, max_depth)
                elif seed.label == "Mitigation":
                    self._from_mitigation(tx, result, seed.id, max_depth)
                elif seed.label == "Group":
                    self._from_group(tx, result, seed.id, max_depth)
                elif seed.label == "Package":
                    self._from_package(tx, result, seed.id, max_depth)
            except Exception:  # noqa: BLE001 - a single bad seed must not kill the answer
                logger.exception("Expansion failed for %s %s", seed.label, seed.id)
                result.gaps.append(f"Graph expansion was incomplete for {seed.id}")

        self._finalize_gaps(result, processed)
        self._build_paths(result)
        if result.truncated:
            result.gaps.append(
                f"Traversal stopped at the {self.settings.max_nodes}-node safety cap; some connected facts may be missing."
            )
        return result

    # --- node / edge helpers -------------------------------------------
    def _add_node(self, result: TraversalResult, node: Any) -> NodeEvidence | None:
        evidence = _node_evidence(node)
        if result.add_node(evidence, self.settings.max_nodes):
            return evidence
        return None

    def _add_edge(
        self,
        result: TraversalResult,
        rel: Any,
        source_id: str,
        source_label: str,
        target_id: str,
        target_label: str,
    ) -> None:
        props = rel_to_dict(rel)
        result.add_edge(
            EdgeEvidence(
                type=rel.type,
                source_id=source_id,
                source_label=source_label,
                target_id=target_id,
                target_label=target_label,
                source=props.get("source"),
                confidence=props.get("confidence"),
                properties=props,
            )
        )

    # --- chain helpers --------------------------------------------------
    def _cwes_for_cve(self, tx, result, cve_id: str) -> list[str]:
        rows = tx.run(
            """
            MATCH (c:CVE {id: $id})-[r:HAS_WEAKNESS]->(w:CWE)
            RETURN w AS node, r ORDER BY w.id LIMIT 20
            """,
            id=cve_id,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], cve_id, "CVE", row["node"]["id"], "CWE")
                ids.append(row["node"]["id"])
        return ids

    def _capecs_for_cwes(self, tx, result, cwe_ids: list[str], depth_left: int) -> list[str]:
        if not cwe_ids or depth_left <= 0:
            return []
        rows = tx.run(
            """
            UNWIND $ids AS wid
            MATCH (w:CWE {id: wid})-[r:EXPLOITED_BY]->(p:CAPEC)
            RETURN w.id AS source_id, p AS node, r
            ORDER BY p.id LIMIT 40
            """,
            ids=cwe_ids,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["source_id"], "CWE", row["node"]["id"], "CAPEC")
                ids.append(row["node"]["id"])
        return ids

    def _techniques_for_capecs(self, tx, result, capec_ids: list[str], depth_left: int) -> list[str]:
        if not capec_ids or depth_left <= 0:
            return []
        rows = tx.run(
            """
            UNWIND $ids AS pid
            MATCH (p:CAPEC {id: pid})-[r:MAPS_TO]->(t:Technique)
            RETURN p.id AS source_id, t AS node, r
            ORDER BY t.id LIMIT 50
            """,
            ids=capec_ids,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["source_id"], "CAPEC", row["node"]["id"], "Technique")
                ids.append(row["node"]["id"])
        return ids

    def _forward_from_techniques(self, tx, result, technique_ids: list[str], depth_left: int) -> None:
        if not technique_ids or depth_left <= 0:
            return
        mitigations = tx.run(
            """
            UNWIND $ids AS tid
            MATCH (t:Technique {id: tid})-[r:MITIGATED_BY]->(m:Mitigation)
            RETURN t.id AS source_id, m AS node, r
            ORDER BY m.id LIMIT 80
            """,
            ids=technique_ids,
        )
        for row in mitigations:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["source_id"], "Technique", row["node"]["id"], "Mitigation")
        groups = tx.run(
            """
            UNWIND $ids AS tid
            MATCH (t:Technique {id: tid})-[r:USED_BY]->(g:Group)
            RETURN t.id AS source_id, g AS node, r
            ORDER BY g.id LIMIT 80
            """,
            ids=technique_ids,
        )
        for row in groups:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["source_id"], "Technique", row["node"]["id"], "Group")

    def _cvess_for_cwes(self, tx, result, cwe_ids: list[str], depth_left: int) -> list[str]:
        if not cwe_ids or depth_left <= 0:
            return []
        rows = tx.run(
            """
            UNWIND $ids AS wid
            MATCH (c:CVE)-[r:HAS_WEAKNESS]->(w:CWE {id: wid})
            RETURN w.id AS target_id, c AS node, r
            ORDER BY coalesce(c.kev_status, false) DESC, coalesce(c.epss_score, 0.0) DESC,
                     coalesce(c.cvss_score, 0.0) DESC
            LIMIT 30
            """,
            ids=cwe_ids,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "CVE", row["target_id"], "CWE")
                ids.append(row["node"]["id"])
        return ids

    def _cwes_for_capecs(self, tx, result, capec_ids: list[str]) -> list[str]:
        if not capec_ids:
            return []
        rows = tx.run(
            """
            UNWIND $ids AS pid
            MATCH (w:CWE)-[r:EXPLOITED_BY]->(p:CAPEC {id: pid})
            RETURN p.id AS target_id, w AS node, r ORDER BY w.id LIMIT 20
            """,
            ids=capec_ids,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "CWE", row["target_id"], "CAPEC")
                ids.append(row["node"]["id"])
        return ids

    def _capecs_for_techniques(self, tx, result, technique_ids: list[str]) -> list[str]:
        if not technique_ids:
            return []
        rows = tx.run(
            """
            UNWIND $ids AS tid
            MATCH (p:CAPEC)-[r:MAPS_TO]->(t:Technique {id: tid})
            RETURN t.id AS target_id, p AS node, r ORDER BY p.id LIMIT 30
            """,
            ids=technique_ids,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "CAPEC", row["target_id"], "Technique")
                ids.append(row["node"]["id"])
        return ids

    def _packages_for_cve(self, tx, result, cve_id: str) -> None:
        rows = tx.run(
            """
            MATCH (c:CVE {id: $id})-[r:AFFECTS]->(p:Package)
            RETURN p AS node, r ORDER BY p.id LIMIT 30
            """,
            id=cve_id,
        )
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], cve_id, "CVE", row["node"]["id"], "Package")

    def _techniques_for_mitigation(self, tx, result, mitigation_id: str) -> list[str]:
        rows = tx.run(
            """
            MATCH (t:Technique)-[r:MITIGATED_BY]->(m:Mitigation {id: $id})
            RETURN t AS node, r ORDER BY t.id LIMIT 40
            """,
            id=mitigation_id,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "Technique", mitigation_id, "Mitigation")
                ids.append(row["node"]["id"])
        return ids

    def _techniques_for_group(self, tx, result, group_id: str) -> list[str]:
        rows = tx.run(
            """
            MATCH (t:Technique)-[r:USED_BY]->(g:Group {id: $id})
            RETURN t AS node, r ORDER BY t.id LIMIT 100
            """,
            id=group_id,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "Technique", group_id, "Group")
                ids.append(row["node"]["id"])
        return ids

    def _cves_for_package(self, tx, result, package_id: str) -> list[str]:
        rows = tx.run(
            """
            MATCH (c:CVE)-[r:AFFECTS]->(p:Package {id: $id})
            RETURN c AS node, r ORDER BY coalesce(c.kev_status, false) DESC,
                     coalesce(c.epss_score, 0.0) DESC LIMIT 20
            """,
            id=package_id,
        )
        ids = []
        for row in rows:
            if self._add_node(result, row["node"]):
                self._add_edge(result, row["r"], row["node"]["id"], "CVE", package_id, "Package")
                ids.append(row["node"]["id"])
        return ids

    # --- seed-specific traversals --------------------------------------
    def _from_cve(self, tx, result, cve_id: str, depth: int) -> None:
        # Direct CVE properties (affected packages) are small, question-local
        # facts and take precedence over the much larger weakness chain.
        self._packages_for_cve(tx, result, cve_id)
        cwes = self._cwes_for_cve(tx, result, cve_id)
        capecs = self._capecs_for_cwes(tx, result, cwes, depth - 1)
        techniques = self._techniques_for_capecs(tx, result, capecs, depth - 2)
        self._forward_from_techniques(tx, result, techniques, depth - 3)

    def _from_cwe(self, tx, result, cwe_id: str, depth: int) -> None:
        capecs = self._capecs_for_cwes(tx, result, [cwe_id], depth - 1)
        techniques = self._techniques_for_capecs(tx, result, capecs, depth - 2)
        self._forward_from_techniques(tx, result, techniques, depth - 3)
        self._cvess_for_cwes(tx, result, [cwe_id], 1)

    def _from_capec(self, tx, result, capec_id: str, depth: int) -> None:
        techniques = self._techniques_for_capecs(tx, result, [capec_id], 1)
        self._forward_from_techniques(tx, result, techniques, depth - 1)
        cwes = self._cwes_for_capecs(tx, result, [capec_id])
        self._cvess_for_cwes(tx, result, cwes, depth - 1)

    def _from_technique(self, tx, result, technique_id: str, depth: int) -> None:
        self._forward_from_techniques(tx, result, [technique_id], depth - 1)
        capecs = self._capecs_for_techniques(tx, result, [technique_id])
        cwes = self._cwes_for_capecs(tx, result, capecs)
        self._cvess_for_cwes(tx, result, cwes, 1)

    def _from_mitigation(self, tx, result, mitigation_id: str, depth: int) -> None:
        techniques = self._techniques_for_mitigation(tx, result, mitigation_id)
        self._forward_from_techniques(tx, result, techniques, depth - 1)

    def _from_group(self, tx, result, group_id: str, depth: int) -> None:
        techniques = self._techniques_for_group(tx, result, group_id)
        self._forward_from_techniques(tx, result, techniques, 1)

    def _from_package(self, tx, result, package_id: str, depth: int) -> None:
        cves = self._cves_for_package(tx, result, package_id)
        for cve_id in cves[:10]:
            if len(result.nodes) >= self.settings.max_nodes:
                result.truncated = True
                break
            cwes = self._cwes_for_cve(tx, result, cve_id)
            capecs = self._capecs_for_cwes(tx, result, cwes, depth - 1)
            techniques = self._techniques_for_capecs(tx, result, capecs, depth - 2)
            self._forward_from_techniques(tx, result, techniques, max(0, depth - 3))

    # --- analytics ------------------------------------------------------
    def _analytics(self, tx, result, analytics: dict[str, Any]) -> None:
        kind = analytics.get("kind")
        if kind == "epss_above":
            threshold = float(analytics.get("threshold", 0.9))
            rows = tx.run(
                """
                MATCH (c:CVE)
                WHERE c.epss_score IS NOT NULL AND c.epss_score >= $threshold
                RETURN c AS node ORDER BY c.epss_score DESC LIMIT 25
                """,
                threshold=threshold,
            )
            for row in rows:
                self._add_node(result, row["node"])
            facts = [
                {
                    "id": row["node"]["id"],
                    "epss_score": row["node"].get("epss_score"),
                    "epss_percentile": row["node"].get("epss_percentile"),
                    "kev_status": row["node"].get("kev_status"),
                }
                for row in rows
            ]
            result.analytics.append(
                AnalyticsFact(
                    title=f"CVEs with EPSS >= {threshold} (top {len(facts)} by score)",
                    rows=facts,
                    cypher_label="EPSS filter",
                )
            )
        elif kind == "top_mitigation_techniques":
            rows = tx.run(
                """
                MATCH (t:Technique)-[r:MITIGATED_BY]->(:Mitigation)
                RETURN t AS node, count(r) AS mitigations
                ORDER BY mitigations DESC, t.id LIMIT 15
                """
            )
            for row in rows:
                self._add_node(result, row["node"])
            facts = [
                {
                    "id": row["node"]["id"],
                    "name": row["node"].get("name"),
                    "mitigations": row["mitigations"],
                }
                for row in rows
            ]
            result.analytics.append(
                AnalyticsFact(
                    title="Techniques with the most ATT&CK mitigations",
                    rows=facts,
                    cypher_label="aggregation",
                )
            )

    # --- gaps and paths -------------------------------------------------
    def _finalize_gaps(self, result: TraversalResult, processed: ProcessedQuery) -> None:
        by_source: dict[str, list[EdgeEvidence]] = defaultdict(list)
        for edge in result.edges:
            by_source[edge.source_id].append(edge)

        cves = [node for node in result.nodes.values() if node.label == "CVE"]
        cwes = [node for node in result.nodes.values() if node.label == "CWE"]
        capecs = [node for node in result.nodes.values() if node.label == "CAPEC"]
        techniques = [node for node in result.nodes.values() if node.label == "Technique"]

        if processed.ids:
            for cve in cves:
                if not any(edge.type == "HAS_WEAKNESS" for edge in by_source.get(cve.id, [])):
                    result.gaps.append(
                        f"No CWE weakness is mapped from {cve.id} in the loaded NVD data."
                    )
        for cwe in cwes:
            if not any(edge.type == "EXPLOITED_BY" for edge in by_source.get(cwe.id, [])):
                result.gaps.append(
                    f"No CAPEC attack pattern is mapped from {cwe.id} in the loaded CWE/CAPEC data."
                )
        for capec in capecs:
            if not any(edge.type == "MAPS_TO" for edge in by_source.get(capec.id, [])):
                result.gaps.append(
                    f"No ATT&CK technique is mapped from {capec.id} in the loaded CAPEC/ATT&CK data."
                )
        if processed.flags.get("wants_mitigations"):
            for technique in techniques:
                if not any(edge.type == "MITIGATED_BY" for edge in by_source.get(technique.id, [])):
                    result.gaps.append(
                        f"No ATT&CK mitigation is mapped to {technique.id} in the loaded data."
                    )
        if processed.flags.get("wants_groups"):
            for technique in techniques:
                if not any(edge.type == "USED_BY" for edge in by_source.get(technique.id, [])):
                    result.gaps.append(
                        f"No threat group is reported using {technique.id} in the loaded data."
                    )

    def _build_paths(self, result: TraversalResult) -> None:
        adjacency: dict[str, dict[str, list[EdgeEvidence]]] = defaultdict(lambda: defaultdict(list))
        for edge in result.edges:
            adjacency[edge.source_id][edge.type].append(edge)

        def follow(start: str, edge_types: list[str]) -> list[PathEvidence]:
            paths: list[PathEvidence] = []

            def walk(current: str, nodes: list[NodeEvidence], edges: list[EdgeEvidence]) -> None:
                next_edges = [edge for edge_type in edge_types for edge in adjacency.get(current, {}).get(edge_type, [])]
                if not next_edges:
                    if len(nodes) >= 2:
                        paths.append(PathEvidence(nodes=list(nodes), edges=list(edges), note="partial path"))
                    return
                for edge in next_edges:
                    target = result.nodes.get(edge.target_id)
                    if not target:
                        continue
                    if target.id in {node.id for node in nodes}:
                        continue
                    walk(target.id, nodes + [target], edges + [edge])
                    if len(paths) >= self.settings.max_paths * 8:
                        return

            start_node = result.nodes.get(start)
            if start_node:
                walk(start, [start_node], [])
            return paths

        paths: list[PathEvidence] = []
        for cve in [node for node in result.nodes.values() if node.label == "CVE"]:
            paths.extend(follow(cve.id, CHAIN))
        for seed in result.seeds:
            if seed.label == "CWE":
                paths.extend(follow(seed.id, ["EXPLOITED_BY", "MAPS_TO"]))
            elif seed.label == "CAPEC":
                paths.extend(follow(seed.id, ["MAPS_TO"]))
        # Deduplicate by chain, prefer longer multi-hop chains, and cap.
        seen: set[tuple[str, ...]] = set()
        unique: list[PathEvidence] = []
        for path in paths:
            key = tuple(node.id for node in path.nodes)
            if len(key) < 2 or key in seen:
                continue
            seen.add(key)
            unique.append(path)
        unique.sort(key=lambda path: (-len(path.nodes), tuple(node.id for node in path.nodes)))
        result.paths = unique[: self.settings.max_paths]
