"""Pydantic request/response models for the public API."""
from __future__ import annotations

import re
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

ENTITY_ID_RE = re.compile(
    r"(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|M\d{4}|G\d{4})",
    re.IGNORECASE,
)


class ChatOptions(BaseModel):
    max_depth: int = Field(default=4, ge=1, le=5)
    include_derived: bool = False


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=1000)
    conversation_id: str | None = Field(default=None, max_length=100)
    options: ChatOptions = Field(default_factory=ChatOptions)

    @field_validator("message")
    @classmethod
    def _clean(cls, value: str) -> str:
        value = "".join(ch for ch in value if ch == "\n" or ch == "\t" or ord(ch) >= 32)
        value = value.strip()
        if not value:
            raise ValueError("message must not be empty")
        return value


class Citation(BaseModel):
    marker: str
    entity_id: str
    entity_type: str
    source: str
    url: str | None = None
    relationship: str | None = None


class GraphNodeRef(BaseModel):
    id: str
    type: str


class GraphEdgeRef(BaseModel):
    type: str
    source: str | None = None
    confidence: str | None = None


class GraphPathModel(BaseModel):
    nodes: list[GraphNodeRef]
    edges: list[GraphEdgeRef]


class Timings(BaseModel):
    retrieval: int = 0
    expansion: int = 0
    generation: int = 0


class ChatResponse(BaseModel):
    conversation_id: str
    answer_markdown: str
    citations: list[Citation] = Field(default_factory=list)
    graph_paths: list[GraphPathModel] = Field(default_factory=list)
    gaps: list[str] = Field(default_factory=list)
    warnings: list[str] = Field(default_factory=list)
    timings_ms: Timings = Field(default_factory=Timings)
    query_type: str | None = None


class SearchResult(BaseModel):
    id: str
    type: str
    name: str | None = None
    snippet: str | None = None
    score: float


class SearchResponse(BaseModel):
    results: list[SearchResult]


class RelatedNode(BaseModel):
    id: str
    type: str
    name: str | None = None


class RelationshipModel(BaseModel):
    type: str
    direction: Literal["out", "in"]
    target: RelatedNode
    source: str | None = None
    confidence: str | None = None
    evidence: str | None = None


class SourceRef(BaseModel):
    name: str
    url: str


class EntityResponse(BaseModel):
    id: str
    type: str
    name: str | None = None
    description: str | None = None
    properties: dict[str, Any] = Field(default_factory=dict)
    relationships: list[RelationshipModel] = Field(default_factory=list)
    sources: list[SourceRef] = Field(default_factory=list)
    truncated: bool = False


class PathResponse(BaseModel):
    paths: list[GraphPathModel]
    truncated: bool = False


class HealthResponse(BaseModel):
    status: Literal["ok", "degraded"]
    neo4j: bool
    ollama: bool
    vector_indexes: list[str] = Field(default_factory=list)
    embedding_model: str
    llm_model: str
    version: str


class StatisticsResponse(BaseModel):
    nodes: dict[str, int] = Field(default_factory=dict)
    relationships: dict[str, int] = Field(default_factory=dict)
    last_ingestion: str | None = None
    sources: list[dict[str, Any]] = Field(default_factory=list)
    models: dict[str, str] = Field(default_factory=dict)


class IngestionRequest(BaseModel):
    sources: list[str] = Field(min_length=1, max_length=20)
    embed: bool = True

    @field_validator("sources")
    @classmethod
    def _sources(cls, values: list[str]) -> list[str]:
        cleaned = []
        for value in values:
            value = value.strip().lower()
            if not re.fullmatch(r"[a-z0-9:_\-]{1,80}", value):
                raise ValueError(f"invalid source token: {value!r}")
            cleaned.append(value)
        return cleaned


class IngestionStarted(BaseModel):
    run_id: str
    status: str


class IngestionStatus(BaseModel):
    run_id: str
    status: str
    sources: list[str] = Field(default_factory=list)
    started_at: str | None = None
    finished_at: str | None = None
    stats: dict[str, Any] = Field(default_factory=dict)
    error: str | None = None


class ErrorBody(BaseModel):
    code: str
    message: str


class ErrorResponse(BaseModel):
    error: ErrorBody


class ReasoningRequest(BaseModel):
    """Internal helper surface used by tests/benchmarks; not exposed by default."""

    message: str = Field(min_length=1, max_length=1000)
    max_depth: int = Field(default=4, ge=1, le=5)
    include_derived: bool = False
