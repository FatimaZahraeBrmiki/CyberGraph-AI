"""Create constraints, fulltext and vector indexes (idempotent)."""
from __future__ import annotations

import logging
import re
from pathlib import Path

from app.db.neo4j_client import get_driver

logger = logging.getLogger(__name__)
SCHEMA_PATH = Path(__file__).with_name("schema.cypher")


def _statements() -> list[str]:
    text = SCHEMA_PATH.read_text(encoding="utf-8")
    text = re.sub(r"//.*?$", "", text, flags=re.MULTILINE)
    return [statement.strip() for statement in text.split(";") if statement.strip()]


def init_schema() -> None:
    driver = get_driver()
    with driver.session() as session:
        for statement in _statements():
            session.run(statement).consume()
            logger.info("schema: %s", statement.splitlines()[0][:80])
    logger.info("Schema initialized (%d statements)", len(_statements()))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    init_schema()
