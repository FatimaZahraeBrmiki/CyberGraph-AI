"""API contract tests with fake services (no live Neo4j/Ollama)."""
from __future__ import annotations

import os

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.models.api import (
    ChatResponse,
    Citation,
    EntityResponse,
    GraphEdgeRef,
    GraphNodeRef,
    GraphPathModel,
    PathResponse,
    SearchResponse,
    SearchResult,
    StatisticsResponse,
)

APP_KEY = os.environ["APP_API_KEY"]
ADMIN_KEY = os.environ["ADMIN_API_KEY"]
HEADERS = {"X-API-Key": APP_KEY}
ADMIN_HEADERS = {"X-Admin-Key": ADMIN_KEY}


class FakeRAG:
    async def answer(self, message, conversation_id=None, max_depth=4, include_derived=False):
        return ChatResponse(
            conversation_id=conversation_id or "test-conversation",
            answer_markdown="## Answer\nCVE-2021-44228 is known exploited [E1].",
            citations=[
                Citation(
                    marker="E1",
                    entity_id="CVE-2021-44228",
                    entity_type="CVE",
                    source="NVD",
                    url="https://nvd.nist.gov/vuln/detail/CVE-2021-44228",
                )
            ],
            graph_paths=[],
            gaps=[],
            warnings=[],
            query_type="lookup",
        )


class FakeGraph:
    def search(self, q, type_filter=None, limit=10):
        return SearchResponse(
            results=[SearchResult(id="CWE-502", type="CWE", name="Deserialization", snippet="...", score=1.0)]
        )

    def entity(self, entity_id):
        if entity_id == "missing":
            return None
        return EntityResponse(
            id=entity_id,
            type="CWE",
            name="Deserialization of Untrusted Data",
            description="...",
            properties={"abstraction": "Base"},
            relationships=[],
            sources=[],
        )

    def path(self, from_id, to_id, max_depth=4):
        return PathResponse(
            paths=[
                GraphPathModel(
                    nodes=[GraphNodeRef(id=from_id, type="CWE"), GraphNodeRef(id=to_id, type="Technique")],
                    edges=[GraphEdgeRef(type="MAPS_TO", source="MITRE", confidence="official")],
                )
            ]
        )

    def statistics(self):
        return StatisticsResponse(
            nodes={"CVE": 1, "CWE": 1},
            relationships={"HAS_WEAKNESS": 1},
            last_ingestion="2026-12-03T00:00:00Z",
            sources=[{"name": "NVD"}],
            models={"llm": "test", "embedding": "test"},
        )

    def ping(self):
        return True

    def vector_index_names(self):
        return ["cve_embedding", "cwe_embedding"]


class FakeLLMHealth:
    async def health(self):
        return True, True


class FakeIngestion:
    def __init__(self, started=True):
        self.started = started

    def start(self, sources, embed=True):
        if not self.started:
            return None
        return {"run_id": "run-1", "status": "started", "sources": sources}

    def get(self, run_id):
        if run_id == "run-1":
            return {
                "run_id": "run-1",
                "status": "success",
                "sources": ["kev"],
                "started_at": "2026-12-03T00:00:00Z",
                "finished_at": "2026-12-03T00:01:00Z",
                "stats": {"kev": {"loaded": 5}},
                "error": None,
            }
        return None


@pytest.fixture()
def client():
    with TestClient(app) as test_client:
        app.state.rag = FakeRAG()
        app.state.graph = FakeGraph()
        app.state.llm = FakeLLMHealth()
        app.state.ingestion = FakeIngestion()
        yield test_client


def test_health_no_auth(client):
    response = client.get("/api/health")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert body["neo4j"] is True
    assert "cve_embedding" in body["vector_indexes"]


