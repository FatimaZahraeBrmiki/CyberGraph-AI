"""Build compact, ID-addressed evidence and validate citations."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import quote

from app.config import get_settings
from app.models.api import Citation
from app.models.evidence import EdgeEvidence, NodeEvidence, TraversalResult

MARKER_RE = re.compile(r"\[E(\d+)\]")
IDENTIFIER_RE = re.compile(
    r"\b(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|M\d{4}|G\d{4})\b"
)


@dataclass
class EvidenceItem:
    marker: str
    text: str
    citation: Citation | None = None


@dataclass
class EvidenceBundle:
    items: list[EvidenceItem] = field(default_factory=list)
    context_text: str = ""
    gaps: list[str] = field(default_factory=list)
    entity_ids: set[str] = field(default_factory=set)

    @property
    def citation_map(self) -> dict[str, Citation]:
        # Gap/context items have no citation and must never be usable as
        # evidence markers by the model.
        return {
            item.marker: item.citation
            for item in self.items
            if item.citation is not None
        }


@dataclass
class CitationCheck:
    citations: list[Citation]
    warnings: list[str] = field(default_factory=list)
    used_markers: list[str] = field(default_factory=list)
    unsupported_sentences: int = 0
    unknown_identifiers: list[str] = field(default_factory=list)


def _truncate(value: Any, limit: int = 300) -> str:
    text = " ".join(str(value or "").split())
    return text[:limit] + ("…" if len(text) > limit else "")


def _node_line(node: NodeEvidence) -> str:
    props = node.properties
    source = props.get("source") or node.label
    url = props.get("source_url") or ""
    if node.label == "CVE":
        severity = props.get("cvss_severity")
        score = props.get("cvss_score")
        cvss = f"CVSS {score} {severity}".strip() if score is not None else "CVSS: not scored"
        kev = props.get("kev_status")
        kev_text = "KEV: false"
        if kev:
            added = props.get("kev_date_added")
            kev_text = f"KEV: true (added {added})" if added else "KEV: true"
        epss = props.get("epss_score")
        epss_text = ""
        if epss is not None:
            epss_text = f" | EPSS: {epss} (percentile {props.get('epss_percentile')}, {props.get('epss_date')})"
        stub = " | STUB: no NVD description loaded" if props.get("stub") else ""
        return (
            f"NODE {node.id} | {cvss} | {kev_text}{epss_text}{stub} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "CWE":
        return (
            f"NODE {node.id} | name: {props.get('name')} | abstraction: {props.get('abstraction')} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "CAPEC":
        return (
            f"NODE {node.id} | name: {props.get('name')} | severity: {props.get('typical_severity')} | "
            f"prerequisites: \"{_truncate(props.get('prerequisites'), 200)}\" | "
            f"desc: \"{_truncate(props.get('description'), 250)}\" | source: {source} <{url}>"
        )
    if node.label == "Technique":
        tactics = ", ".join(props.get("tactics") or [])
        platforms = ", ".join(props.get("platforms") or [])
        return (
            f"NODE {node.id} | name: {props.get('name')} | tactics: {tactics} | platforms: {platforms} | "
            f"desc: \"{_truncate(props.get('description'), 250)}\" | source: {source} <{url}>"
        )
    if node.label == "Mitigation":
        return (
            f"NODE {node.id} | name: {props.get('name')} | "
            f"desc: \"{_truncate(props.get('description'), 300)}\" | source: {source} <{url}>"
        )
    if node.label == "Group":
        aliases = ", ".join(props.get("aliases") or [])
        return (
            f"NODE {node.id} | name: {props.get('name')} | aliases: {aliases} | "
            f"desc: \"{_truncate(props.get('description'), 200)}\" | source: {source} <{url}>"
        )
    if node.label == "Package":
        return (
            f"NODE {node.id} | name: {props.get('name')} | ecosystem: {props.get('ecosystem')} | "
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


class EvidenceBuilder:
    def __init__(self, max_chars: int | None = None) -> None:
        self.max_chars = max_chars or get_settings().max_context_chars

    def build(self, result: TraversalResult, question: str) -> EvidenceBundle:
        bundle = EvidenceBundle(gaps=list(dict.fromkeys(result.gaps)))
        lines: list[str] = []
        chars = 0
        marker_index = 1
        node_by_id = result.nodes

        def add(text: str, citation: Citation | None, *, count_toward_budget: bool = True) -> bool:
            nonlocal chars, marker_index
            marker = f"E{marker_index}"
            line = f"[{marker}] {text}"
            if count_toward_budget and chars + len(line) > self.max_chars:
                return False
            bundle.items.append(EvidenceItem(marker=marker, text=line, citation=citation))
            lines.append(line)
            chars += len(line) + 1
            marker_index += 1
            return True

        def node_citation(node: NodeEvidence) -> Citation:
            url = node.properties.get("source_url")
            if not url and node.label == "Package":
                # Package nodes come from OSV and do not carry a per-package
                # advisory URL. Link to the official OSV package listing so a
                # citation is always resolvable.
                name = str(node.properties.get("name") or node.id)
                url = f"https://osv.dev/list?q={quote(name, safe='')}"
            return Citation(
                marker="",
                entity_id=node.id,
                entity_type=node.label,
                source=str(node.properties.get("source") or node.label),
                url=url,
            )

        seed_ids = {seed.id for seed in result.seeds}
        # Seeds first: exact-ID matches are the most authoritative evidence.
        for seed in result.seeds:
            node = node_by_id.get(seed.id)
            if node:
                citation = node_citation(node)
                citation.relationship = f"seed ({seed.reason}, score {seed.score})"
                add(_node_line(node), citation)
                bundle.entity_ids.add(node.id)

        for path in result.paths[:10]:
            if not path.nodes:
                continue
            first = path.nodes[0]
            citation = node_citation(first)
            citation.entity_type = "Path"
            citation.relationship = path.chain
            add(_path_line(path), citation)

        edge_priority = {
            "HAS_WEAKNESS": 0,
            "MAPS_TO": 1,
            "MITIGATED_BY": 2,
            "USED_BY": 3,
            "AFFECTS": 4,
            "EXPLOITED_BY": 5,
        }
        ordered_edges = sorted(
            result.edges,
            key=lambda edge: (edge_priority.get(edge.type, 6), edge.source_id, edge.target_id),
        )
        for edge in ordered_edges:
            target = node_by_id.get(edge.target_id)
            citation = node_citation(target) if target else Citation(
                marker="",
                entity_id=edge.target_id,
                entity_type=edge.target_label,
                source=edge.source or "unknown",
                url=edge.properties.get("source_url"),
            )
            citation.relationship = f"{edge.source_id} -{edge.type}-> {edge.target_id}"
            add(_edge_line(edge), citation)

        node_priority = {
            "CWE": 0,
            "Technique": 1,
            "Mitigation": 2,
            "Group": 3,
            "Package": 4,
            "CAPEC": 5,
            "CVE": 6,
        }
        ordered_nodes = sorted(
            (node for node in node_by_id.values() if node.id not in seed_ids),
            key=lambda node: (node_priority.get(node.label, 7), node.id),
        )
        for node in ordered_nodes:
            add(_node_line(node), node_citation(node))
            bundle.entity_ids.add(node.id)

        for fact in result.analytics:
            rows = "; ".join(
                ", ".join(f"{key}={value}" for key, value in row.items() if value is not None)
                for row in fact.rows[:20]
            )
            title = fact.title.lower()
            if "epss" in title:
                url = "https://www.first.org/epss/"
            elif "mitigation" in title:
                url = "https://attack.mitre.org/mitigations/"
            else:
                url = "https://attack.mitre.org/"
            citation = Citation(
                marker="",
                entity_id=fact.title,
                entity_type="Analytics",
                source="CyberGraph analytics (derived from graph properties)",
                url=url,
            )
            add(f"ANALYTICS {fact.title} | {rows}", citation)

        # Gaps are essential but can be numerous. Keep the model-facing list
        # compact and diverse so one entity type cannot crowd out technique or
        # mitigation gaps; the API still returns the complete gap list.
        def _gap_priority(text: str) -> tuple[int, str]:
            if "threat group" in text or "ATT&CK mitigation" in text:
                return (0, text)
            if "CAPEC-586" in text or "CWE-" in text or "CVE-" in text:
                return (1, text)
            return (2, text)

        gap_budget = 1800
        gap_chars = 0
        omitted = 0
        for gap in sorted(bundle.gaps, key=_gap_priority):
            line = gap if len(gap) <= 240 else f"{gap[:237]}..."
            cost = len(line) + 8
            if gap_chars + cost > gap_budget:
                omitted += 1
                continue
            # Gaps are context, not evidence: no E-marker, so the model cannot
            # cite them as support for a factual sentence.
            lines.append(f"GAP {line}")
            gap_chars += cost
        if omitted:
            lines.append(
                f"GAP {omitted} additional mapping gaps omitted from this context; report that gaps exist."
            )

        bundle.context_text = "\n".join(lines)
        # Fill markers into citations now that numbering is final.
        for item in bundle.items:
            if item.citation:
                item.citation.marker = item.marker
        return bundle


def validate_citations(answer: str, bundle: EvidenceBundle) -> CitationCheck:
    mapping = bundle.citation_map
    used: list[str] = []
    warnings: list[str] = []
    unknown_markers: list[str] = []
    for match in MARKER_RE.finditer(answer):
        marker = f"E{match.group(1)}"
        if marker in mapping:
            if marker not in used:
                used.append(marker)
        elif marker not in unknown_markers:
            unknown_markers.append(marker)
    if unknown_markers:
        warnings.append(f"Unknown evidence markers: {', '.join(unknown_markers)}")

    citations = [mapping[marker] for marker in used if mapping.get(marker)]
    citations = sorted(citations, key=lambda citation: int(citation.marker[1:]))

    # Count claim-like sentences without any evidence marker.
    text = re.sub(r"```.*?```", "", answer, flags=re.DOTALL)
    text = re.sub(r"^#+.*$", "", text, flags=re.MULTILINE)
    text = re.sub(r"^\s*[-*]\s*", "", text, flags=re.MULTILINE)
    sentences = [segment.strip() for segment in re.split(r"(?<=[.!?])\s+|\n+", text)]
    unsupported = 0
    for sentence in sentences:
        if len(sentence) < 30:
            continue
        if sentence.lower().startswith(("answer", "evidence chain", "inferred", "limits")):
            continue
        # GAP markers/lines describe absent evidence. They are deliberately not
        # citable E-markers, so such sentences are not uncited factual claims.
        if re.match(r"^\s*GAP\b", sentence, flags=re.IGNORECASE) or re.search(
            r"\[GAP[^\]]*\]", sentence, flags=re.IGNORECASE
        ):
            continue
        if not MARKER_RE.search(sentence):
            unsupported += 1
    if unsupported:
        warnings.append(f"{unsupported} sentence(s) have no evidence marker")

    identifiers = {match.group(0).upper() for match in IDENTIFIER_RE.finditer(answer)}
    unknown_ids = sorted(identifier for identifier in identifiers if identifier not in bundle.entity_ids)
    if unknown_ids:
        warnings.append(f"Identifiers not present in evidence: {', '.join(unknown_ids)}")

    return CitationCheck(
        citations=citations,
        warnings=warnings,
        used_markers=used,
        unsupported_sentences=unsupported,
        unknown_identifiers=unknown_ids,
    )
