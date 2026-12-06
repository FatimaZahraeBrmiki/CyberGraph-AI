"""Neo4j driver lifecycle and small helpers."""
from __future__ import annotations

import logging
from typing import Any

from neo4j import Driver, GraphDatabase
from neo4j.exceptions import Neo4jError, ServiceUnavailable

from app.config import get_settings

logger = logging.getLogger(__name__)

_driver: Driver | None = None


def init_driver() -> Driver:
    global _driver
    if _driver is None:
        settings = get_settings()
        _driver = GraphDatabase.driver(
            settings.neo4j_uri,
            auth=(settings.neo4j_user, settings.neo4j_password),
            connection_timeout=10,
            max_connection_lifetime=1800,
            max_connection_pool_size=50,
        )
        logger.info("Neo4j driver created for %s", settings.neo4j_uri)
    return _driver


def get_driver() -> Driver:
    if _driver is None:
        return init_driver()
    return _driver


def close_driver() -> None:
    global _driver
    if _driver is not None:
        try:
            _driver.close()
        finally:
            _driver = None


def verify_connectivity() -> bool:
    try:
        get_driver().verify_connectivity()
        return True
    except Exception as exc:  # noqa: BLE001 - health endpoint must never crash
        logger.warning("Neo4j connectivity check failed: %s", exc)
        return False


def plain(value: Any) -> Any:
    """Convert Neo4j values into JSON-safe primitives."""
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, dict):
        return {str(k): plain(v) for k, v in value.items()}
    if isinstance(value, (list, tuple, set)):
        return [plain(v) for v in value]
    # Neo4j temporal / spatial types expose iso_format().
    iso = getattr(value, "iso_format", None)
    if callable(iso):
        return iso()
    return str(value)


def node_to_dict(node: Any) -> dict[str, Any]:
    result = {key: plain(value) for key, value in node.items()}
    labels = list(node.labels) if hasattr(node, "labels") else []
    result["_label"] = labels[0] if labels else "Unknown"
    return result


def rel_to_dict(rel: Any) -> dict[str, Any]:
    # neo4j 6 Relationship exposes items() but is not itself a Mapping,
    # so dict(rel) raises ValueError.
    return {key: plain(value) for key, value in rel.items()}


def db_available() -> bool:
    try:
        with get_driver().session(database=get_settings().neo4j_database) as session:
            session.run("RETURN 1").consume()
        return True
    except (ServiceUnavailable, Neo4jError, OSError):
        return False
