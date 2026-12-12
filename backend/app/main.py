"""FastAPI application entry point."""
from __future__ import annotations

import logging
import threading
import time
import uuid
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from neo4j.exceptions import Neo4jError, ServiceUnavailable
from slowapi.errors import RateLimitExceeded
from slowapi.middleware import SlowAPIMiddleware

from app.api import admin, chat, graph, health
from app.api.deps import limiter
from app.config import get_settings
from app.db.neo4j_client import close_driver, init_driver
from app.services.embedding import get_embedding_service
from app.services.ingestion_manager import IngestionManager
from app.services.llm import LLMUnavailable, build_llm
from app.services.rag import RAGService
from app.services.retrieval import GraphService, Retriever
from app.services.traversal import GraphExpander

settings = get_settings()


def _configure_logging() -> None:
    logging.basicConfig(
        level=settings.log_level.upper(),
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
    )
    logging.getLogger("neo4j").setLevel(logging.WARNING)
    logging.getLogger("httpx").setLevel(logging.WARNING)


def _prewarm_embeddings(embedding) -> None:
    """Load the embedding model before the first user question.

    Without this, the first chat request after a restart pays the model load
    (measured at ~77 s on this machine) inside its retrieval budget.
    """
    log = logging.getLogger("app")
    started = time.time()
    try:
        embedding.embed_query("warm-up")
        log.info("embedding model ready in %.1fs", time.time() - started)
    except Exception:  # noqa: BLE001 - warm-up must never block startup
        log.exception("embedding warm-up failed")


def _error(status: int, code: str, message: str) -> JSONResponse:
    return JSONResponse(status_code=status, content={"error": {"code": code, "message": message}})


@asynccontextmanager
async def lifespan(app: FastAPI):
    _configure_logging()
    driver = init_driver()
    embedding = get_embedding_service()
    graph_service = GraphService(driver, embedding)
    retriever = Retriever(driver, embedding)
    expander = GraphExpander(driver)
    llm = build_llm()
    app.state.graph = graph_service
    app.state.retriever = retriever
    app.state.expander = expander
    app.state.llm = llm
    app.state.rag = RAGService(retriever, expander, graph_service, llm)
    app.state.ingestion = IngestionManager(graph_service)
    app.state.started_at = time.time()
    threading.Thread(
        target=_prewarm_embeddings, args=(embedding,), name="embedding-warmup", daemon=True
    ).start()
    logging.getLogger("app").info(
        "CyberGraph AI %s started (Neo4j %s, LLM %s %s)",
        settings.version,
        settings.neo4j_uri,
        settings.llm_provider,
        settings.gemini_model if settings.llm_provider == "gemini" else settings.ollama_model,
    )
    try:
        yield
    finally:
        close_driver()


def create_app() -> FastAPI:
    app = FastAPI(
        title="CyberGraph AI",
        version=settings.version,
        description="Cybersecurity knowledge graph RAG backend (NVD, CWE, CAPEC, ATT&CK, KEV, EPSS, OSV).",
        lifespan=lifespan,
    )
    app.state.limiter = limiter
    app.add_exception_handler(RateLimitExceeded, _rate_limit_handler)

    if settings.cors_origin_list:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=settings.cors_origin_list,
            allow_credentials=False,
            allow_methods=["GET", "POST", "OPTIONS"],
            allow_headers=[
                "X-API-Key",
                "X-Admin-Key",
                "X-Client",
                "X-Request-ID",
                "Content-Type",
                "Authorization",
            ],
        )

    if settings.enable_rate_limit:
        app.add_middleware(SlowAPIMiddleware)

    @app.middleware("http")
    async def request_context(request: Request, call_next):
        request_id = request.headers.get("X-Request-ID") or uuid.uuid4().hex
        started = time.perf_counter()
        content_length = request.headers.get("content-length")
        if content_length:
            try:
                if int(content_length) > settings.max_request_body_bytes:
                    return _error(413, "request_too_large", "Request body exceeds the allowed size")
            except ValueError:
                return _error(400, "invalid_input", "Invalid Content-Length header")
        try:
            response = await call_next(request)
        except Exception:  # noqa: BLE001
            logging.getLogger("app").exception("Unhandled request error id=%s", request_id)
            raise
        duration_ms = int((time.perf_counter() - started) * 1000)
        response.headers["X-Request-ID"] = request_id
        response.headers["X-Content-Type-Options"] = "nosniff"
        logging.getLogger("api").info(
            "%s %s -> %s %dms id=%s",
            request.method,
            request.url.path,
            response.status_code,
            duration_ms,
            request_id,
        )
        return response

    @app.exception_handler(HTTPException)
    async def http_exception_handler(request: Request, exc: HTTPException):
        detail = exc.detail
        if isinstance(detail, dict):
            code = detail.get("code", "http_error")
            message = detail.get("message", "Request failed")
        else:
            code = "http_error"
            message = str(detail)
        headers = getattr(exc, "headers", None)
        return JSONResponse(status_code=exc.status_code, content={"error": {"code": code, "message": message}}, headers=headers)

    @app.exception_handler(RequestValidationError)
    async def validation_handler(request: Request, exc: RequestValidationError):
        errors = []
        for error in exc.errors()[:10]:
            errors.append(
                {
                    "location": ".".join(str(part) for part in error.get("loc", [])),
                    "type": error.get("type"),
                    "message": error.get("msg"),
                }
            )
        return JSONResponse(
            status_code=422,
            content={
                "error": {
                    "code": "invalid_request",
                    "message": "Request validation failed",
                    "details": errors,
                }
            },
        )

    @app.exception_handler(LLMUnavailable)
    async def llm_handler(request: Request, exc: LLMUnavailable):
        logging.getLogger("app").warning("LLM unavailable: %s", exc)
        return _error(503, "llm_unavailable", "The local Ollama model is unavailable")

    async def graph_handler(request: Request, exc: Exception):
        logging.getLogger("app").warning("Graph unavailable: %s", exc)
        return _error(503, "graph_unavailable", "The knowledge graph is unavailable")

    app.add_exception_handler(Neo4jError, graph_handler)
    app.add_exception_handler(ServiceUnavailable, graph_handler)

    @app.exception_handler(Exception)
    async def generic_handler(request: Request, exc: Exception):
        logging.getLogger("app").exception("Unhandled exception")
        return _error(500, "internal_error", "Internal server error")

    for router in (chat.router, graph.router, admin.router, health.router):
        app.include_router(router, prefix="/api")

    @app.get("/", include_in_schema=False)
    def root():
        return {
            "name": settings.app_name,
            "version": settings.version,
            "docs": "/docs",
            "health": "/api/health",
        }

    return app


async def _rate_limit_handler(request: Request, exc: RateLimitExceeded):
    return _error(429, "rate_limited", "Rate limit exceeded; retry later")


app = create_app()
