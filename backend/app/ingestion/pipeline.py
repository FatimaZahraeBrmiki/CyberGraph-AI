"""End-to-end ingestion pipeline: download -> parse -> validate -> load -> embed."""
from __future__ import annotations

import json
import logging
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

from neo4j import Driver

from app.config import get_settings
from app.db.init_schema import init_schema
from app.db.neo4j_client import get_driver
from app.ingestion import loaders
from app.ingestion.download import download, now_stamp, record_download, sha256_file, utcnow_iso
from app.ingestion.sources import attack, capec, cwe, epss, kev, nvd, osv
from app.ingestion.sources.attack import AttackBundle, load_attack
from app.models.domain import CAPECModel, CWEModel, CVEModel, KEVRecord
from app.services.embedding import get_embedding_service
from app.services.retrieval import GraphService

logger = logging.getLogger(__name__)

INITIAL_SOURCES = ["cwe", "capec", "attack", "kev", "nvd-kev", "nvd-keyword:log4j", "epss", "osv"]
VALID_SOURCES = ("cwe", "capec", "attack", "kev", "nvd-kev", "nvd-incremental", "epss", "osv", "all", "initial")
NVD_PREFIXES = ("nvd-keyword:", "nvd-ids:")


def _utc_start() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


class Pipeline:
    def __init__(self, driver: Driver | None = None) -> None:
        self.settings = get_settings()
        self.driver = driver or get_driver()
        self.stats: dict[str, Any] = {}
        self.last_nvd_sync: str | None = None
        self._kev_path: Path | None = None
        self._kev_records: list[KEVRecord] | None = None
        self._kev_meta: dict[str, str] = {}

    # --- public ---------------------------------------------------------
    def run(
        self,
        sources: list[str],
        *,
        embed: bool = False,
        limit: int | None = None,
        force_download: bool = False,
        run_id: str | None = None,
    ) -> dict[str, Any]:
        run_id = run_id or str(uuid.uuid4())
        expanded = self._expand_sources(sources)
        started_at = _utc_start()
        started = time.perf_counter()
        logger.info("Ingestion %s starting: %s", run_id, expanded)
        init_schema()
        try:
            self._run_sources(expanded, embed=embed, limit=limit, force_download=force_download)
            duration = time.perf_counter() - started
            self.stats["duration_seconds"] = round(duration, 1)
            self.stats["sources"] = expanded
            self.stats["completed_at"] = utcnow_iso()
            self._save_run(run_id, "success", expanded, started_at, None)
            logger.info("Run complete in %.1fs", duration)
            return {"run_id": run_id, "status": "success", "stats": self.stats}
        except Exception as exc:
            logger.exception("Ingestion run failed")
            self.stats["error"] = str(exc)
            self.stats["sources"] = expanded
            self._save_run(run_id, "failed", expanded, started_at, str(exc))
            raise

    # --- source expansion ----------------------------------------------
    def _expand_sources(self, sources: list[str]) -> list[str]:
        expanded: list[str] = []
        for source in sources:
            source = source.strip().lower()
            if source == "all":
                expanded.extend(INITIAL_SOURCES + ["nvd-incremental"])
            elif source == "initial":
                expanded.extend(INITIAL_SOURCES)
            elif source in VALID_SOURCES or source.startswith(NVD_PREFIXES):
                expanded.append(source)
            else:
                raise ValueError(f"unknown ingestion source: {source}")
        # Preserve order, de-duplicate.
        return list(dict.fromkeys(expanded))

    def _run_sources(self, sources: list[str], *, embed: bool, limit: int | None, force_download: bool) -> None:
        self.stats = {}
        # 1. Reference vocabularies first. ATT&CK must precede CAPEC so the
        # CAPEC -> Technique mappings can resolve against real Technique nodes.
        if "cwe" in sources:
            self._ingest_cwe(force_download)
        if "attack" in sources:
            self._ingest_attack(force_download)
        if "capec" in sources:
            self._ingest_capec(force_download)

        # 2. CVEs from NVD (all requested queries merged by ID).
        nvd_sources = [source for source in sources if source == "nvd-kev" or source == "nvd-incremental" or source.startswith(NVD_PREFIXES)]
        if nvd_sources:
            self._ingest_nvd(nvd_sources, limit=limit, force_download=force_download)

        # 3. KEV (creates stubs for CVEs not covered by NVD).
        if "kev" in sources:
            self._ingest_kev(force_download)
        elif any(source == "nvd-kev" for source in sources):
            # Needed to know which CVEs to fetch; do not load stubs if not requested.
            self._load_kev_file(force_download)

        # 4. Enrichment + ecosystem data.
        if "epss" in sources:
            self._ingest_epss(force_download)
        if "osv" in sources:
            self._ingest_osv(limit=limit)

        # 5. Embeddings last.
        if embed:
            self._embed()

    # --- source stages -------------------------------------------------
    def _ingest_cwe(self, force: bool) -> None:
        path = download(
            cwe.DOWNLOAD_URL,
            "cwec_latest.xml.zip",
            "cwe",
            force=force,
            max_age_hours=24,
        )
        parsed: list[CWEModel] = []
        rejected = 0
        for model in cwe.parse_cwe_zip(path):
            parsed.append(model)
        with self.driver.session() as session:
            loaded = loaders.load_cwe(session, parsed)
        self.stats["cwe"] = {"parsed": len(parsed), "loaded": loaded, "rejected": rejected}
        self._print("cwe", self.stats["cwe"])

    def _ingest_capec(self, force: bool) -> None:
        path = download(capec.DOWNLOAD_URL, "capec_latest.xml", "capec", force=force, max_age_hours=24)
        parsed: list[CAPECModel] = list(capec.parse_capec(path))
        capec_rows = [
            {"capec": model.id, "technique": technique_id}
            for model in parsed
            for technique_id in model.technique_ids
        ]
        with self.driver.session() as session:
            loaded = loaders.load_capec(session, parsed)
            cwe_to_capec = self._load_cwe_capec_edges(session, parsed)
            capec_to_technique = self._load_capec_technique_edges(
                session, capec_rows=capec_rows, attack_rows=[]
            )
        self.stats["capec"] = {
            "parsed": len(parsed),
            "loaded": loaded,
            "cwe_capec_edges": cwe_to_capec,
            "capec_technique_edges": capec_to_technique,
        }
        self._print("capec", self.stats["capec"])

    def _ingest_attack(self, force: bool) -> None:
        path = download(
            attack.DOWNLOAD_URL,
            "enterprise-attack.json",
            "attack",
            force=force,
            max_age_hours=24,
        )
        bundle: AttackBundle = load_attack(path)
        with self.driver.session() as session:
            techniques = loaders.load_techniques(session, bundle.techniques)
            mitigations = loaders.load_mitigations(session, bundle.mitigations)
            groups = loaders.load_groups(session, bundle.groups)
            capec_edges = self._load_capec_technique_edges(
                session,
                capec_rows=[],
                attack_rows=bundle.capec_techniques,
            )
            mitigates = loaders.load_mitigates(session, bundle.mitigates)
            uses = loaders.load_uses(session, bundle.uses)
        self.stats["attack"] = {
            "techniques": techniques,
            "mitigations": mitigations,
            "groups": groups,
            "capec_technique_edges": capec_edges,
            "mitigated_by": mitigates,
            "used_by": uses,
            "unresolved_mitigated_by": len(bundle.mitigates) - mitigates,
            "unresolved_used_by": len(bundle.uses) - uses,
        }
        self._print("attack", self.stats["attack"])

    def _ingest_nvd(self, sources: list[str], *, limit: int | None, force_download: bool) -> None:
        api_key = self.settings.nvd_api_key
        records: dict[str, dict[str, Any]] = {}
        queries: list[str] = []
        if "nvd-kev" in sources:
            kev_path = self._load_kev_file(force_download)
            kev_records = self._kev_records or []
            ids = [record.cve_id for record in kev_records]
            cap = limit or (self.settings.nvd_kev_limit or None)
            logger.info("Fetching NVD records for %d KEV CVEs (cap=%s)", len(ids), cap or "all")
            for cve in nvd.fetch_by_ids(ids, api_key=api_key, limit=cap):
                records[cve["id"].upper()] = cve
            queries.append("nvd-kev")
        for source in sources:
            if source.startswith("nvd-keyword:"):
                keyword = source.split(":", 1)[1]
                cap = limit or 100
                for cve in nvd.fetch_keyword(keyword, api_key=api_key, max_results=cap):
                    records[cve["id"].upper()] = cve
                queries.append(source)
            elif source.startswith("nvd-ids:"):
                ids = [value.strip() for value in source.split(":", 1)[1].split(",") if value.strip()]
                for cve in nvd.fetch_by_ids(ids, api_key=api_key, limit=limit):
                    records[cve["id"].upper()] = cve
                queries.append(source)
            elif source == "nvd-incremental":
                with self.driver.session() as session:
                    last_sync = loaders.get_last_nvd_sync(session)
                params = nvd.incremental_window(last_sync)
                for cve in nvd.fetch_cves(params, api_key=api_key, max_results=limit):
                    records[cve["id"].upper()] = cve
                queries.append(source)

        self.last_nvd_sync = _utc_start()
        parsed: list[CVEModel] = []
        rejected: list[dict[str, Any]] = []
        for cve in records.values():
            try:
                parsed.append(nvd.parse_cve(cve))
            except Exception as exc:  # noqa: BLE001
                rejected.append({"id": cve.get("id"), "reason": str(exc)})
        if parsed:
            self._cache_nvd(records, queries)
        with self.driver.session() as session:
            loaded = loaders.load_cves(session, parsed) if parsed else 0
            pairs = [
                {
                    "cve": model.id,
                    "cwe": cwe_id,
                    "source_url": model.source_url,
                }
                for model in parsed
                for cwe_id in model.cwes
            ]
            matched = loaders.load_has_weakness(session, pairs) if pairs else 0
        self._write_rejected("nvd", rejected)
        self.stats["nvd"] = {
            "queries": queries,
            "fetched": len(records),
            "cves": loaded,
            "rejected": len(rejected),
            "has_weakness": matched,
            "unresolved_cwe": len(pairs) - matched,
            "cache": "data/raw/nvd/",
        }
        self._print("nvd", self.stats["nvd"])

    def _ingest_kev(self, force: bool) -> None:
        path = self._load_kev_file(force)
        records = self._kev_records or []
        with self.driver.session() as session:
            loaded = loaders.load_kev(session, records)
        self.stats["kev"] = {
            "parsed": len(records),
            "loaded": loaded,
            "catalog": self._kev_meta,
        }
        self._print("kev", self.stats["kev"])

    def _ingest_epss(self, force: bool) -> None:
        path = download(
            epss.DOWNLOAD_URL,
            "epss_scores-current.csv.gz",
            "epss",
            force=force,
            max_age_hours=12,
        )
        with self.driver.session() as session:
            loaded_ids = set(loaders.fetch_loaded_cve_ids(session))
        records, score_date = epss.parse_epss(path, wanted=loaded_ids)
        with self.driver.session() as session:
            matched = loaders.load_epss(session, records)
        self.stats["epss"] = {
            "loaded_cves": len(loaded_ids),
            "parsed": len(records),
            "matched": matched,
            "unmatched": len(records) - matched,
            "score_date": score_date,
        }
        self._print("epss", self.stats["epss"])

    def _ingest_osv(self, *, limit: int | None) -> None:
        with self.driver.session() as session:
            cve_ids = loaders.fetch_loaded_cve_ids(session)
        cap = limit or self.settings.osv_limit
        fetched, missing = osv.fetch_for_cves(cve_ids, limit=cap)
        packages = {}
        edges_by_key: dict[tuple[str, str], dict[str, Any]] = {}
        rejected = 0
        for cve_id, data in fetched:
            try:
                parsed_packages, parsed_edges = osv.parse_osv(data, cve_id)
                for package in parsed_packages:
                    packages[package.id] = package
                for edge in parsed_edges:
                    edges_by_key[(edge["cve"], edge["package_id"])] = edge
            except Exception as exc:  # noqa: BLE001
                logger.warning("OSV parse failed for %s: %s", cve_id, exc)
                rejected += 1
        edges = list(edges_by_key.values())
        with self.driver.session() as session:
            package_count = loaders.load_packages(session, list(packages.values())) if packages else 0
            affects = loaders.load_affects(session, edges) if edges else 0
        self.stats["osv"] = {
            "requested": min(len(cve_ids), cap),
            "fetched": len(fetched),
            "missing": len(missing),
            "packages": package_count,
            "affects": affects,
            "rejected": rejected,
            "unresolved_affects": len(edges) - affects,
        }
        self._print("osv", self.stats["osv"])

    def _embed(self) -> None:
        started = time.perf_counter()
        service = get_embedding_service()
        counts = service.embed_nodes(self.driver)
        self.stats["embed"] = {
            "nodes": sum(counts.values()),
            "by_label": counts,
            "dimensions": self.settings.embedding_dimensions,
            "seconds": round(time.perf_counter() - started, 1),
        }
        self._print("embed", self.stats["embed"])

    # --- shared helpers -------------------------------------------------
    def _load_kev_file(self, force: bool) -> Path:
        if self._kev_path and self._kev_path.exists():
            return self._kev_path
        path = download(
            kev.DOWNLOAD_URL,
            "known_exploited_vulnerabilities.json",
            "kev",
            force=force,
            max_age_hours=12,
        )
        records, meta = kev.parse_kev(path)
        self._kev_path = path
        self._kev_records = records
        self._kev_meta = meta
        return path

    def _load_cwe_capec_edges(self, session, capec_models: list[CAPECModel]) -> int:
        edges: dict[tuple[str, str], dict[str, Any]] = {}
        # CWE declarations (already parsed from the CWE XML by load_cwe? we reload models quickly).
        cwe_path = self.settings.raw_dir / "cwe" / "cwec_latest.xml.zip"
        if cwe_path.exists():
            for model in cwe.parse_cwe_zip(cwe_path):
                for capec_id in model.capec_ids:
                    key = (model.id, capec_id)
                    edges.setdefault(
                        key,
                        {
                            "cwe": model.id,
                            "capec": capec_id,
                            "declared_in": [],
                            "source": "MITRE CWE",
                            "source_url": model.source_url,
                        },
                    )["declared_in"].append("CWE")
        for model in capec_models:
            for cwe_id in model.cwe_ids:
                key = (cwe_id, model.id)
                row = edges.setdefault(
                    key,
                    {
                        "cwe": cwe_id,
                        "capec": model.id,
                        "declared_in": [],
                        "source": "MITRE CAPEC",
                        "source_url": model.source_url,
                    },
                )
                row["declared_in"].append("CAPEC")
        rows = []
        for row in edges.values():
            row["declared_in"] = sorted(set(row["declared_in"]))
            row["source"] = "MITRE CWE+CAPEC" if len(row["declared_in"]) > 1 else row["source"]
            rows.append(row)
        if not rows:
            return 0
        matched = loaders.load_exploited_by(session, rows)
        self.stats.setdefault("edges", {})["exploited_by"] = {
            "declared": len(rows),
            "loaded": matched,
            "unresolved": len(rows) - matched,
        }
        return matched

    def _load_capec_technique_edges(
        self,
        session,
        *,
        capec_rows: list[dict[str, Any]],
        attack_rows: list[dict[str, Any]],
    ) -> int:
        edges: dict[tuple[str, str], dict[str, Any]] = {}
        for row in capec_rows:
            key = (row["capec"], row["technique"])
            edges.setdefault(
                key,
                {
                    "capec": row["capec"],
                    "technique": row["technique"],
                    "declared_in": [],
                    "source": "MITRE CAPEC",
                    "source_url": None,
                },
            )["declared_in"].append("CAPEC")
        for row in attack_rows:
            key = (row["capec"], row["technique"])
            edges.setdefault(
                key,
                {
                    "capec": row["capec"],
                    "technique": row["technique"],
                    "declared_in": [],
                    "source": "MITRE ATT&CK",
                    "source_url": f"https://attack.mitre.org/techniques/{row['technique']}/",
                },
            )["declared_in"].append("ATT&CK")
        rows = []
        for row in edges.values():
            row["declared_in"] = sorted(set(row["declared_in"]))
            row["source"] = "MITRE CAPEC+ATT&CK" if len(row["declared_in"]) > 1 else row["source"]
            rows.append(row)
        if not rows:
            return 0
        return loaders.load_maps_to(session, rows)

    def _cache_nvd(self, records: dict[str, dict[str, Any]], queries: list[str]) -> None:
        directory = self.settings.raw_dir / "nvd"
        directory.mkdir(parents=True, exist_ok=True)
        name = f"nvd_{now_stamp()}.json"
        path = directory / name
        payload = {
            "queries": queries,
            "downloaded_at": utcnow_iso(),
            "count": len(records),
            "records": list(records.values()),
        }
        path.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        record_download(
            f"api://nvd/{name}",
            path,
            "nvd",
            sha256_file(path),
            path.stat().st_size,
            "application/json",
        )

    def _write_rejected(self, source: str, rows: list[dict[str, Any]]) -> None:
        if not rows:
            return
        self.settings.processed_dir.mkdir(parents=True, exist_ok=True)
        path = self.settings.processed_dir / f"rejected_{source}_{now_stamp()}.jsonl"
        with path.open("w", encoding="utf-8") as handle:
            for row in rows:
                handle.write(json.dumps(row, default=str) + "\n")

    def _save_run(
        self,
        run_id: str,
        status: str,
        sources: list[str],
        started_at: str,
        error: str | None,
    ) -> None:
        run = {
            "run_id": run_id,
            "status": status,
            "sources": sources,
            "stats": self.stats,
            "error": error,
            "started_at": started_at,
            "finished_at": _utc_start(),
            "last_nvd_sync": self.last_nvd_sync,
        }
        try:
            with self.driver.session() as session:
                loaders.load_ingestion_run(session, run)
        except Exception:  # noqa: BLE001
            logger.exception("Could not persist ingestion run")

    @staticmethod
    def _print(name: str, stats: dict[str, Any]) -> None:
        pairs = " ".join(f"{key}={value}" for key, value in stats.items() if not isinstance(value, (dict, list)))
        print(f"[{name}] {pairs}", flush=True)


def run_cli(
    sources: list[str],
    *,
    embed: bool = False,
    limit: int | None = None,
    force_download: bool = False,
) -> dict[str, Any]:
    pipeline = Pipeline()
    result = pipeline.run(sources, embed=embed, limit=limit, force_download=force_download)
    # Invalidate the API statistics cache in the same process (CLI is separate, harmless).
    try:
        GraphService(pipeline.driver).invalidate_statistics()
    except Exception:  # noqa: BLE001
        pass
    return result