def test_cors_preflight_allows_flutter_client_header(client):
    response = client.options(
        "/api/health",
        headers={
            "Origin": "http://127.0.0.1:8080",
            "Access-Control-Request-Method": "GET",
            "Access-Control-Request-Headers": "x-api-key,x-client",
        },
    )
    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == "http://127.0.0.1:8080"
    allowed = response.headers["access-control-allow-headers"].lower()
    assert "x-client" in allowed
    assert "x-api-key" in allowed


def test_chat_requires_api_key(client):
    response = client.post("/api/chat", json={"message": "What is CVE-2021-44228?"})
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"


def test_chat_success_and_validation(client):
    response = client.post(
        "/api/chat",
        headers=HEADERS,
        json={"message": "What is CVE-2021-44228?", "conversation_id": "abc"},
    )
    assert response.status_code == 200
    body = response.json()
    assert body["conversation_id"] == "abc"
    assert body["citations"][0]["marker"] == "E1"
    empty = client.post("/api/chat", headers=HEADERS, json={"message": "   "})
    assert empty.status_code == 422
    assert empty.json()["error"]["code"] == "invalid_request"


def test_request_body_limit(client):
    response = client.post(
        "/api/chat",
        headers=HEADERS,
        json={"message": "A" * 9000},
    )
    assert response.status_code == 413
    assert response.json()["error"]["code"] == "request_too_large"


def test_graph_search_and_entity(client):
    response = client.get("/api/graph/search", headers=HEADERS, params={"q": "deserialization"})
    assert response.status_code == 200
    assert response.json()["results"][0]["id"] == "CWE-502"
    too_short = client.get("/api/graph/search", headers=HEADERS, params={"q": "a"})
    assert too_short.status_code == 422

    entity = client.get("/api/graph/entity/CWE-502", headers=HEADERS)
    assert entity.status_code == 200
    assert entity.json()["type"] == "CWE"
    missing = client.get("/api/graph/entity/missing", headers=HEADERS)
    assert missing.status_code == 404
    assert missing.json()["error"]["code"] == "not_found"


def test_graph_path_and_statistics(client):
    path = client.get(
        "/api/graph/path",
        headers=HEADERS,
        params={"from": "CWE-502", "to": "T1190", "max_depth": 4},
    )
    assert path.status_code == 200
    assert path.json()["paths"][0]["nodes"][0]["id"] == "CWE-502"
    bad_depth = client.get(
        "/api/graph/path",
        headers=HEADERS,
        params={"from": "CWE-502", "to": "T1190", "max_depth": 9},
    )
    assert bad_depth.status_code == 422
    stats = client.get("/api/statistics", headers=HEADERS)
    assert stats.status_code == 200
    assert stats.json()["nodes"]["CVE"] == 1


def test_admin_auth_and_lifecycle(client):
    no_key = client.post("/api/admin/ingestion", json={"sources": ["kev"]})
    assert no_key.status_code == 401
    wrong_key = client.post(
        "/api/admin/ingestion", headers=HEADERS, json={"sources": ["kev"]}
    )
    assert wrong_key.status_code == 401
    invalid = client.post(
        "/api/admin/ingestion", headers=ADMIN_HEADERS, json={"sources": ["not-a-source"]}
    )
    assert invalid.status_code == 400
    started = client.post(
        "/api/admin/ingestion", headers=ADMIN_HEADERS, json={"sources": ["kev"], "embed": False}
    )
    assert started.status_code == 202
    assert started.json()["run_id"] == "run-1"
    status = client.get("/api/admin/ingestion/run-1", headers=ADMIN_HEADERS)
    assert status.status_code == 200
    assert status.json()["status"] == "success"
    missing = client.get("/api/admin/ingestion/nope", headers=ADMIN_HEADERS)
    assert missing.status_code == 404


def test_concurrent_ingestion_rejected(client):
    app.state.ingestion = FakeIngestion(started=False)
    response = client.post(
        "/api/admin/ingestion", headers=ADMIN_HEADERS, json={"sources": ["kev"]}
    )
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "ingestion_running"
