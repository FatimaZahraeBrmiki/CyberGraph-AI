"""Ingestion command line interface.

Examples:
  python -m app.ingestion.cli --sources cwe capec attack kev nvd-kev nvd-keyword:log4j epss osv --embed
  python -m app.ingestion.cli --sources kev epss nvd-incremental --embed
"""
from __future__ import annotations

import argparse
import logging
import sys

from app.config import get_settings
from app.ingestion.pipeline import INITIAL_SOURCES, Pipeline


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="CyberGraph AI ingestion pipeline")
    parser.add_argument(
        "--sources",
        nargs="+",
        default=INITIAL_SOURCES,
        help="cwe capec attack kev nvd-kev nvd-incremental nvd-keyword:<term> nvd-ids:<id,...> epss osv (or all/initial)",
    )
    parser.add_argument("--embed", action="store_true", help="generate embeddings with the local model")
    parser.add_argument("--limit", type=int, default=None, help="cap NVD KEV / keyword / OSV records")
    parser.add_argument("--force-download", action="store_true", help="ignore the download cache")
    parser.add_argument("--log-level", default=None)
    args = parser.parse_args(argv)

    settings = get_settings()
    logging.basicConfig(
        level=(args.log_level or settings.log_level).upper(),
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
    )
    pipeline = Pipeline()
    try:
        result = pipeline.run(
            args.sources,
            embed=args.embed,
            limit=args.limit,
            force_download=args.force_download,
        )
    except Exception as exc:  # noqa: BLE001
        print(f"Ingestion failed: {exc}", file=sys.stderr)
        return 1
    print(f"Run {result['run_id']} complete: {result['stats'].get('duration_seconds', 0)}s")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
