"""Evidence graph data structures passed from traversal to the LLM context."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any


@dataclass
class NodeEvidence:
    id: str
    label: str
    name: str
    properties: dict[str, Any] = field(default_factory=dict)

    def summary(self) -> str:
        source = self.properties.get("source") or self.label
        url = self.properties.get("source_url") or ""
        return f"{self.id} ({source}) {url}".strip()


@dataclass
class EdgeEvidence:
    type: str
    source_id: str
    source_label: str
    target_id: str
    target_label: str
    source: str | None = None
    confidence: str | None = None
    properties: dict[str, Any] = field(default_factory=dict)

    @property
    def key(self) -> tuple[str, str, str]:
        return (self.source_id, self.type, self.target_id)


@dataclass
class Seed:
    id: str
    label: str
    score: float
    reason: str
    properties: dict[str, Any] = field(default_factory=dict)


@dataclass
class PathEvidence:
    nodes: list[NodeEvidence]
    edges: list[EdgeEvidence]
    note: str | None = None

    @property
    def chain(self) -> str:
        if not self.nodes:
            return ""
        parts = [self.nodes[0].id]
        for edge, node in zip(self.edges, self.nodes[1:]):
            parts.append(f"-[{edge.type}]-> {node.id}")
        return " ".join(parts)


@dataclass
class AnalyticsFact:
    title: str
    rows: list[dict[str, Any]]
    cypher_label: str = "analytics"


@dataclass
class TraversalResult:
    seeds: list[Seed] = field(default_factory=list)
    nodes: dict[str, NodeEvidence] = field(default_factory=dict)
    edges: list[EdgeEvidence] = field(default_factory=list)
    paths: list[PathEvidence] = field(default_factory=list)
    gaps: list[str] = field(default_factory=list)
    analytics: list[AnalyticsFact] = field(default_factory=list)
    truncated: bool = False

    def add_node(self, node: NodeEvidence, cap: int) -> bool:
        if node.id in self.nodes:
            return True
        if len(self.nodes) >= cap:
            self.truncated = True
            return False
        self.nodes[node.id] = node
        return True

    def add_edge(self, edge: EdgeEvidence) -> None:
        if edge.key not in {e.key for e in self.edges}:
            self.edges.append(edge)
