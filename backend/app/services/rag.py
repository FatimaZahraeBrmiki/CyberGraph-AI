"""Graph RAG orchestration (query -> retrieval -> expansion -> LLM -> citations)."""
from __future__ import annotations

import logging
import time
import uuid
from typing import Any

from starlette.concurrency import run_in_threadpool

from app.config import get_settings
from app.models.api import (
    ChatResponse,
    GraphEdgeRef,
    GraphNodeRef,
    GraphPathModel,
    Timings,
)
from app.models.evidence import (
    EdgeEvidence,
    NodeEvidence,
    PathEvidence,
    Seed,
    TraversalResult,
)
from app.services.citations import (
    CitationCheck,
    EvidenceBuilder,
    EvidenceBundle,
    validate_citations,
)
from app.services.llm import (
    INJECTION_ANSWER,
    NO_EVIDENCE_ANSWER,
    OUT_OF_SCOPE_ANSWER,
    REFUSAL_ANSWER,
    LLMUnavailable,
    OllamaClient,
)
from app.services.query_processing import ProcessedQuery, process
from app.services.retrieval import GraphService, Retriever
from app.services.traversal import GraphExpander

logger = logging.getLogger(__name__)


class RAGService:
    def __init__(
        self,
        retriever: Retriever,
        expander: GraphExpander,
        graph: GraphService,
        llm: OllamaClient,
    ) -> None:
        self.retriever = retriever
        self.expander = expander
        self.graph = graph
        self.llm = llm
        self.settings = get_settings()

    async def answer(
        self,
        message: str,
        conversation_id: str | None = None,
        max_depth: int = 4,
        include_derived: bool = False,
    ) -> ChatResponse:
        conversation = conversation_id or str(uuid.uuid4())
        processed = process(message)

        if processed.query_type == "safety":
            return self._fixed(conversation, REFUSAL_ANSWER, processed, gap=None)
        if processed.query_type == "injection":
            return self._fixed(conversation, INJECTION_ANSWER, processed, gap=None)
        if processed.out_of_scope:
            return self._fixed(conversation, OUT_OF_SCOPE_ANSWER, processed, gap=None)

        # Attribution trap: the schema has no Group->CVE edge. If the user asks
        # whether a group is involved with a CVE and no direct edge exists,
        # state that explicitly instead of letting shared techniques imply
        # attribution.
        pair = self._group_cve_pair(processed)
        if pair and processed.flags.get("wants_association"):
            group_id, cve_id = pair
            if not self.graph.has_direct_relationship(group_id, cve_id):
                answer = (
                    f"## Answer\n"
                    f"The loaded graph has **not established** a direct association between "
                    f"{group_id} and {cve_id}. CyberGraph AI reports an association only when "
                    f"the graph contains an explicit edge; a shared technique or attack pattern "
                    f"is an inference, not evidence of involvement.\n\n"
                    f"## Limits\n"
                    f"No Group-to-CVE relationship type exists in the schema. Any overlap through "
                    f"techniques and CAPEC patterns must be treated as a derived hypothesis, not attribution."
                )
                return self._fixed(
                    conversation,
                    answer,
                    processed,
                    gap=(
                        f"No direct relationship exists between {group_id} and {cve_id} "
                        f"in the loaded graph."
                    ),
                )

        started = time.perf_counter()
        if processed.query_type == "path" and len(processed.ids) >= 2:
            traversal = await run_in_threadpool(
                self._path_traversal, processed, max_depth
            )
        else:
            retrieval = await run_in_threadpool(self.retriever.retrieve, message)
            retrieval_ms = int((time.perf_counter() - started) * 1000)
            expanded = time.perf_counter()
            traversal = await run_in_threadpool(
                self.expander.expand,
                processed,
                retrieval.seeds,
                max_depth=max_depth,
                include_derived=include_derived,
            )
            expansion_ms = int((time.perf_counter() - expanded) * 1000)
            traversal.gaps = list(dict.fromkeys(retrieval.warnings + traversal.gaps))
            retrieval_warnings = retrieval.warnings
            # Build context in the worker thread to keep the event loop free.
            bundle = await run_in_threadpool(
                EvidenceBuilder().build, traversal, message, processed
            )
            generation_ms = 0
            generation_started = time.perf_counter()
            if not bundle.items:
                return self._no_evidence(conversation, processed, retrieval_ms, expansion_ms)
            answer = await self.llm.generate(message, bundle.context_text)
            generation_ms = int((time.perf_counter() - generation_started) * 1000)
            check = validate_citations(answer, bundle)
            # The response carries exactly the validated text: citation defects
            # repaired by the validator are reported in ``warnings``.
            answer_markdown = finalize_answer(check.text or answer, traversal, check)
            warnings = list(
                dict.fromkeys(
                    retrieval_warnings + self._answer_warnings(bundle, check)
                )
            )
            return ChatResponse(
                conversation_id=conversation,
                answer_markdown=answer_markdown,
                citations=check.citations,
                graph_paths=self._paths_to_models(traversal.paths),
                gaps=list(dict.fromkeys(traversal.gaps)),
                warnings=warnings,
                timings_ms=Timings(
                    retrieval=retrieval_ms,
                    expansion=expansion_ms,
                    generation=generation_ms,
                ),
                query_type=processed.query_type,
            )

        # Explicit path query.
        bundle = await run_in_threadpool(
            EvidenceBuilder().build, traversal, message, processed
        )
        if not bundle.items:
            return self._no_evidence(conversation, processed, 0, 0)
        generation_started = time.perf_counter()
        answer = await self.llm.generate(message, bundle.context_text)
        generation_ms = int((time.perf_counter() - generation_started) * 1000)
        check = validate_citations(answer, bundle)
        return ChatResponse(
            conversation_id=conversation,
            answer_markdown=finalize_answer(check.text or answer, traversal, check),
            citations=check.citations,
            graph_paths=self._paths_to_models(traversal.paths),
            gaps=list(dict.fromkeys(traversal.gaps)),
            warnings=self._answer_warnings(bundle, check),
            timings_ms=Timings(generation=generation_ms),
            query_type=processed.query_type,
        )

    def _answer_warnings(self, bundle: EvidenceBundle, check: CitationCheck) -> list[str]:
        """Client-visible warnings, including what the context budget dropped.

        A truncation must never be silent, so the omitted count is reported.
        Claim findings stay advisory: they flag a sentence the validator could
        not tie to its evidence without pretending the answer is invalid.
        """
        warnings = list(check.warnings)
        if bundle.omitted_total:
            detail = ", ".join(
                f"{kind}={count}" for kind, count in sorted(bundle.omitted.items())
            )
            warnings.append(
                f"Context budget {bundle.used_chars}/{bundle.budget} characters: "
                f"{bundle.omitted_total} lower-priority evidence item(s) omitted ({detail})"
            )
        for finding in check.claim_warnings:
            logger.info("Claim check: %s", finding)
            warnings.append(f"Advisory claim check: {finding}")
        return warnings

    def _path_traversal(self, processed: ProcessedQuery, max_depth: int) -> TraversalResult:
        from_id, to_id = processed.ids[0][0], processed.ids[1][0]
        path_response = self.graph.path(from_id, to_id, max_depth)
        result = TraversalResult()
        node_cache: dict[str, NodeEvidence] = {}

        def endpoint(identifier: str, label: str) -> None:
            entity = self.graph.entity(identifier)
            if entity:
                node = NodeEvidence(
                    id=identifier,
                    label=entity.type,
                    name=entity.name or identifier,
                    properties=dict(entity.properties),
                )
                node_cache[identifier] = node
                result.add_node(node, self.settings.max_nodes)
                result.seeds.append(
                    Seed(id=identifier, label=entity.type, score=1.0, reason="explicit ID", properties=dict(entity.properties))
                )

        for identifier, label in processed.ids[:2]:
            endpoint(identifier, label)
        for graph_path in path_response.paths:
            nodes: list[NodeEvidence] = []
            for node_ref in graph_path.nodes:
                node = node_cache.get(node_ref.id)
                if node is None:
                    entity = self.graph.entity(node_ref.id)
                    props: dict[str, Any] = {}
                    name = node_ref.id
                    label = node_ref.type
                    if entity:
                        props = dict(entity.properties)
                        name = entity.name or node_ref.id
                        label = entity.type
                    node = NodeEvidence(id=node_ref.id, label=label, name=name, properties=props)
                    node_cache[node_ref.id] = node
                result.add_node(node, self.settings.max_nodes)
                nodes.append(node)
            edges: list[EdgeEvidence] = []
            for index, edge_ref in enumerate(graph_path.edges):
                if index + 1 >= len(nodes):
                    break
                edge = EdgeEvidence(
                    type=edge_ref.type,
                    source_id=nodes[index].id,
                    source_label=nodes[index].label,
                    target_id=nodes[index + 1].id,
                    target_label=nodes[index + 1].label,
                    source=edge_ref.source,
                    confidence=edge_ref.confidence,
                )
                result.add_edge(edge)
                edges.append(edge)
            result.paths.append(PathEvidence(nodes=nodes, edges=edges))
        if not result.paths:
            result.gaps.append(
                f"No path was found between {from_id} and {to_id} in the loaded graph within {max_depth} hops."
            )
        return result

    @staticmethod
    def _group_cve_pair(processed: ProcessedQuery) -> tuple[str, str] | None:
        groups = [identifier for identifier, label in processed.ids if label == "Group"]
        cves = [identifier for identifier, label in processed.ids if label == "CVE"]
        if groups and cves:
            return groups[0], cves[0]
        return None

    @staticmethod
    def _paths_to_models(paths: list[PathEvidence]) -> list[GraphPathModel]:
        models = []
        for path in paths:
            models.append(
                GraphPathModel(
                    nodes=[GraphNodeRef(id=node.id, type=node.label) for node in path.nodes],
                    edges=[
                        GraphEdgeRef(type=edge.type, source=edge.source, confidence=edge.confidence)
                        for edge in path.edges
                    ],
                )
            )
        return models

    @staticmethod
    def _fixed(conversation: str, answer: str, processed: ProcessedQuery, gap: str | None) -> ChatResponse:
        return ChatResponse(
            conversation_id=conversation,
            answer_markdown=answer,
            citations=[],
            graph_paths=[],
            gaps=[gap] if gap else [],
            warnings=[],
            timings_ms=Timings(),
            query_type=processed.query_type,
        )

    @staticmethod
    def _no_evidence(conversation: str, processed: ProcessedQuery, retrieval_ms: int, expansion_ms: int) -> ChatResponse:
        return ChatResponse(
            conversation_id=conversation,
            answer_markdown=NO_EVIDENCE_ANSWER,
            citations=[],
            graph_paths=[],
            gaps=["No matching evidence was found in the loaded graph."],
            warnings=[],
            timings_ms=Timings(retrieval=retrieval_ms, expansion=expansion_ms),
            query_type=processed.query_type,
        )

def finalize_answer(answer: str, traversal: TraversalResult, check: CitationCheck) -> str:
    """Return the answer exactly as it will be displayed and validated.

    The answer is never rewritten to hide a validation problem. The only text
    added is a deterministic notice when the validator found a factual claim
    with no evidence marker: instead of inventing a citation, the response says
    plainly that the claim cannot be justified by the loaded data. The matching
    warning stays in ``ChatResponse.warnings``.
    """
    text = (answer or "").strip()
    if not check.unsupported_sentences:
        return text
    notice = (
        "> This answer contains {count} sentence(s) that no evidence item could "
        "justify. They are not asserted as verified facts; check them against the "
        "sources of the cited evidence."
    ).format(count=check.unsupported_sentences)
    if "no evidence item could justify" in text:
        return text
    if "## Limits" in text:
        return text.replace("## Limits", "## Limits\n\n" + notice, 1)
    return text + "\n\n## Limits\n\n" + notice

