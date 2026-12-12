"""Build compact, ID-addressed evidence and validate citations."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import quote

from app.config import get_settings
from app.models.api import Citation
from app.models.evidence import EdgeEvidence, NodeEvidence, TraversalResult

# --- expected citation formats -------------------------------------------
# One marker per bracket: [E1] [E2]. Several markers are always separated by
# their own brackets; identifiers are never merged inside one pair.
MARKER_RE = re.compile(r"\[E(\d+)\]")
IDENTIFIER_RE = re.compile(
    r"\b(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|M\d{4}|G\d{4})\b"
)

# --- citation defects -----------------------------------------------------
# "[E1E2]", "[E1 E2]" and "[E1, E2]": several identifiers packed into one bracket.
MERGED_MARKER_RE = re.compile(r"\[\s*E?\d+(?:E\d+|\s*[,;/]\s*E?\d+|\s+E\d+)+\s*\]")
# Same defect without brackets: "E23 E24".
UNBRACKETED_SEQUENCE_RE = re.compile(r"(?<![\w\[/.-])E\d+\s+E\d+(?:\s+E\d+)*")
# "E23E24" / "E23 E24": markers written without their brackets.
UNBRACKETED_MARKER_RE = re.compile(r"(?<![\w\[\]/.-])(?:E\d+[\s,]?)+")
# "[E4" (attention mask cuts the closing bracket) at the end of a token.
UNCLOSED_MARKER_RE = re.compile(r"\[E\d+(?![\d\]])(?=\s*(?:[.,;:!?)]|$))")
# "[E]" / "[Eabc]": not an identifier either, so the marker is malformed.
MALFORMED_MARKER_RE = re.compile(r"\[\s*E(?![\d\]])(?:[^\]\n]{0,6})\]")
CLAUSE_SPLIT_RE = re.compile(r"(?:,\s+|;\s+|\s+-\s+|\s+\(|:\s+)")
HEADING_RE = re.compile(r"^\s{0,3}#{1,6}\s")


@dataclass
class EvidenceItem:
    """One numbered ``[En]`` evidence line and its provenance.

    ``kind`` says what the item is (seed, path, edge, node, analytics);
    ``source`` is the dataset that asserted it (NVD, CISA KEV, MITRE CWE, ...);
    ``graph_origin`` is the graph element it was rendered from (an edge triple,
    a node id or a path chain) and ``documentary_source`` the document URL.
    The fields are additive: an item built without them stays valid.
    """

    marker: str
    text: str
    citation: Citation | None = None
    kind: str = "evidence"
    source: str = ""
    graph_origin: str = ""
    documentary_source: str = ""
    priority: int = 0
    priority_reason: str = ""
    entities: tuple[str, ...] = ()


@dataclass
class EvidenceBundle:
    items: list[EvidenceItem] = field(default_factory=list)
    context_text: str = ""
    gaps: list[str] = field(default_factory=list)
    entity_ids: set[str] = field(default_factory=set)
    # Assembly diagnostics: what was dropped and why. They are returned so a
    # truncation can be reported instead of silently changing the answer.
    omitted: dict[str, int] = field(default_factory=dict)
    budget: int = 0
    used_chars: int = 0

    @property
    def citation_map(self) -> dict[str, Citation]:
        # Gap/context items have no citation and must never be usable as
        # evidence markers by the model.
        return {
            item.marker: item.citation
            for item in self.items
            if item.citation is not None
        }

    @property
    def omitted_total(self) -> int:
        return sum(self.omitted.values())


@dataclass
class SentenceCheck:
    """Result of checking a single sentence of the answer."""

    index: int
    text: str
    markers: list[str] = field(default_factory=list)
    kind: str = "prose"  # "heading" | "transition" | "structural" | "prose"
    factual: bool = False
    reason: str = ""

    @property
    def supported(self) -> bool:
        return bool(self.markers)


@dataclass
class CitationCheck:
    citations: list[Citation]
    warnings: list[str] = field(default_factory=list)
    used_markers: list[str] = field(default_factory=list)
    unsupported_sentences: int = 0
    unknown_identifiers: list[str] = field(default_factory=list)
    text: str = ""
    unknown_markers: list[str] = field(default_factory=list)
    repaired: list[str] = field(default_factory=list)
    unsupported_texts: list[str] = field(default_factory=list)
    sentences: list[SentenceCheck] = field(default_factory=list)
    # Advisory claim findings: heuristic, never used to invalidate an answer.
    claim_warnings: list[str] = field(default_factory=list)


def _truncate(value: Any, limit: int = 300) -> str:
    text = " ".join(str(value or "").split())
    return text[:limit] + ("…" if len(text) > limit else "")


def _display_name(node: NodeEvidence) -> str:
    """Human name for a node line: properties first, then the model field."""
    return str(node.properties.get("name") or node.name or node.id)

def _node_line(node: NodeEvidence) -> str:
    props = node.properties
    source = props.get("source") or node.label
    url = props.get("source_url") or ""
    if node.label == "CVE":
        severity = props.get("cvss_severity")
        score = props.get("cvss_score")
        # Field-level provenance: CVSS, KEV and EPSS are merged onto one CVE
        # node by three different pipelines. Naming the dataset that supplied
        # each field is what stops the model from presenting a KEV flag as if
        # it were an independent confirmation by the dataset that carries the
        # rest of the record.
        cvss = (
            f"CVSS (NVD record): {score} {severity}".strip()
            if score is not None
            else "CVSS (NVD record): not scored"
        )
        kev = props.get("kev_status")
        if kev:
            added = props.get("kev_date_added")
            kev_text = (
                f"KEV (CISA KEV catalog): listed, added {added}"
                if added
                else "KEV (CISA KEV catalog): listed"
            )
        else:
            kev_text = "KEV (CISA KEV catalog): not listed in the loaded catalog"
        epss = props.get("epss_score")
        epss_text = ""
        if epss is not None:
            epss_text = (
                f" | EPSS (FIRST EPSS): {epss} "
                f"(percentile {props.get('epss_percentile')}, date {props.get('epss_date')})"
            )
        stub = " | STUB: no NVD description loaded" if props.get("stub") else ""
        return (
            f"NODE {node.id} | {cvss} | {kev_text}{epss_text}{stub} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "CWE":
        return (
            f"NODE {node.id} | name: {_display_name(node)} | abstraction: {props.get('abstraction')} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "CAPEC":
        return (
            f"NODE {node.id} | name: {_display_name(node)} | severity: {props.get('typical_severity')} | "
            f"prerequisites: \"{_truncate(props.get('prerequisites'), 200)}\" | "
            f"desc: \"{_truncate(props.get('description'), 250)}\" | source: {source} <{url}>"
        )
    if node.label == "Technique":
        tactics = ", ".join(props.get("tactics") or [])
        platforms = ", ".join(props.get("platforms") or [])
        return (
            f"NODE {node.id} | name: {_display_name(node)} | tactics: {tactics} | platforms: {platforms} | "
            f"desc: \"{_truncate(props.get('description'), 250)}\" | source: {source} <{url}>"
        )
    if node.label == "Mitigation":
        return (
            f"NODE {node.id} | name: {_display_name(node)} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "Group":
        aliases = ", ".join(props.get("aliases") or [])
        return (
            f"NODE {node.id} | name: {_display_name(node)} | aliases: {aliases} | "
            f"desc: \"{_truncate(props.get('description'), 200)}\" | source: {source} <{url}>"
        )
    if node.label == "Package":
        return (
            f"NODE {node.id} | name: {_display_name(node)} | ecosystem: {props.get('ecosystem')} | "
            f"source: {source} <{url}>"
        )
    return f"NODE {node.id} | {node.label} | source: {source} <{url}>"


def _edge_line(edge: EdgeEvidence) -> str:
    extra = ""
    props = edge.properties
    if props.get("declared_in"):
        extra += f" | declared_in: {props.get('declared_in')}"
    if props.get("evidence"):
        extra += f" | evidence: \"{_truncate(props.get('evidence'), 200)}\""
    if props.get("ranges"):
        extra += f" | ranges: {_truncate(props.get('ranges'), 120)}"
    return (
        f"EDGE {edge.source_id} -{edge.type}-> {edge.target_id} | "
        f"source: {edge.source or 'unknown'} | confidence: {edge.confidence or 'unknown'}{extra}"
    )


def _path_line(path: Any) -> str:
    note = f" | {path.note}" if path.note else ""
    return f"PATH {path.chain}{note}"


# --- relevance-ordered evidence assembly ----------------------------------
# The weights below are a deterministic priority rule, not a trained or
# validated relevance score. They encode one guarantee: a relation the question
# names outranks a relation that is merely adjacent to a retrieved entity,
# which in turn outranks an unrelated neighbour. The rule only decides
# ordering and budget; it never invents, merges or silently drops a fact.
RELATION_TERMS: dict[str, tuple[str, ...]] = {
    "HAS_WEAKNESS": ("weakness", "weaknesses", "cwe", "flaw", "flaws"),
    "EXPLOITED_BY": (
        "attack pattern", "attack patterns", "capec", "exploited by", "exploit pattern",
    ),
    "MAPS_TO": (
        "technique", "techniques", "att&ck", "attack technique", "tactic", "tactics",
    ),
    "MITIGATED_BY": (
        "mitigation", "mitigations", "mitigate", "remediation", "remediate", "patch",
    ),
    "USED_BY": (
        "group", "groups", "actor", "actors", "threat group", "threat groups",
        "use", "uses", "used by", "using",
    ),
    "AFFECTS": (
        "package", "packages", "library", "libraries", "component", "components",
        "affects",
    ),
}

EDGE_TYPE_ORDER = {
    "HAS_WEAKNESS": 0,
    "EXPLOITED_BY": 1,
    "MAPS_TO": 2,
    "MITIGATED_BY": 3,
    "USED_BY": 4,
    "AFFECTS": 5,
}
NODE_TYPE_ORDER = {
    "CWE": 0,
    "CAPEC": 1,
    "Technique": 2,
    "Mitigation": 3,
    "Group": 4,
    "Package": 5,
    "CVE": 6,
}

# Hard ceilings: some traversals return 200 nodes and ~600 edges, and without a
# cap a single category can consume every character of the budget.
EDGE_CAP_BY_TIER = {0: 24, 1: 16, 2: 12, 3: 10, 4: 6}
MAX_ANCHOR_SEEDS = 4
MAX_SECONDARY_SEEDS = 4
MAX_NEIGHBOUR_NODES = 10
MAX_ANALYTICS = 4
MAX_PATHS = 10
ANALYTICS_ROW_LIMIT = 12


@dataclass(frozen=True)
class QuestionProfile:
    """What the question explicitly asks for, read deterministically."""

    ids: frozenset[str]
    relation_intents: frozenset[str]
    terms: frozenset[str]


def question_profile(question: str, processed: Any | None = None) -> QuestionProfile:
    """Extract the identifiers and relation types named by the question.

    This is a keyword and identifier match, not a semantic model: it only
    reports what the question names literally, which is what the ordering
    needs. It must never be read as a validated relevance estimate.
    """
    text = question or ""
    ids: set[str] = set()
    if processed is not None:
        for identifier, _label in getattr(processed, "ids", []) or []:
            ids.add(str(identifier).upper())
    ids.update(match.group(0).upper() for match in IDENTIFIER_RE.finditer(text))
    lowered = text.lower()
    intents = {
        relation
        for relation, terms in RELATION_TERMS.items()
        if any(
            re.search(rf"(?<![a-z0-9]){re.escape(term)}(?![a-z0-9])", lowered)
            for term in terms
        )
    }
    words = frozenset(re.findall(r"[a-z0-9]{3,}", lowered))
    return QuestionProfile(frozenset(ids), frozenset(intents), words)


def _anchors(result: TraversalResult, profile: QuestionProfile) -> list[str]:
    """Entities the answer is about: the ones the question names, else the
    best-scored retrieved seeds."""
    named = [seed.id for seed in result.seeds if seed.id in profile.ids]
    if named:
        return named[:MAX_ANCHOR_SEEDS]
    ordered = sorted(result.seeds, key=lambda seed: (-(seed.score or 0.0), seed.id))
    return [seed.id for seed in ordered[:2]]


def _edge_distances(edges: list[EdgeEvidence], anchors: list[str]) -> dict[str, int]:
    """Undirected hop distance from the anchor entities, capped at four hops.

    Distance is a structural signal only: an edge two hops from the entity the
    question names is closer to the answer than an edge in an unrelated branch
    of the traversal, which is exactly what the flat type ordering ignored.
    """
    adjacency: dict[str, set[str]] = {}
    for edge in edges:
        adjacency.setdefault(edge.source_id, set()).add(edge.target_id)
        adjacency.setdefault(edge.target_id, set()).add(edge.source_id)
    distance = {anchor: 0 for anchor in anchors}
    frontier = [anchor for anchor in anchors if anchor in adjacency]
    for hop in range(1, 5):
        next_frontier: list[str] = []
        for node in frontier:
            for neighbour in adjacency.get(node, ()):
                if neighbour not in distance:
                    distance[neighbour] = hop
                    next_frontier.append(neighbour)
        if not next_frontier:
            break
        frontier = next_frontier
    return distance


@dataclass
class _Candidate:
    """One evidence line waiting for a slot in the budget."""

    tier: int
    score: int
    kind: str
    text: str
    citation: Citation
    source: str
    graph_origin: str
    documentary_source: str
    reason: str
    entities: frozenset[str] = frozenset()


def _gap_priority(gap: str, profile: QuestionProfile) -> tuple[int, int, str]:
    """Order gaps so the ones about the question's entities survive the cap."""
    lowered = gap.lower()
    names_entity = 1 if any(identifier.lower() in lowered for identifier in profile.ids) else 0
    names_relation = 1 if any(
        term in lowered
        for term in ("capec", "technique", "att&ck", "mitigation", "group", "weakness")
    ) else 0
    return (0 if names_entity else 1 if names_relation else 2, len(gap), gap)


