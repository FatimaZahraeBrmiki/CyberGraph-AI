"""Admin ingestion runner with a single concurrent run."""
from __future__ import annotations

import logging
import threading
import uuid
from datetime import datetime, timezone
from typing import Any

from app.ingestion import loaders
from app.ingestion.pipeline import Pipeline
from app.services.retrieval import GraphService

logger = logging.getLogger(__name__)


def _iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


class IngestionManager:
    def __init__(self, graph: GraphService) -> None:
        self.graph = graph
        self._lock = threading.Lock()
        self._current_run: str | None = None
        self._runs: dict[str, dict[str, Any]] = {}

    @property
    def running(self) -> bool:
        return self._current_run is not None

    def start(self, sources: list[str], embed: bool = True) -> dict[str, Any] | None:
        with self._lock:
            if self._current_run is not None:
                return None
            run_id = str(uuid.uuid4())
            self._current_run = run_id
            self._runs[run_id] = {
                "run_id": run_id,
                "status": "started",
                "sources": sources,
                "started_at": _iso(),
                "finished_at": None,
                "stats": {},
                "error": None,
            }
        thread = threading.Thread(
            target=self._execute,
            args=(run_id, sources, embed),
            name=f"ingestion-{run_id[:8]}",
            daemon=True,
        )
        thread.start()
        return self._runs[run_id]

    def _execute(self, run_id: str, sources: list[str], embed: bool) -> None:
        run = self._runs[run_id]
        run["status"] = "running"
        try:
            result = Pipeline(self.graph.driver).run(
                sources,
                embed=embed,
                run_id=run_id,
            )
            run["status"] = "success"
            run["stats"] = result.get("stats", {})
        except Exception as exc:  # noqa: BLE001
            logger.exception("Background ingestion failed")
            run["status"] = "failed"
            run["error"] = str(exc)
        finally:
            run["finished_at"] = _iso()
            with self._lock:
                self._current_run = None
            self.graph.invalidate_statistics()

    def get(self, run_id: str) -> dict[str, Any] | None:
        if run_id in self._runs:
            return self._runs[run_id]
        try:
            with self.graph.driver.session() as session:
                return loaders.get_ingestion_run(session, run_id)
        except Exception:  # noqa: BLE001
            logger.exception("Could not read ingestion run from Neo4j")
            return None
