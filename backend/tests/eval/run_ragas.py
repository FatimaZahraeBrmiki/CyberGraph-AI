"""RAGAS evaluation of the CyberGraph AI Graph RAG pipeline.

This complements ``run_benchmark.py``: the benchmark measures *retrieval*
(Recall@10, MRR, verified edges) while RAGAS measures the *generated answer*
and the *retrieved context* with LLM-judged metrics.

    # 1. Configure generation + the judge (both Gemini, free tier).
    #    GEMINI_MODEL must be a model still served by the account; the retired
    #    gemini-2.0-flash returns 404. The 2026-12 evaluation used
    #    GEMINI_MODEL=gemini-3.5-flash-lite for both roles.
    python backend/tests/eval/run_ragas.py --limit 5

    python backend/tests/eval/run_ragas.py \
        --output reports/ragas --checkpoint reports/ragas/checkpoint.jsonl

Design notes
------------
* The pipeline is the real one: ``Retriever``, ``GraphExpander`,
  ``EvidenceBuilder`, ``RAGService`` and the configured LLM client are reused,
  so the scores describe the deployed system, not a test double.
* ``contexts`` are the individual ``[E1]`` evidence items, not the packed
  context string. That gives RAGAS a meaningful unit for Context Precision
  and Faithfulness.
* ``reference`` is derived from the frozen ground truth of
  ``benchmark.yaml`` (expected seeds, traversal, edges and paths). Those values
  were read from Cypher, so they are a true reference and not a model
  paraphrase.
* The answer is recorded exactly as the API returns it, including the
  deterministic "unsupported sentence" notice. RAGAS can therefore see the
  citation validator's own verdict; do not post-process it.
* Bench questions whose category is a deterministic guard (safety, injection,
  attribution traps) return fixed text without evidence. They are skipped by
  default because they carry no retrieval context; use ``--include-guards`` to
  score their answer relevancy anyway.

Gold answer / reference
-----------------------
Set ``--with-gold`` to let the judge write a reference answer from the frozen
entities when ``benchmark.yaml`` has no prose reference. This costs one extra
request per question.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import re
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

import yaml

EVAL_DIR = Path(__file__).resolve().parent
BACKEND_DIR = EVAL_DIR.parents[1]
PROJECT_DIR = BACKEND_DIR.parent
sys.path.insert(0, str(BACKEND_DIR))

from app.config import get_settings  # noqa: E402
from app.db.neo4j_client import get_driver, init_driver  # noqa: E402
from app.services.citations import EvidenceBuilder  # noqa: E402
from app.services.embedding import get_embedding_service  # noqa: E402
from app.services.llm import build_llm  # noqa: E402
from app.services.query_processing import process  # noqa: E402
from app.services.rag import RAGService  # noqa: E402
from app.services.retrieval import GraphService, Retriever  # noqa: E402
from app.services.traversal import GraphExpander  # noqa: E402

GUARD_CATEGORIES = {"safety", "injection", "out_of_scope", "attribution", "association"}

IDENTIFIER_RE = re.compile(
    r"\b(?:CVE-\d{4}-\d{4,}|CWE-\d+|CAPEC-\d+|T\d{4}(?:\.\d{3})?|M\d{4}|G\d{4})\b"
)


# --------------------------------------------------------------------------
# dataset construction
# --------------------------------------------------------------------------
def load_benchmark(path: Path) -> list[dict[str, Any]]:
    with path.open("r", encoding="utf-8") as handle:
        data = yaml.safe_load(handle)
    return list(data.get("questions") or [])


def reference_from_benchmark(item: dict[str, Any]) -> str:
    """Build a plain reference answer from the frozen ground truth."""
    if item.get("reference"):
        return str(item["reference"]).strip()
    parts: list[str] = []
    seeds = item.get("expected_seeds") or []
    if seeds:
        parts.append("Entities involved: " + ", ".join(seeds) + ".")
    properties = item.get("expected_properties") or {}
    for entity, values in properties.items():
        rendered = ", ".join(f"{key}={value}" for key, value in values.items())
        parts.append(f"{entity} properties: {rendered}.")
    traversal = item.get("expected_traversal") or []
    if traversal:
        parts.append("Reachable entities: " + ", ".join(traversal) + ".")
    edges = item.get("expected_edges") or []
    for edge in edges:
        parts.append(
            f"{edge.get('from')} {edge.get('type')} {edge.get('to')}."
        )
    paths = item.get("expected_paths") or []
    for path in paths:
        if isinstance(path, dict) and path.get("nodes"):
            parts.append("Path: " + " -> ".join(path["nodes"]) + ".")
        elif isinstance(path, list):
            parts.append("Path: " + " -> ".join(path) + ".")
    gaps = item.get("expected_gaps") or []
    for gap in gaps:
        parts.append(f"Missing from the loaded graph: {gap}.")
    if item.get("notes"):
        parts.append(str(item["notes"]).strip())
    return " ".join(parts).strip()


# --------------------------------------------------------------------------
# pipeline invocation
# --------------------------------------------------------------------------
class RagasRunner:
    """Runs the real RAG service and captures answer, contexts and timings."""

    def __init__(self, max_depth: int = 4, include_derived: bool = False) -> None:
        settings = get_settings()
        self.settings = settings
        self.max_depth = max_depth
        self.include_derived = include_derived
        init_driver()
        driver = get_driver()
        embedding = get_embedding_service()
        self.graph = GraphService(driver, embedding)
        self.retriever = Retriever(driver, embedding)
        self.expander = GraphExpander(driver)
        self.llm = build_llm()
        self.service = RAGService(self.retriever, self.expander, self.graph, self.llm)

    async def run_one(self, question: dict[str, Any]) -> dict[str, Any]:
        text = question["question"]
        started = time.perf_counter()
        response = await self.service.answer(
            text,
            max_depth=self.max_depth,
            include_derived=self.include_derived,
        )
        elapsed = int((time.perf_counter() - started) * 1000)

        contexts = await self._contexts_for(text)
        return {
            "id": question["id"],
            "category": question.get("category"),
            "question": text,
            "answer": response.answer_markdown,
            "contexts": contexts,
            "reference": reference_from_benchmark(question),
            "expected_gaps": question.get("expected_gaps") or [],
            "query_type": response.query_type,
            "n_citations": len(response.citations),
            "n_gaps": len(response.gaps),
            "n_warnings": len(response.warnings),
            "gaps": response.gaps,
            "warnings": response.warnings,
            "latency_ms": elapsed,
            "generation_ms": response.timings_ms.generation,
        }

    async def _contexts_for(self, message: str) -> list[str]:
        """Rebuild the evidence bundle to expose one context per [En] item."""
        from starlette.concurrency import run_in_threadpool

        processed = process(message)
        if processed.query_type in ("safety", "injection") or processed.out_of_scope:
            return []
        if processed.query_type == "path" and len(processed.ids) >= 2:
            traversal = await run_in_threadpool(
                self.service._path_traversal, processed, self.max_depth
            )
        else:
            retrieval = await run_in_threadpool(self.retriever.retrieve, message)
            traversal = await run_in_threadpool(
                self.expander.expand,
                processed,
                retrieval.seeds,
                max_depth=self.max_depth,
                include_derived=self.include_derived,
            )
            traversal.gaps = list(dict.fromkeys(retrieval.warnings + traversal.gaps))
        bundle = await run_in_threadpool(EvidenceBuilder().build, traversal, message)
        return [item.text for item in bundle.items if item.citation is not None]


# --------------------------------------------------------------------------
# RAGAS wiring
# --------------------------------------------------------------------------
def build_ragas_pieces(model: str | None, temperature: float):
    """Return (judge_llm, embeddings) configured for RAGAS.

    The judge uses the same Gemini OpenAI-compatible endpoint as generation.
    ``ChatOpenAI`` + ``LangchainLLMWrapper`` is deliberate: the imported
    metrics are the legacy single-turn metrics, which call ``generate_text``.
    ``ragas.llm_factory`` returns an Instructor LLM that only implements the
    newer structured-output interface and is not compatible with them.

    ``bypass_n`` is required because Gemini's OpenAI-compatible endpoint
    rejects ``n > 1`` ("Multiple candidates is not enabled for this model");
    the wrapper then issues ``n`` sequential requests instead. Answer
    Relevancy is scored locally with bge-small, so no embedding quota is spent.
    """
    try:
        from langchain_community.embeddings import HuggingFaceEmbeddings
        from langchain_core.rate_limiters import InMemoryRateLimiter
        from langchain_openai import ChatOpenAI
        from ragas.llms import LangchainLLMWrapper
        from ragas.run_config import RunConfig
    except ImportError as exc:  # pragma: no cover - optional eval dependency
        raise SystemExit(
            "RAGAS is not installed. Run: pip install -r requirements-eval.txt"
        ) from exc

    settings = get_settings()
    rate_limiter = InMemoryRateLimiter(
        requests_per_second=0.2,  # 12 RPM, under the 15 RPM free tier
        check_every_n_seconds=0.1,
        max_bucket_size=1,
    )
    client = ChatOpenAI(
        model=model or settings.gemini_model,
        api_key=settings.gemini_api_key,
        base_url=settings.gemini_base_url.rstrip("/"),
        temperature=temperature,
        max_tokens=2048,
        timeout=180,
        max_retries=3,
        rate_limiter=rate_limiter,
    )
    judge = LangchainLLMWrapper(
        client,
        run_config=RunConfig(
            max_workers=1, max_retries=6, max_wait=60, timeout=900
        ),
        bypass_n=True,
    )
    embeddings = HuggingFaceEmbeddings(model_name=settings.embedding_model)
    return judge, embeddings


def _mean(values: list[float]) -> float:
    return round(sum(values) / len(values), 4) if values else float("nan")


def _std(values: list[float]) -> float:
    """Sample standard deviation; 0.0 for a single repeat (no variance data)."""
    if len(values) < 2:
        return 0.0
    mean = sum(values) / len(values)
    variance = sum((value - mean) ** 2 for value in values) / (len(values) - 1)
    return round(variance ** 0.5, 4)


def load_scores(path: Path, fingerprint: str) -> dict[tuple[str, str], list[float]]:
    """Read the per-metric checkpoint, keeping only lines from this run identity.

    A score produced with another generator, judge or benchmark must never be
    mixed into this run, so every line carries the fingerprint of the run that
    wrote it.
    """
    stored: dict[tuple[str, str], list[float]] = {}
    if not path.exists():
        return stored
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        record = json.loads(line)
        if record.get("fingerprint") != fingerprint:
            continue
        value = record.get("value")
        if value is None:
            continue
        stored.setdefault((record["metric"], record["id"]), []).append(float(value))
    return stored


def _clean(value: Any) -> Any:
    """JSON-safe value: NaN/inf become null instead of invalid JSON."""
    if isinstance(value, float) and (value != value or value in (float("inf"), float("-inf"))):
        return None
    return value


def score(
    rows: list[dict[str, Any]],
    judge_factory: Callable[[], tuple[Any, Any]],
    which: list[str],
    max_workers: int = 1,
    *,
    repeats: int = 1,
    chunk_size: int = 4,
    checkpoint: Path | None = None,
    fingerprint: str = "",
) -> dict[str, Any]:
    """Score every row with every requested metric, resumably.

    Each metric is evaluated on its own so a run can stop after any metric
    (the free judge quota is small) and resume later: the per-metric
    checkpoint keeps question/metric pairs that already have a value.
    """
    import ragas
    from ragas import EvaluationDataset, evaluate
    from ragas.metrics import (
        Faithfulness,
        LLMContextPrecisionWithReference,
        LLMContextRecall,
        ResponseRelevancy,
    )
    from ragas.run_config import RunConfig

    available = {
        "faithfulness": Faithfulness(),
        "answer_relevancy": ResponseRelevancy(),
        "context_precision": LLMContextPrecisionWithReference(),
        "context_recall": LLMContextRecall(),
    }
    unknown = [name for name in which if name not in available]
    if unknown:
        print(f"Ignoring unknown metric(s): {', '.join(unknown)}", file=sys.stderr)
    metrics = [available[name] for name in which if name in available]
    scored_rows = [row for row in rows if row["contexts"]]
    stored = load_scores(checkpoint, fingerprint) if checkpoint else {}
    repeats = max(1, repeats)

    for metric in metrics:
        name = metric.name
        pending = [row for row in scored_rows if len(stored.get((name, row["id"]), [])) < repeats]
        if not pending:
            print(f"{name}: already complete ({len(scored_rows)} questions).", flush=True)
            continue
        for repeat in range(repeats):
            batch = [row for row in pending if len(stored.get((name, row["id"]), [])) <= repeat]
            if not batch:
                continue
            print(
                f"{name}: repeat {repeat + 1}/{repeats} on {len(batch)} question(s)",
                flush=True,
            )
            for start in range(0, len(batch), max(1, chunk_size)):
                chunk = batch[start : start + max(1, chunk_size)]
                # A fresh client per chunk: ragas opens and closes its own event
                # loop for each evaluate() call, and a ChatOpenAI client bound to
                # a closed loop fails every later request.
                chunk_judge, chunk_embeddings = judge_factory()
                dataset = EvaluationDataset.from_list(
                    [
                        {
                            "user_input": row["question"],
                            "response": row["answer"],
                            "retrieved_contexts": row["contexts"],
                            "reference": row["reference"],
                        }
                        for row in chunk
                    ]
                )
                result = evaluate(
                    dataset=dataset,
                    metrics=[metric],
                    llm=chunk_judge,
                    embeddings=chunk_embeddings,
                    raise_exceptions=False,
                    show_progress=True,
                    run_config=RunConfig(
                        max_workers=max(1, max_workers),
                        max_retries=6,
                        max_wait=60,
                        timeout=900,
                    ),
                )
                frame = result.to_pandas()
                values = (
                    frame[name].tolist() if name in frame.columns else [None] * len(chunk)
                )
                for row, value in zip(chunk, values):
                    if _clean(value) is None:
                        continue
                    stored.setdefault((name, row["id"]), []).append(round(float(value), 4))
                    if checkpoint:
                        checkpoint.parent.mkdir(parents=True, exist_ok=True)
                        with checkpoint.open("a", encoding="utf-8") as handle:
                            handle.write(
                                json.dumps(
                                    {
                                        "id": row["id"],
                                        "metric": name,
                                        "repeat": repeat,
                                        "value": round(float(value), 4),
                                        "fingerprint": fingerprint,
                                    },
                                    ensure_ascii=False,
                                )
                                + "\n"
                            )

    names = sorted({metric.name for metric in metrics})
    per_question: list[dict[str, Any]] = []
    for row in scored_rows:
        record: dict[str, Any] = {
            "id": row["id"],
            "category": row.get("category"),
            "question": row["question"],
            "n_contexts": len(row["contexts"]),
            "n_citations": row.get("n_citations"),
            "query_type": row.get("query_type"),
        }
        for name in names:
            values = stored.get((name, row["id"]), [])
            if values:
                record[name] = _mean(values)
                if repeats > 1:
                    record[f"{name}_std"] = _std(values)
        per_question.append(record)

    aggregate: dict[str, float] = {}
    spread: dict[str, float] = {}
    coverage: dict[str, int] = {}
    for name in names:
        per_repeat: list[float] = []
        for repeat in range(repeats):
            values = [
                stored[(name, row["id"])][repeat]
                for row in scored_rows
                if len(stored.get((name, row["id"]), [])) > repeat
            ]
            if values:
                per_repeat.append(sum(values) / len(values))
        coverage[name] = sum(
            1 for row in scored_rows if stored.get((name, row["id"]))
        )
        if per_repeat:
            aggregate[name] = _mean(per_repeat)
            spread[name] = _std(per_repeat)

    return {
        "ragas_version": getattr(ragas, "__version__", "unknown"),
        "scored_questions": len(scored_rows),
        "repeats": repeats,
        "aggregate": aggregate,
        "aggregate_std": spread,
        "coverage": coverage,
        "per_question": per_question,
    }

# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------
def git_commit() -> str:
    """Current commit, so a score can be tied to the code that produced it."""
    try:
        import subprocess

        result = subprocess.run(
            ["git", "rev-parse", "HEAD"],
            cwd=PROJECT_DIR,
            capture_output=True,
            text=True,
            timeout=10,
        )
        return (result.stdout or "").strip() if result.returncode == 0 else "unknown"
    except Exception:
        return "unknown"


def file_sha256(path: Path) -> str:
    import hashlib

    if not path.exists():
        return "missing"
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_fingerprint(**parts: Any) -> str:
    import hashlib

    payload = json.dumps(parts, sort_keys=True, default=str)
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]

def by_category(per_question: list[dict[str, Any]], names: list[str]) -> dict[str, Any]:
    """Mean of each metric inside each benchmark category (readability aid)."""
    buckets: dict[str, dict[str, list[float]]] = {}
    for record in per_question:
        category = str(record.get("category") or "uncategorised")
        for name in names:
            value = record.get(name)
            if isinstance(value, (int, float)):
                buckets.setdefault(category, {}).setdefault(name, []).append(float(value))
    return {
        category: {name: _mean(values) for name, values in metrics.items()}
        for category, metrics in sorted(buckets.items())
    }

def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="RAGAS evaluation for CyberGraph AI")
    parser.add_argument("--benchmark", default=str(EVAL_DIR / "benchmark.yaml"))
    parser.add_argument("--output", default=str(PROJECT_DIR / "reports" / "ragas"))
    parser.add_argument("--ids", nargs="*", help="only these question ids")
    parser.add_argument("--limit", type=int, default=0, help="first N questions")
    parser.add_argument("--max-depth", type=int, default=4)
    parser.add_argument("--include-derived", action="store_true")
    parser.add_argument("--include-guards", action="store_true")
    parser.add_argument(
        "--judge-model",
        default=None,
        help="judge model; must differ from the generator for an independent read",
    )
    parser.add_argument("--temperature", type=float, default=0.0)
    parser.add_argument(
        "--max-workers",
        type=int,
        default=1,
        help="concurrent judge requests; keep at 1 for the free tier",
    )
    parser.add_argument(
        "--metrics",
        nargs="*",
        default=["faithfulness", "answer_relevancy", "context_precision", "context_recall"],
    )
    parser.add_argument(
        "--checkpoint",
        default=None,
        help="JSONL file; finished rows are reused on a rerun (protects free-tier quota)",
    )
    parser.add_argument(
        "--repeats",
        type=int,
        default=1,
        help="score each question N times and report the mean and spread (costs N times the quota)",
    )
    parser.add_argument(
        "--score-checkpoint",
        default=None,
        help="JSONL of per-question, per-metric scores; lets a run stop after any metric and resume",
    )
    parser.add_argument(
        "--chunk-size",
        type=int,
        default=4,
        help="questions per evaluate() call; each finished chunk is checkpointed immediately",
    )
    parser.add_argument(
        "--generate-only",
        action="store_true",
        help="build the answers/contexts dataset without judging",
    )
    args = parser.parse_args(argv)

    questions = load_benchmark(Path(args.benchmark))
    if args.ids:
        wanted = {value.lower() for value in args.ids}
        questions = [q for q in questions if str(q["id"]).lower() in wanted]
    if not args.include_guards:
        questions = [q for q in questions if q.get("category") not in GUARD_CATEGORIES]
    if args.limit:
        questions = questions[: args.limit]
    if not questions:
        print("No questions selected.", file=sys.stderr)
        return 2

    settings = get_settings()
    print(
        f"provider={settings.llm_provider} "
        f"generator={settings.gemini_model if settings.llm_provider == 'gemini' else settings.ollama_model} "
        f"judge={args.judge_model or settings.gemini_model} "
        f"questions={len(questions)}",
        flush=True,
    )
    if settings.llm_provider == "gemini" and not (settings.gemini_api_key or "").strip():
        print("GEMINI_API_KEY is required for the judge.", file=sys.stderr)
        return 2

    # Fail fast: a stopped Neo4j otherwise costs ~35s of driver retries per question.
    try:
        from app.db.neo4j_client import get_driver, init_driver

        init_driver()
        with get_driver().session(database=settings.neo4j_database) as session:
            total = session.run("MATCH (n) RETURN count(n) AS n").single()["n"]
    except Exception as exc:
        print(
            f"Cannot reach Neo4j at {settings.neo4j_uri}: {exc}\n"
            "Start it with `docker compose up -d neo4j` and wait for the healthy state.",
            file=sys.stderr,
        )
        return 2
    if not total:
        print(
            "The Neo4j graph is empty; run the ingestion pipeline before evaluating.",
            file=sys.stderr,
        )
        return 2
    print(f"Neo4j ok ({total} nodes).", flush=True)

    checkpoint = Path(args.checkpoint) if args.checkpoint else None
    done: dict[str, dict[str, Any]] = {}
    if checkpoint and checkpoint.exists():
        for line in checkpoint.read_text(encoding="utf-8").splitlines():
            if line.strip():
                row = json.loads(line)
                done[row["id"]] = row
        print(f"Resuming: {len(done)} question(s) already answered.", flush=True)

    runner = RagasRunner(max_depth=args.max_depth, include_derived=args.include_derived)
    rows: list[dict[str, Any]] = []
    for question in questions:
        qid = question["id"]
        if qid in done:
            rows.append(done[qid])
            continue
        print(f"[{qid}] {question['question'][:70]}", flush=True)
        try:
            row = asyncio.run(runner.run_one(question))
        except Exception as exc:  # keep the run alive; one failure is not fatal
            print(f"  failed: {type(exc).__name__}: {exc}", file=sys.stderr, flush=True)
            continue
        print(
            f"  ok ({row['latency_ms']} ms, {len(row['contexts'])} contexts)",
            flush=True,
        )
        rows.append(row)
        if checkpoint:
            checkpoint.parent.mkdir(parents=True, exist_ok=True)
            with checkpoint.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps(row, ensure_ascii=False) + "\n")

    output_dir = Path(args.output)
    output_dir.mkdir(parents=True, exist_ok=True)
    dataset_path = output_dir / "ragas_dataset.json"
    dataset_path.write_text(
        json.dumps(rows, indent=2, ensure_ascii=False), encoding="utf-8"
    )
    print(f"Dataset written to {dataset_path}", flush=True)

    if args.generate_only:
        return 0

    generator_model = (
        settings.gemini_model if settings.llm_provider == "gemini" else settings.ollama_model
    )
    judge_model = args.judge_model or settings.gemini_model
    fingerprint = run_fingerprint(
        generator=generator_model,
        judge=judge_model,
        benchmark=file_sha256(Path(args.benchmark)),
        dataset=file_sha256(dataset_path),
        commit=git_commit(),
        # The metric list is deliberately excluded: adding or removing a metric
        # does not change the answers or the contexts, so the scores already
        # checkpointed for other metrics stay valid and the run stays resumable.
        fingerprint_version=2,
    )
    score_checkpoint = (
        Path(args.score_checkpoint) if args.score_checkpoint else output_dir / "scores.jsonl"
    )
    if judge_model == generator_model:
        print(
            "warning: generator and judge are the same model; scores are "
            "self-consistent rather than independent.",
            file=sys.stderr,
        )
    print(f"run fingerprint: {fingerprint}", flush=True)
    scored = score(
        rows,
        lambda: build_ragas_pieces(judge_model, args.temperature),
        args.metrics,
        max_workers=args.max_workers,
        repeats=args.repeats,
        chunk_size=args.chunk_size,
        checkpoint=score_checkpoint,
        fingerprint=fingerprint,
    )
    payload = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "status": "executed",
        "provider": settings.llm_provider,
        "generator_model": generator_model,
        "judge_model": judge_model,
        "embedding_model": settings.embedding_model,
        "questions": len(rows),
        "run": {
            "fingerprint": fingerprint,
            "git_commit": git_commit(),
            "benchmark": str(args.benchmark),
            "benchmark_sha256": file_sha256(Path(args.benchmark)),
            "dataset": str(dataset_path),
            "dataset_sha256": file_sha256(dataset_path),
            "judge_temperature": args.temperature,
            "max_workers": args.max_workers,
            "max_depth": args.max_depth,
            "include_derived": args.include_derived,
            "metrics": sorted(args.metrics),
            "score_checkpoint": str(score_checkpoint),
        },
        "by_category": by_category(scored["per_question"], sorted(scored["aggregate"])),
        **scored,
    }
    report_path = output_dir / "ragas_report.json"
    report_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")

    print("\nRAGAS aggregate scores")
    for key, value in scored["aggregate"].items():
        print(f"  {key:<22} {value}")
    print(f"\nReport written to {report_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