def _compact_node_line(node: NodeEvidence, limit: int) -> str:
    """Node line with a shorter description, for a tight context budget."""
    props = dict(node.properties)
    description = props.get("description")
    if isinstance(description, str) and len(description) > limit:
        props["description"] = description[:limit]
    return _node_line(NodeEvidence(node.id, node.label, node.name, props))

def analytics_url(title: str) -> str:
    """Document URL for an analytic fact, matching the dataset it aggregates."""
    lowered = title.lower()
    if "epss" in lowered:
        return "https://www.first.org/epss/"
    if "mitigation" in lowered:
        return "https://attack.mitre.org/mitigations/"
    return "https://attack.mitre.org/"

def assemble_evidence(
    result: TraversalResult,
    question: str,
    processed: Any | None = None,
    max_chars: int | None = None,
) -> EvidenceBundle:
    """Order the traversal result by relevance and fit it into the budget.

    The ordering and the budget rules are the ones documented on
    :class:`EvidenceBuilder`; this function holds the implementation so the
    class stays a thin, stable entry point.
    """
    profile = question_profile(question, processed)
    budget = max(600, int(max_chars or get_settings().max_context_chars))
    bundle = EvidenceBundle(gaps=list(dict.fromkeys(result.gaps)), budget=budget)
    anchors = _anchors(result, profile)
    seed_ids = {seed.id for seed in result.seeds}

    gap_budget = min(1200, max(240, int(budget * 0.12)))
    note_reserve = 300
    evidence_budget = max(200, budget - gap_budget - note_reserve)
    analytics_reserve = min(int(evidence_budget * 0.25), 1600) if result.analytics else 0
    primary_budget = evidence_budget - analytics_reserve

    chars = 0
    marker_index = 1
    lines: list[str] = []
    seen_texts: set[str] = set()
    placed_ids: set[int] = set()
    candidates: list[_Candidate] = []
    deferred: list[_Candidate] = []

    def node_citation(node: NodeEvidence) -> Citation:
        url = node.properties.get("source_url")
        if not url and node.label == "Package":
            # Package nodes come from OSV and carry no per-package advisory
            # URL; link the OSV package listing so a citation is resolvable.
            name = str(node.properties.get("name") or node.id)
            url = f"https://osv.dev/list?q={quote(name, safe='')}"
        return Citation(
            marker="",
            entity_id=node.id,
            entity_type=node.label,
            source=str(node.properties.get("source") or node.label),
            url=url,
        )

    def edge_citation(edge: EdgeEvidence) -> Citation:
        """Cite the dataset that asserted the relation, not the target node.

        The previous builder reused the target node's citation, so an edge
        declared by one dataset could be presented as if another dataset had
        confirmed it.
        """
        target = result.nodes.get(edge.target_id)
        url = (edge.properties or {}).get("source_url")
        if not url and target is not None:
            url = target.properties.get("source_url")
        citation = Citation(
            marker="",
            entity_id=edge.target_id,
            entity_type=edge.target_label,
            source=str(edge.source or "unknown"),
            url=url,
        )
        citation.relationship = f"{edge.source_id} -{edge.type}-> {edge.target_id}"
        return citation


    def place(candidate: _Candidate, room: int) -> bool:
        nonlocal chars, marker_index
        if candidate.text in seen_texts:
            placed_ids.add(id(candidate))
            return True
        marker = f"E{marker_index}"
        line = f"[{marker}] {candidate.text}"
        cost = len(line) + 1
        if cost > room or chars + cost > evidence_budget:
            return False
        citation = candidate.citation
        citation.marker = marker
        bundle.items.append(
            EvidenceItem(
                marker=marker,
                text=line,
                citation=citation,
                kind=candidate.kind,
                source=candidate.source,
                graph_origin=candidate.graph_origin,
                documentary_source=candidate.documentary_source,
                priority=candidate.score,
                priority_reason=candidate.reason,
                entities=tuple(sorted(candidate.entities)),
            )
        )
        lines.append(line)
        seen_texts.add(candidate.text)
        bundle.entity_ids.update(candidate.entities)
        chars += cost
        marker_index += 1
        placed_ids.add(id(candidate))
        return True

    def fill(group: list[_Candidate], room: int, limit: int | None = None) -> None:
        """Place one priority group inside its share of the budget."""
        start_chars = chars
        count = 0
        for index, candidate in enumerate(group):
            if limit is not None and count >= limit:
                deferred.extend(group[index:])
                return
            remaining = min(room - (chars - start_chars), evidence_budget - chars)
            if remaining > 0 and place(candidate, remaining):
                count += 1
            else:
                deferred.append(candidate)

    # 1. The entities the question names.
    anchor_candidates: list[_Candidate] = []
    for seed in (seed for seed in result.seeds if seed.id in anchors):
        node = result.nodes.get(seed.id)
        if node is None:
            continue
        citation = node_citation(node)
        citation.relationship = f"seed ({seed.reason}, score {seed.score})"
        anchor_candidates.append(
            _Candidate(
                tier=0,
                score=100,
                kind="seed",
                text=_compact_node_line(node, 300 if evidence_budget >= 3000 else 140),
                citation=citation,
                source=citation.source,
                graph_origin=f"node {node.id}",
                documentary_source=citation.url or "",
                reason="entity named in the question",
                entities=frozenset({node.id}),
            )
        )
    candidates.extend(anchor_candidates)
    # The entities the question names are funded before anything else: a
    # truncation may remove neighbour evidence, never the subject of the question.
    fill(anchor_candidates, evidence_budget, limit=MAX_ANCHOR_SEEDS)

    # 2. Explicit paths: for a path question the path is the answer.
    path_candidates: list[_Candidate] = []
    for path in result.paths[:MAX_PATHS]:
        if not path.nodes:
            continue
        citation = node_citation(path.nodes[0])
        citation.entity_type = "Path"
        citation.relationship = path.chain
        path_candidates.append(
            _Candidate(
                tier=0,
                score=90,
                kind="path",
                text=_path_line(path),
                citation=citation,
                source=citation.source,
                graph_origin=path.chain,
                documentary_source=citation.url or "",
                reason="path returned by the traversal",
                entities=frozenset(node.id for node in path.nodes),
            )
        )
    candidates.extend(path_candidates)
    fill(path_candidates, primary_budget - chars)

    # 3. Relations the question asks for, then relations attached to the
    #    entities it names.
    distances = _edge_distances(result.edges, anchors)
    ranked_edges: list[tuple[int, int, int, int, EdgeEvidence, str]] = []
    for index, edge in enumerate(result.edges):
        score = 0
        reasons: list[str] = []
        asked = edge.type in profile.relation_intents
        if asked:
            score += 60
            reasons.append("relation asked by the question")
        endpoint_asked = edge.source_id in profile.ids or edge.target_id in profile.ids
        if endpoint_asked:
            score += 45
            reasons.append("entity named in the question")
        if edge.source_id in profile.ids and edge.target_id in profile.ids:
            score += 25
            reasons.append("both endpoints named")
        span = min(distances.get(edge.source_id, 9), distances.get(edge.target_id, 9))
        if span <= 1:
            score += 30
            reasons.append("attached to the main entity")
        elif span == 2:
            score += 18
            reasons.append("two hops from the main entity")
        elif span == 3:
            score += 8
            reasons.append("three hops from the main entity")
        if edge.source:
            score += 4
            reasons.append(f"provenance: {edge.source}")
        if asked and endpoint_asked:
            tier = 0
        elif asked:
            tier = 1
        elif endpoint_asked or span <= 1:
            tier = 2
        elif span <= 3:
            tier = 3
        else:
            tier = 4
        ranked_edges.append(
            (
                tier,
                -score,
                EDGE_TYPE_ORDER.get(edge.type, 6),
                index,
                edge,
                "; ".join(reasons) or "traversal context",
            )
        )
    ranked_edges.sort(key=lambda item: item[:4])

    edge_candidates: list[_Candidate] = []
    tier_counts: dict[int, int] = {}
    for tier, neg_score, _order, _index, edge, reason in ranked_edges:
        if tier_counts.get(tier, 0) >= EDGE_CAP_BY_TIER.get(tier, 6):
            continue
        tier_counts[tier] = tier_counts.get(tier, 0) + 1
        citation = edge_citation(edge)
        edge_candidates.append(
            _Candidate(
                tier=tier,
                score=-neg_score,
                kind="edge",
                text=_edge_line(edge),
                citation=citation,
                source=citation.source,
                graph_origin=f"({edge.source_id})-[:{edge.type}]->({edge.target_id})",
                documentary_source=citation.url or "",
                reason=reason,
                entities=frozenset({edge.source_id, edge.target_id}),
            )
        )
    candidates.extend(edge_candidates)
    primary_edges = [candidate for candidate in edge_candidates if candidate.tier <= 2]
    secondary_edges = [candidate for candidate in edge_candidates if candidate.tier > 2]
    fill(primary_edges, max(0, min(int(primary_budget * 0.62), primary_budget - chars)))

    # 4. Analytic facts: derived answers, funded before secondary items.
    analytics_candidates: list[_Candidate] = []
    for fact in result.analytics[:MAX_ANALYTICS]:
        rows = "; ".join(
            ", ".join(f"{key}={value}" for key, value in row.items() if value is not None)
            for row in fact.rows[:ANALYTICS_ROW_LIMIT]
        )
        url = analytics_url(fact.title)
        citation = Citation(
            marker="",
            entity_id=fact.title,
            entity_type="Analytics",
            source="CyberGraph analytics (derived from graph properties)",
            url=url,
        )
        analytics_candidates.append(
            _Candidate(
                tier=0,
                score=80,
                kind="analytics",
                text=f"ANALYTICS {fact.title} | {rows}",
                citation=citation,
                source=citation.source,
                graph_origin=fact.cypher_label,
                documentary_source=url,
                reason="aggregate computed for the question",
            )
        )

    candidates.extend(analytics_candidates)
    fill(
        analytics_candidates,
        min(analytics_reserve, evidence_budget - chars) if analytics_reserve else 0,
    )

    # 5. Other retrieved seeds: useful definitions, but neighbour context.
    secondary_seed_candidates: list[_Candidate] = []
    for seed in result.seeds:
        if seed.id in anchors:
            continue
        node = result.nodes.get(seed.id)
        if node is None:
            continue
        citation = node_citation(node)
        citation.relationship = f"seed ({seed.reason}, score {seed.score})"
        secondary_seed_candidates.append(
            _Candidate(
                tier=1,
                score=50,
                kind="node",
                text=_node_line(node),
                citation=citation,
                source=citation.source,
                graph_origin=f"node {node.id}",
                documentary_source=citation.url or "",
                reason="related entity returned by retrieval",
                entities=frozenset({node.id}),
            )
        )
    secondary_seed_candidates.sort(
        key=lambda c: (NODE_TYPE_ORDER.get(c.citation.entity_type, 9), c.citation.entity_id)
    )
    candidates.extend(secondary_seed_candidates)
    fill(secondary_seed_candidates, int(evidence_budget * 0.2), limit=MAX_SECONDARY_SEEDS)

    # 6. Remaining relations.
    candidates.extend(secondary_edges)
    fill(secondary_edges, max(0, min(int(evidence_budget * 0.22), evidence_budget - chars)))

    # 7. Remaining neighbour nodes.
    neighbour_candidates: list[_Candidate] = []
    for node in result.nodes.values():
        if node.id in seed_ids or node.id in anchors:
            continue
        citation = node_citation(node)
        neighbour_candidates.append(
            _Candidate(
                tier=2,
                score=10,
                kind="node",
                text=_node_line(node),
                citation=citation,
                source=citation.source,
                graph_origin=f"node {node.id}",
                documentary_source=citation.url or "",
                reason="neighbour context",
                entities=frozenset({node.id}),
            )
        )
    neighbour_candidates.sort(
        key=lambda c: (NODE_TYPE_ORDER.get(c.citation.entity_type, 9), c.citation.entity_id)
    )
    candidates.extend(neighbour_candidates)
    fill(neighbour_candidates, evidence_budget - chars, limit=MAX_NEIGHBOUR_NODES)

    # Top-up: spend what is left on the best remaining items, so a group under
    # its quota never leaves the context half empty.
    for candidate in deferred:
        remaining = evidence_budget - chars
        if remaining <= 0:
            break
        place(candidate, remaining)

    for candidate in candidates:
        if id(candidate) not in placed_ids:
            bundle.omitted[candidate.kind] = bundle.omitted.get(candidate.kind, 0) + 1

    # Gaps and the truncation note are context, not evidence: no marker, so the
    # model cannot cite them as support for a factual sentence. They are
    # counted inside the budget instead of being appended after it.
    gap_chars = 0
    omitted_gaps = 0
    gap_lines: list[str] = []
    for gap in sorted(bundle.gaps, key=lambda item: _gap_priority(item, profile)):
        line = gap if len(gap) <= 240 else f"{gap[:237]}..."
        cost = len(line) + 8
        if chars + gap_chars + cost > budget - note_reserve:
            omitted_gaps += 1
            continue
        gap_lines.append(f"GAP {line}")
        gap_chars += cost
    if omitted_gaps:
        gap_lines.append(
            f"GAP {omitted_gaps} additional mapping gaps were omitted from this "
            "context; the graph still contains them."
        )

    note = ""
    if bundle.omitted_total:
        note = (
            f"NOTE {bundle.omitted_total} lower-priority evidence item(s) did not fit "
            f"the {budget}-character context budget. Their absence describes this "
            "context only; it is not a fact about the graph."
        )

    bundle.context_text = "\n".join(lines + gap_lines + ([note] if note else []))
    bundle.used_chars = len(bundle.context_text)
    return bundle


