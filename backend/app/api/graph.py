"""Entity search, entity details, graph paths and statistics."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query, Request

from app.api.deps import require_api_key
from app.models.api import EntityResponse, PathResponse, SearchResponse, StatisticsResponse

router = APIRouter(tags=["graph"], dependencies=[Depends(require_api_key)])


def _graph(request: Request):
    return request.app.state.graph


@router.get("/graph/search", response_model=SearchResponse)
def search(
    request: Request,
    q: str = Query(min_length=2, max_length=100),
    type: str | None = Query(default=None, max_length=20),
    limit: int = Query(default=10, ge=1, le=50),
) -> SearchResponse:
    try:
        return _graph(request).search(q, type_filter=type, limit=limit)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail={"code": "invalid_input", "message": str(exc)}) from exc


@router.get("/graph/entity/{entity_id:path}", response_model=EntityResponse)
def entity(request: Request, entity_id: str) -> EntityResponse:
    try:
        result = _graph(request).entity(entity_id)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail={"code": "invalid_input", "message": str(exc)}) from exc
    if result is None:
        raise HTTPException(
            status_code=404,
            detail={"code": "not_found", "message": f"Entity {entity_id} was not found in the loaded graph"},
        )
    return result


@router.get("/graph/path", response_model=PathResponse)
def path(
    request: Request,
    from_id: str = Query(alias="from", min_length=2, max_length=500),
    to_id: str = Query(alias="to", min_length=2, max_length=500),
    max_depth: int = Query(default=4, ge=1, le=5),
) -> PathResponse:
    try:
        return _graph(request).path(from_id, to_id, max_depth=max_depth)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail={"code": "invalid_input", "message": str(exc)}) from exc


@router.get("/statistics", response_model=StatisticsResponse)
def statistics(request: Request) -> StatisticsResponse:
    return _graph(request).statistics()
