"""Deterministic context-utilisation diagnostic for the RAG evaluation.

RAGAS judges context precision with an LLM. That metric is expensive, needs a
judge quota, and on this host it stalls, which is why the V2 campaign could not
complete it. This script reports a companion measure that uses no model at all
and is therefore reproducible:

* `context_utilisation` — share of retrieved contexts that mention at least one
  entity the frozen reference expects. A context with none of the expected
  entities is noise for that question.
* `entity_coverage` — share of the expected entity ids that appear in at
  least one retrieved context. It is the retrieval-side counterpart of RAGAS'
  context recall.

Both numbers are computed on the *stored* dataset, so the same code reproduces
V1 and V2 and the two are directly comparable. Expected ids are read from the
dataset `reference` field, which the benchmark froze from Cypher; nothing is
invented here.

    python scripts/context_precision.py \
        --dataset reports/ragas/ragas_dataset.json \
        --dataset reports/ragas/v2/ragas_dataset.json \
        --json reports/ragas/context_precision.json
"""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path
from typing import Any

ID_PATTERN = re.compile(
    r"\b(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|G\d{4}|M\d{4})\b"
)


def expected_ids(reference: str) -> set[str]:
    return {value.upper() for value in ID_PATTERN.findall(reference or "")}


def score_question(row: dict[str, Any]) -> dict[str, Any]:
    wanted = expected_ids(row.get("reference", ""))
    contexts = [str(context) for context in row.get("contexts", [])]
    if not contexts:
        return {
            "id": row.get("id"),
            "category": row.get("category"),
            "contexts": 0,
            "expected_ids": sorted(wanted),
            "context_utilisation": None,
            "entity_coverage": None,
        }
    relevant = 0
    seen: set[str] = set()
    for context in contexts:
        upper = context.upper()
        hits = {value for value in wanted if value in upper}
        if hits:
            relevant += 1
            seen |= hits
    return {
        "id": row.get("id"),
        "category": row.get("category"),
        "contexts": len(contexts),
        "expected_ids": sorted(wanted),
        "context_utilisation": round(relevant / len(contexts), 4),
        "entity_coverage": round(len(seen) / len(wanted), 4) if wanted else None,
    }


def mean(values: list[float]) -> float | None:
    return round(sum(values) / len(values), 4) if values else None


def evaluate(path: Path) -> dict[str, Any]:
    rows = json.loads(path.read_text(encoding="utf-8"))
    per_question = [score_question(row) for row in rows]
    utilisation = [
        item["context_utilisation"]
        for item in per_question
        if item["context_utilisation"] is not None
    ]
    coverage = [
        item["entity_coverage"] for item in per_question if item["entity_coverage"] is not None
    ]
    return {
        "dataset": str(path),
        "questions": len(per_question),
        "contexts_total": sum(item["contexts"] for item in per_question),
        "context_utilisation": mean(utilisation),
        "entity_coverage": mean(coverage),
        "per_question": per_question,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dataset",
        action="append",
        required=True,
        help="ragas_dataset.json to analyse; repeat for several runs",
    )
    parser.add_argument("--json", default=None, help="write the full result as JSON")
    args = parser.parse_args()

    results = []
    for value in args.dataset:
        path = Path(value)
        if not path.exists():
            print(f"missing dataset: {path}")
            return 1
        result = evaluate(path)
        results.append(result)
        print(
            f"{path}: {result['questions']} questions, "
            f"{result['contexts_total']} contexts, "
            f"utilisation={result['context_utilisation']}, "
            f"couverture={result['entity_coverage']}"
        )
        worst = sorted(
            (
                item
                for item in result["per_question"]
                if item["context_utilisation"] is not None
            ),
            key=lambda item: item["context_utilisation"],
        )[:5]
        for item in worst:
            print(
                f"  {item['id']}: utilisation={item['context_utilisation']}, "
                f"couverture={item['entity_coverage']}, contextes={item['contexts']}"
            )

    if args.json:
        output = Path(args.json)
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(results, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"written {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
