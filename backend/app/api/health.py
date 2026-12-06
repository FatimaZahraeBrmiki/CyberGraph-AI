"""Health endpoint (no API key, so the mobile app can diagnose connectivity)."""
from __future__ import annotations

from fastapi import APIRouter, Request
from starlette.concurrency import run_in_threadpool

from app.config import get_settings
from app.models.api import HealthResponse

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse)
async def health(request: Request) -> HealthResponse:
    settings = get_settings()
    graph = request.app.state.graph
    llm = request.app.state.llm

    neo4j = await run_in_threadpool(graph.ping)
    vector_indexes: list[str] = []
    if neo4j:
        try:
            vector_indexes = await run_in_threadpool(graph.vector_index_names)
        except Exception:  # noqa: BLE001
            vector_indexes = []
    ollama, _model_present = await llm.health()
    status = "ok" if neo4j and ollama else "degraded"
    return HealthResponse(
        status=status,
        neo4j=neo4j,
        ollama=ollama,
        vector_indexes=vector_indexes,
        embedding_model=settings.embedding_model,
        llm_model=settings.ollama_model,
        version=settings.version,
    )
