"""Protected ingestion administration endpoints."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import JSONResponse

from app.api.deps import require_admin_key
from app.ingestion.pipeline import NVD_PREFIXES, VALID_SOURCES
from app.models.api import IngestionRequest, IngestionStarted, IngestionStatus

router = APIRouter(tags=["admin"], dependencies=[Depends(require_admin_key)])


def _validate_sources(sources: list[str]) -> None:
    for source in sources:
        if source not in VALID_SOURCES and not source.startswith(NVD_PREFIXES):
            raise HTTPException(
                status_code=400,
                detail={"code": "invalid_source", "message": f"Unknown ingestion source: {source}"},
            )


@router.post("/admin/ingestion", response_model=IngestionStarted, status_code=202)
def start_ingestion(request: Request, body: IngestionRequest) -> JSONResponse:
    _validate_sources(body.sources)
    manager = request.app.state.ingestion
    started = manager.start(body.sources, embed=body.embed)
    if started is None:
        raise HTTPException(
            status_code=409,
            detail={"code": "ingestion_running", "message": "Another ingestion run is already in progress"},
        )
    return JSONResponse(
        status_code=202,
        content={"run_id": started["run_id"], "status": started["status"]},
    )


@router.get("/admin/ingestion/{run_id}", response_model=IngestionStatus)
def ingestion_status(request: Request, run_id: str) -> IngestionStatus:
    run = request.app.state.ingestion.get(run_id)
    if not run:
        raise HTTPException(
            status_code=404,
            detail={"code": "not_found", "message": f"Ingestion run {run_id} was not found"},
        )
    return IngestionStatus(
        run_id=run.get("run_id", run_id),
        status=run.get("status", "unknown"),
        sources=run.get("sources") or [],
        started_at=run.get("started_at"),
        finished_at=run.get("finished_at"),
        stats=run.get("stats") or {},
        error=run.get("error"),
    )