class EvidenceBuilder:

    """Assemble the prompt context from the traversal result, by priority.

    Ordering (highest first), each group receiving only what the previous ones
    leave:

    1. the entities the question names (seed evidence);
    2. explicit paths (path questions);
    3. the relations the question asks for, then relations attached to its
       main entities;
    4. analytic facts derived for the question (budget reserved, so a long list
       of relations can no longer push them out of the prompt);
    5. other retrieved seeds (neighbour entities);
    6. remaining relations;
    7. remaining neighbour nodes.

    Every selected item keeps its marker, provenance dataset, graph origin and
    document URL. Items that do not fit are counted in ``EvidenceBundle.
    omitted`` and a non-citable NOTE says so in the context: nothing is dropped
    silently. The total context never exceeds ``max_chars``.
    """

    def __init__(self, max_chars: int | None = None) -> None:
        self.max_chars = max_chars or get_settings().max_context_chars

    def build(
        self,
        result: TraversalResult,
        question: str,
        processed: Any | None = None,
    ) -> EvidenceBundle:
        """Assemble the evidence bundle for one answer (see the class notes)."""
        return assemble_evidence(result, question, processed, self.max_chars)


# --- citation validation ---------------------------------------------------

# Lines that describe absent data or the limits of the answer. They are not
# citable evidence and are reported as limitations, not as uncited claims.
LIMITATION_RE = re.compile(
    r"(?:\bGAP\b|\[GAP[^\]]*\]|not (?:present|available|loaded|established|found|mapped)"
    r"|no (?:[a-z0-9&-]+ ){0,3}?(?:relationship|edge|mapping|map|relation|weakness|mitigation|technique)"
    r"|(?:does|do) not (?:contain|include|exist|appear|provide|load)"
    r"|cannot be (?:verified|confirmed|determined)"
    r"|(?:is|are|remain|remains) unknown|unavailable|insufficient (?:data|evidence|information)"
    r"|unknown (?:data|value|values|relation))",
    re.IGNORECASE,
)
INFERENCE_RE = re.compile(
    r"^(?:-|\*|\d+[.)])?\s*(?:\*\*)?(?:inferred|inference|hypothesis|likely|probably|possibly|suggests?|may|might|could)",
    re.IGNORECASE,
)
TRANSITION_RE = re.compile(
    r"^(?:here is|here are|below is|the following|this (?:answer|response|section)|overall|in summary|in short),",
    re.IGNORECASE,
)
SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+(?=[A-Z\[(*#\-\d])|\n+")


def _marker_sort_key(marker: str) -> tuple[int, str]:
    return (int(marker[1:]), marker)


def _resolve_sequence(ids: list[str], valid_markers: set[str]) -> str | None:
    """Return ``[E1] [E2]`` for ``ids`` when every marker exists in the bundle."""
    if not ids:
        return None
    markers = [f"E{identifier}" for identifier in ids]
    if any(marker not in valid_markers for marker in markers):
        return None
    return " ".join(f"[{marker}]" for marker in markers)


def repair_citation_markers(text: str, valid_markers: set[str]) -> tuple[str, list[str]]:
    """Fix unambiguous citation defects and report every repair.

    Allowed formats are ``[E1]`` and ``[E1] [E2]``. The following defects are
    repaired (never invented) when the referenced evidence really exists:

    * ``[E23E24]`` / ``[E23 E24]`` / ``[E23, E24]`` (merged identifiers);
    * ``E23E24`` / ``E23 E24`` (markers written without brackets);
    * ``[E4`` whose closing bracket was dropped at the end of a sentence.

    A fused token is only split when every part of the token exists in the
    Evidence Bundle; otherwise it is left untouched so the validator reports
    it as an invalid reference.
    """
    notes: list[str] = []
    if not text:
        return text, notes

    def separated_ids(snippet: str) -> list[str]:
        """Identifiers of a merged reference such as "[E23E24]" or "[E1, E2]"."""
        return re.findall(r"\d+", snippet.replace("E", " "))

    def fix_merged(match: re.Match[str]) -> str:
        raw = match.group(0)
        ids = separated_ids(raw[1:-1])
        # Every identifier must exist: splitting a fused token by dropping the
        # unknown part would silently hide a fabricated citation.
        replacement = _resolve_sequence(ids, valid_markers)
        if replacement is None:
            notes.append(f"merged evidence markers {raw} could not be resolved")
            return raw
        notes.append(f"merged evidence markers {raw} separated")
        return replacement

    text = MERGED_MARKER_RE.sub(fix_merged, text)
    text = UNBRACKETED_SEQUENCE_RE.sub(fix_merged, text)

    def fix_unbracketed(match: re.Match[str]) -> str:
        raw = match.group(0)
        ids = re.findall(r"E?(\d+)", raw)
        replacement = _resolve_sequence(ids, valid_markers)
        if replacement is None:
            return raw
        notes.append(f"unbracketed evidence markers {raw.strip()} bracketed")
        # "E23E24 here" must not become "[E23] [E24]here".
        following = text_at[match.end(): match.end() + 1]
        return replacement if not following or following.isspace() or not following.isalpha() else replacement + " "

    text_at = text
    text = UNBRACKETED_MARKER_RE.sub(fix_unbracketed, text)

    def fix_unclosed(match: re.Match[str]) -> str:
        raw = match.group(0)
        # "[E4" -> "E4": the captured token includes the opening bracket.
        marker = raw.strip().lstrip("[").strip()
        if marker not in valid_markers:
            return raw
        notes.append(f"unclosed evidence marker {raw} closed")
        return f"[{marker}]"

    text = UNCLOSED_MARKER_RE.sub(fix_unclosed, text)
    return text, notes


def find_citation_defects(text: str, valid_markers: set[str]) -> list[str]:
    """Return human-readable descriptions of every invalid citation reference."""
    defects: list[str] = []
    for match in MERGED_MARKER_RE.finditer(text):
        defects.append(f"merged evidence markers: {match.group(0)}")
    for match in UNBRACKETED_MARKER_RE.finditer(text):
        defects.append(f"unbracketed evidence markers: {match.group(0).strip()}")
    for match in UNCLOSED_MARKER_RE.finditer(text):
        defects.append(f"unclosed evidence marker: {match.group(0).strip()}")
    for match in MALFORMED_MARKER_RE.finditer(text):
        if not MARKER_RE.fullmatch(match.group(0)):
            defects.append(f"malformed evidence marker: {match.group(0)}")
    for match in MARKER_RE.finditer(text):
        marker = f"E{match.group(1)}"
        if marker not in valid_markers:
            defects.append(f"unknown evidence marker: {marker}")
    return list(dict.fromkeys(defects))


def _is_heading(sentence: str) -> bool:
    stripped = sentence.strip()
    if not stripped:
        return False
    if HEADING_RE.match(stripped):
        return True
    # A short line without sentence-ending punctuation is a title or a label.
    if len(stripped) > 70:
        return False
    return not re.search(r"[.!?](?:\s|$)", stripped)


def split_sentences(text: str, *, join_wrapped_lines: bool = False) -> list[str]:
    """Split an answer into sentences without breaking inside fenced code.

    Newlines normally end a segment, because a heading or a list item is its
    own sentence. Models can still emit paragraphs wrapped at a fixed column
    (a habit of PDF-trained models); with ``join_wrapped_lines=True`` such a
    line break is not a boundary when the previous line ends with a complete
    sentence and the next one starts a new sentence.
    """
    without_code = re.sub(r"```.*?```", "", text, flags=re.DOTALL)
    segments = [segment.strip() for segment in SENTENCE_SPLIT_RE.split(without_code)]
    segments = [segment for segment in segments if segment]
    if not join_wrapped_lines:
        return segments
    merged: list[str] = []
    for segment in segments:
        # A wrapped line never starts a new sentence: the previous line was cut
        # mid-sentence, so it does not end with sentence punctuation. A line that
        # ends a sentence is a real paragraph (or list item), and merging it would
        # hide an uncited claim behind the marker of the previous sentence.
        if (
            merged
            and not _starts_structure(segment)
            and not _is_heading(merged[-1])
            and not _ends_sentence(merged[-1])
        ):
            merged[-1] = f"{merged[-1]} {segment}"
        else:
            merged.append(segment)
    return merged


def _starts_structure(segment: str) -> bool:
    """True when the segment starts a heading, a list item or a quote."""
    return bool(re.match(r"^\s*(?:#{1,6}\s|[-*+]\s|>|\d+[.)]\s)", segment))


def _ends_sentence(segment: str) -> bool:
    """True when the segment ends with sentence punctuation (optionally cited)."""
    return bool(re.search(r"[.!?](?:\s*(?:\[E\d+\])\s*)+\s*$|[.!?]\s*$", segment))


def classify_sentence(sentence: str) -> SentenceCheck:
    """Classify one sentence as heading / transition / structural / prose.

    Only ``prose`` sentences are factual claims and must carry at least one
    evidence marker. Headings, transition phrases, inferred-conclusion lead-ins
    and explicit data limitations cannot be (and must not be) cited, so they are
    never reported as missing evidence.
    """
    stripped = sentence.strip()
    markers = [f"E{match.group(1)}" for match in MARKER_RE.finditer(stripped)]
    check = SentenceCheck(index=0, text=stripped, markers=markers)
    if not stripped:
        check.kind = "structural"
        check.reason = "empty"
        return check
    if _is_heading(stripped):
        check.kind = "heading"
        check.reason = "section heading"
        return check
    body = re.sub(r"^[\s>]*[-*+\d.)\]]+\s*", "", stripped)
    if not markers and TRANSITION_RE.match(body):
        check.kind = "transition"
        check.reason = "transition phrase"
        return check
    if not re.search(r"[A-Za-z]{2,}", stripped):
        check.kind = "structural"
        check.reason = "no prose"
        return check
    if not markers and LIMITATION_RE.search(stripped):
        check.kind = "structural"
        check.reason = "explicit data limitation"
        return check
    if not markers and INFERENCE_RE.match(body):
        check.kind = "transition"
        check.reason = "inferred conclusion lead-in"
        return check
    check.kind = "prose"
    if markers:
        check.reason = "supported by evidence"
    else:
        check.factual = True
        check.reason = "factual claim without evidence marker"
    return check


def evaluate_sentences(text: str) -> list[SentenceCheck]:
    """Classify every sentence of an answer (used by the validator and tests).

    When the strictly line-based split reports uncited claims, the answer is
    re-checked with line wrapping allowed, so a paragraph wrapped by the model
    is not reported as a sentence without evidence. The reported text is
    always the text the reader actually sees.
    """
    checks = _classify_all(text, join_wrapped_lines=False)
    if any(check.kind == "prose" and not check.markers for check in checks):
        wrapped = _classify_all(text, join_wrapped_lines=True)
        unsupported_plain = sum(1 for check in checks if check.kind == "prose" and not check.markers)
        unsupported_wrapped = sum(1 for check in wrapped if check.kind == "prose" and not check.markers)
        if unsupported_wrapped < unsupported_plain:
            return wrapped
    return checks


def _classify_all(text: str, *, join_wrapped_lines: bool) -> list[SentenceCheck]:
    checks = [
        classify_sentence(sentence)
        for sentence in split_sentences(text, join_wrapped_lines=join_wrapped_lines)
    ]
    for index, check in enumerate(checks):
        check.index = index
    return checks


# --- advisory claim checks -------------------------------------------------
# These checks flag a sentence whose claim is not backed by the evidence it
# cites. They are heuristic, so they are reported separately and never used to
# invalidate or rewrite an answer: a wrong warning must not make a correct
# answer look wrong.
DATASET_HINTS: dict[str, tuple[str, ...]] = {
    "CISA KEV": ("kev", "known exploited"),
    "NVD": ("nvd",),
    "FIRST EPSS": ("epss",),
    "MITRE ATT&CK": ("att&ck", "attack.mitre.org"),
}
CLAIM_RELATIONS: tuple[tuple[re.Pattern[str], frozenset[str], str], ...] = (
    (
        re.compile(r"\b(?:uses?|using|employs?|utiliz\w+|operated by)\b", re.I),
        frozenset({"USED_BY"}),
        "uses",
    ),
    (
        re.compile(r"\b(?:mitigated by|mitigates?|addressed by)\b", re.I),
        frozenset({"MITIGATED_BY"}),
        "mitigated by",
    ),
    (
        re.compile(r"\b(?:maps? to|mapped to|corresponds? to)\b", re.I),
        frozenset({"MAPS_TO", "HAS_WEAKNESS"}),
        "maps to",
    ),
    (
        re.compile(r"\b(?:exploits?|exploited by|targets?)\b", re.I),
        frozenset({"EXPLOITED_BY", "MAPS_TO"}),
        "exploits",
    ),
    (
        re.compile(r"\b(?:has (?:the )?weakness|weakness(?:es)? (?:are|is) associated|suffers? from)\b", re.I),
        frozenset({"HAS_WEAKNESS"}),
        "has weakness",
    ),
    (
        re.compile(r"\b(?:affects?|is found in|are found in|present in)\b", re.I),
        frozenset({"AFFECTS"}),
        "affects",
    ),
)
# An absent KEV entry is evidence about the catalog, not about exploitation.
ABSENCE_CONCLUSION_RE = re.compile(
    r"(?:not (?:listed|present|found) in (?:the )?(?:cisa )?kev|no kev (?:entry|record)|not in kev)"
    r"[^.]{0,80}?\b(?:so|therefore|thus|hence|meaning|which means)\b"
    r"[^.]{0,80}?\b(?:not (?:exploited|actively exploited|risky)|safe|no risk)\b",
    re.I,
)
# A quantifier over a partial catalog: "all CVEs ..." when a subset is loaded.
ABSOLUTE_CLAIM_RE = re.compile(
    r"\b(?:all|every|none of|no)\b[^.]{0,40}"
    r"\b(?:cves|weaknesses|cwe|capec|techniques|mitigations|groups|packages|vulnerabilities)\b",
    re.I,
)
ABSOLUTE_QUALIFIER_RE = re.compile(
    r"\b(?:loaded|in this graph|in the graph|catalog|dataset|retrieved|context|known to|recorded|indexed)\b",
    re.I,
)

def claim_checks(answer: str, bundle: EvidenceBundle) -> list[str]:
    """Flag sentences whose claim is not backed by the evidence they cite.

    Advisory only: the function reads prose heuristically, so its findings are
    reported alongside the answer and never invalidate it.
    """
    findings: list[str] = []
    by_marker = {item.marker: item for item in bundle.items}
    pair_relations: dict[frozenset[str], set[str]] = {}
    for item in bundle.items:
        if item.kind != "edge" or len(item.entities) != 2:
            continue
        match = re.search(r"-\[:(?P<type>[A-Z_]+)\]->", item.graph_origin or "")
        if match is None:
            continue
        pair_relations.setdefault(frozenset(item.entities), set()).add(match.group("type"))

    for check in evaluate_sentences(answer):
        if check.kind != "prose" or not check.markers:
            continue
        cited = [by_marker[marker] for marker in check.markers if marker in by_marker]
        if not cited:
            continue
        text = check.text
        position = check.index + 1
        identifiers = [match.group(0).upper() for match in IDENTIFIER_RE.finditer(text)]
        for pattern, accepted, label in CLAIM_RELATIONS:
            if not pattern.search(text):
                continue
            for left, right in zip(identifiers, identifiers[1:]):
                present = pair_relations.get(frozenset((left, right)))
                if present and not present & accepted:
                    findings.append(
                        f"Sentence {position}: claims a {label} relation between "
                        f"{left} and {right}, but the cited evidence only has "
                        f"{', '.join(sorted(present))}."
                    )
        lowered = text.lower()
        named = [
            name
            for name, hints in DATASET_HINTS.items()
            if any(re.search(rf"(?<![a-z0-9]){re.escape(hint)}(?![a-z0-9])", lowered) for hint in hints)
        ]
        if len(named) == 1:
            hints = DATASET_HINTS[named[0]]
            attributed = any(
                any(hint in (item.text or "").lower() or hint in (item.source or "").lower() for hint in hints)
                for item in cited
            )
            if not attributed:
                findings.append(
                    f"Sentence {position}: names {named[0]} but none of the cited "
                    "evidence comes from that dataset."
                )

        if ABSENCE_CONCLUSION_RE.search(text):
            findings.append(
                f"Sentence {position}: treats the absence of a KEV entry as proof "
                "that the vulnerability is not exploited."
            )

        if ABSOLUTE_CLAIM_RE.search(text) and not ABSOLUTE_QUALIFIER_RE.search(text):
            findings.append(
                f"Sentence {position}: makes an absolute claim over a catalog that "
                "is only partially loaded."
            )

    return list(dict.fromkeys(findings))

def validate_citations(answer: str, bundle: EvidenceBundle) -> CitationCheck:
    """Validate every citation of ``answer`` against the Evidence Bundle.

    Returns the citations actually used (sorted by marker number), the markers
    that do not exist in the bundle and one warning per detected problem. The
    answer with ambiguous marker defects repaired is returned in
    :attr:`CitationCheck.text`.
    """
    mapping = bundle.citation_map
    valid_markers = set(mapping)
    warnings: list[str] = []

    original = answer or ""
    # Markers are collected before the repair: resolving a fused token such as
    # "[E1E99]" must neither invent nor hide the unknown "E99".
    unknown_markers: list[str] = []
    for match in re.finditer(r"E(\d+)", original):
        marker = f"E{match.group(1)}"
        if marker not in valid_markers and marker not in unknown_markers:
            unknown_markers.append(marker)

    text, repairs = repair_citation_markers(original, valid_markers)
    if repairs:
        warnings.extend(f"Repaired citation format: {note}" for note in dict.fromkeys(repairs))

    defects = find_citation_defects(text, valid_markers)
    invalid = [
        defect
        for defect in defects
        if defect.startswith(("merged", "unbracketed", "unclosed", "malformed"))
    ]
    for defect in invalid:
        warnings.append(f"Invalid evidence reference: {defect}")

    used: list[str] = []
    for match in MARKER_RE.finditer(text):
        marker = f"E{match.group(1)}"
        if marker in mapping and marker not in used:
            used.append(marker)
    if unknown_markers:
        warnings.append(
            "Unknown evidence markers (not in the Evidence Bundle): " + ", ".join(unknown_markers)
        )

    used.sort(key=_marker_sort_key)
    citations = [mapping[marker] for marker in used if mapping.get(marker)]

    checks = evaluate_sentences(text)
    claim_warnings = claim_checks(text, bundle)
    unsupported = [check for check in checks if check.kind == "prose" and not check.markers]
    if unsupported:
        warnings.append(
            f"{len(unsupported)} sentence(s) have no evidence marker; every factual "
            "claim must be supported by evidence"
        )

    identifiers = {match.group(0).upper() for match in IDENTIFIER_RE.finditer(text)}
    unknown_ids = sorted(identifier for identifier in identifiers if identifier not in bundle.entity_ids)
    if unknown_ids:
        warnings.append("Identifiers not present in evidence: " + ", ".join(unknown_ids))

    return CitationCheck(
        citations=citations,
        warnings=warnings,
        used_markers=used,
        unsupported_sentences=len(unsupported),
        unknown_identifiers=unknown_ids,
        text=text,
        unknown_markers=unknown_markers,
        repaired=list(dict.fromkeys(repairs)),
        unsupported_texts=[check.text for check in unsupported],
        sentences=checks,
        claim_warnings=claim_warnings,
    )
