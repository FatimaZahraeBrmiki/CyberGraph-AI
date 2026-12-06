"""Local sentence-transformers embedding service with lazy model loading."""
from __future__ import annotations

import logging
import threading
from typing import Iterable, Sequence

from neo4j import Driver

from app.config import get_settings
from app.services.node_text import node_text

logger = logging.getLogger(__name__)


class EmbeddingUnavailable(RuntimeError):
    pass


class EmbeddingService:
    def __init__(self, model_name: str | None = None, device: str | None = None) -> None:
        settings = get_settings()
        self.model_name = model_name or settings.embedding_model
        self.device = device or settings.embedding_device
        self.dimensions = settings.embedding_dimensions
        self.query_prefix = settings.query_prefix
        self._model = None
        self._lock = threading.Lock()

    @property
    def is_loaded(self) -> bool:
        return self._model is not None

    def _load(self):
        if self._model is None:
            with self._lock:
                if self._model is None:
                    try:
                        from sentence_transformers import SentenceTransformer
                    except ImportError as exc:  # pragma: no cover - depends on optional heavy install
                        raise EmbeddingUnavailable(
                            "sentence-transformers is not installed; install backend requirements"
                        ) from exc
                    logger.info("Loading embedding model %s on %s", self.model_name, self.device)
                    self._model = SentenceTransformer(self.model_name, device=self.device)
        return self._model

    def embed_documents(self, texts: Sequence[str]) -> list[list[float]]:
        if not texts:
            return []
        model = self._load()
        vectors = model.encode(
            list(texts),
            normalize_embeddings=True,
            batch_size=get_settings().embedding_batch_size,
            show_progress_bar=False,
        )
        return [list(map(float, vector)) for vector in vectors]

    def embed_query(self, text: str) -> list[float]:
        model = self._load()
        vector = model.encode(
            [self.query_prefix + text],
            normalize_embeddings=True,
            show_progress_bar=False,
        )[0]
        return list(map(float, vector))

    def embed_nodes(
        self,
        driver: Driver,
        *,
        labels: Iterable[str] | None = None,
        reembed: bool = False,
        batch_size: int | None = None,
    ) -> dict[str, int]:
        settings = get_settings()
        selected_labels = list(labels or ("CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group"))
        allowed = {"CVE", "CWE", "CAPEC", "Technique", "Mitigation", "Group"}
        if not set(selected_labels) <= allowed:
            raise ValueError("unsupported embedding label")
        batch = batch_size or settings.embedding_batch_size
        counts: dict[str, int] = {}
        with driver.session(database=settings.neo4j_database) as session:
            for label in selected_labels:
                where = "" if reembed else "WHERE n.embedding IS NULL"
                rows = session.run(
                    f"MATCH (n:{label}) {where} RETURN n.id AS id, properties(n) AS props"
                ).data()
                embedded = 0
                for start in range(0, len(rows), batch):
                    chunk = rows[start : start + batch]
                    texts = [row["props"].get("text_for_embedding") or node_text(label, row["props"]) for row in chunk]
                    vectors = self.embed_documents(texts)
                    session.execute_write(
                        lambda tx, chunk=chunk, vectors=vectors: tx.run(
                            """
                            UNWIND $rows AS row
                            MATCH (n {id: row.id})
                            CALL db.create.setNodeVectorProperty(n, 'embedding', row.vector)
                            RETURN count(n) AS n
                            """,
                            rows=[
                                {"id": row["id"], "vector": vector}
                                for row, vector in zip(chunk, vectors)
                            ],
                        ).consume()
                    )
                    embedded += len(chunk)
                    logger.info("Embedded %s %d/%d", label, embedded, len(rows))
                counts[label] = embedded
        return counts


_embedding_service: EmbeddingService | None = None


def get_embedding_service() -> EmbeddingService:
    global _embedding_service
    if _embedding_service is None:
        _embedding_service = EmbeddingService()
    return _embedding_service
