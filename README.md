# CyberGraph AI

CyberGraph AI is a grounded cybersecurity knowledge-graph assistant. It combines a real-data Neo4j graph (CVE, CWE, CAPEC, MITRE ATT&CK, KEV, EPSS and OSV), a FastAPI Graph RAG backend with a local Ollama model, and a Flutter client with chat, entity details, graph exploration and settings screens.

Every answer must be built from retrieved graph evidence. The backend validates sentence-level `[E1]` citation markers, refuses exploit-code requests, isolates prompt-injection attempts, and reports missing schema links as explicit **GAP** lines instead of inventing them.

![Graph shape](https://img.shields.io/badge/graph-CVE%20%E2%86%92%20CWE%20%E2%86%92%20CAPEC%20%E2%86%92%20ATT%26CK-blue)
![Neo4j](https://img.shields.io/badge/Neo4j-5.26.9%20Community-008CC1)
![Backend](https://img.shields.io/badge/backend-FastAPI-009688)
![Mobile](https://img.shields.io/badge/client-Flutter%203.50-02569B)

---

## 1. What is implemented

- **Real-data ingestion** from seven official sources, with a SHA-256 download manifest and `source` + `confidence` on every relationship.
- **Graph RAG**: entity-ID extraction, fulltext + 384-dimensional vector retrieval, seed-type-aware graph expansion, evidence packing, local generation, citation validation and GAP reporting.
- **FastAPI endpoints**: chat, health, search, entity, path, statistics and admin ingestion.
- **Flutter app**: Riverpod state, go_router navigation, Dio API client, Markdown chat, tappable citations, entity relationship list, graph path view, search explorer, statistics and settings.
- **Deterministic safety**: exploit requests, out-of-scope questions, prompt injection, unknown evidence markers and Group-to-CVE attribution traps.
- **Verification**: backend pytest suite, Flutter unit/widget tests, live API contract tests, graph validation, sample source-fidelity checks and a 24-question benchmark frozen from Cypher.

---

## 2. Architecture

```text
Official sources                 Neo4j 5.26.9 Community
NVD · CWE · CAPEC · ATT&CK  ──▶  nodes + evidence-backed relationships
KEV · EPSS · OSV                 fulltext + six native 384-d vector indexes
                                             │
                                             ▼
                                  FastAPI Graph RAG backend
                                  retrieval → expansion → evidence
                                  → Ollama → citation validation
                                             │
                                             ▼
                                  Flutter client (Android/web/desktop)
                                  chat · entity · explorer · settings
```

The backend uses the synchronous Neo4j driver behind async FastAPI endpoints and runs graph/embedding work in worker threads. Redis is not required.

---

## 3. Verified graph snapshot

Snapshot ingested **2026-12-08 20:13→20:36 UTC**; Neo4j **5.26.9 Community**; embedding model **BAAI/bge-small-en-v1.5** (384 dimensions); generation through **Gemini `gemini-3.1-flash-lite`** (OpenAI-compatible endpoint) with **`qwen3.5:0.8b`** through Ollama as the local fallback.

| Node | Count | Relationships | Count |
|---|---:|---|---:|
| CVE | 1,843 | `HAS_WEAKNESS` | 44 |
| CWE | 984 | `EXPLOITED_BY` | 1,212 |
| CAPEC | 615 | `MAPS_TO` | 256 |
| Technique | 706 | `MITIGATED_BY` | 1,477 |
| Mitigation | 44 | `USED_BY` | 4,815 |
| Group | 178 | `AFFECTS` | 35 |
| Package | 13 | | |

4,383 data nodes plus 1 `IngestionRun` node, and 7,839 relationships. All relationships carry non-empty `source` and `confidence`; this snapshot uses the confidence value `official` only. The full machine-readable validation is in [`reports/graph-validation.json`](reports/graph-validation.json).

### Graph shape

```text
(CVE)-[:HAS_WEAKNESS]->(CWE)
(CWE)-[:EXPLOITED_BY]->(CAPEC)
(CAPEC)-[:MAPS_TO]->(Technique)
(Technique)-[:MITIGATED_BY]->(Mitigation)
(Technique)-[:USED_BY]->(Group)
(CVE)-[:AFFECTS]->(Package)
```

There is intentionally **no Group-to-CVE relationship** in this schema. A shared technique is a derived hypothesis, not attribution; the chat service says this explicitly for association traps.

---

## 4. Data sources, versions and ingestion date

All data was downloaded from the official project URLs on **2026-12-03** and stored under `backend/data/raw/` (git-ignored). The manifest records the exact URL, byte size, download time and SHA-256 hash in `backend/data/raw/manifest.json`.

| Source | Official URL | Version / date | Loaded in snapshot |
|---|---|---|---|
| NVD CVE API 2.0 | <https://nvd.nist.gov/developers/vulnerabilities> | last sync `2026-12-08T20:14:12Z` | 35 full CVE records; 44 CWE mappings |
| MITRE CWE | <https://cwe.mitre.org/data/downloads.html> | CWE 5.0, 2026-10-28 | 984 weaknesses |
| MITRE CAPEC | <https://capec.mitre.org/data/downloads.html> | CAPEC 3.9, 2023-01-24 | 615 attack patterns |
| MITRE ATT&CK Enterprise | <https://github.com/mitre-attack/attack-stix-data> | Enterprise 20.1, modified 2026-11-05 | 706 techniques, 44 mitigations, 178 groups |
| CISA KEV | <https://www.cisa.gov/known-exploited-vulnerabilities-catalog> | catalog 2026.11.30, released 2026-11-30 | 1,810 KEV entries |
| FIRST EPSS | <https://www.first.org/epss/> | model `v2026.06.15`, scores 2026-12-02 | 1,843 CVEs enriched |
| OSV | <https://osv.dev/> | live API | 13 Maven packages; 35 `AFFECTS` edges |

**NVD coverage is the main data limitation.** No NVD API key was available, so the snapshot fetched 35 full records with the `log4j` keyword and created 1,808 KEV-only placeholder CVE nodes. The 44 `HAS_WEAKNESS` edges only cover the CVEs with full NVD data. The UI and benchmark treat missing mappings as GAPs; they do not infer them.

The OSV run deliberately used `--limit 30` selected CVEs, yielding 13 unique packages and 35 edges. It is not full-ecosystem coverage.

The local hashes for the five downloaded files are recorded in [`reports/graph-validation.json`](reports/graph-validation.json) indirectly through the manifest; the sample verifier reads the same raw files. Example source hashes:

```text
CWE     bcda44c9abf61ff977f50c3c6649eea5a97a7b0626b0396c2c3ec4bfb973a3dc
CAPEC   70279a2dff0cb0ad79e546adb07828335a704ad5210e047e09e986172fc9e34d
ATT&CK  539a843a7b53ed9749740b2123dddae3726b1a4831841c32aca740b011b910b5
KEV     c376a07bbfb5b1b9e59210b4836b47fa7bd3008671f74b925a62e5821538f69f
EPSS    97ed7c54b16e8d6b5315f19eba1dc59ca1cccd2c1ddd581032f61dcaa8dbb2d6
```

---

## 5. Prerequisites

- Python **3.11 or 3.12**
- Neo4j **5.26 Community** (Docker Compose is provided; a local install also works)
- [Ollama](https://ollama.com/) with one chat model pulled, e.g. `qwen3.5:0.8b` (only needed when `LLM_PROVIDER=ollama`)
- Flutter **3.50+** for the client (optional for backend-only work)
- Java 17/21 only if running Neo4j natively

With `LLM_PROVIDER=gemini` a grounded answer takes **5.0 s** end to end (retrieval 0.2-0.4 s, expansion 0.4-0.6 s, generation 1.4-1.8 s). CPU-only generation with the local model is slower. The backend pre-warms the embedding model in a background thread at startup (ready in 11.3 s inside the container), so the first request is no longer penalised.

---

## 6. Quick start

### 6.1 Configure

```bash
cp .env.example .env
# Edit .env: set NEO4J_PASSWORD, APP_API_KEY and ADMIN_API_KEY.
```

The backend refuses to start if a required secret is empty. Never commit `.env`.

### 6.2 Start Neo4j and Ollama

Docker Compose path:

```bash
docker compose up -d neo4j
docker compose ps                 # neo4j should become healthy
```

Native Neo4j fallback (used for the verification run in this repository):

```bash
# Start your local Neo4j 5.26 instance with bolt://localhost:7687,
# then run the backend schema initializer below.
```

Pull and smoke-test the model:

```bash
ollama pull qwen3.5:0.8b
ollama run qwen3.5:0.8b "Say OK"
```

To use Gemini instead, set `LLM_PROVIDER=gemini`, `GEMINI_API_KEY` and `GEMINI_MODEL=gemini-3.1-flash-lite` in `.env`; Ollama is then only used for the health check.

### 6.3 Install the backend

```bash
cd backend
python -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install --extra-index-url https://download.pytorch.org/whl/cpu -r requirements.txt
python -m app.db.init_schema
```

### 6.4 Ingest data

Fast snapshot matching this repository (no NVD API key; 35 full NVD records + KEV stubs):

```bash
python -m app.ingestion.cli \
  --sources cwe capec attack kev nvd-keyword:log4j epss osv \
  --limit 30 --embed
```

Full tutorial ingestion, including NVD enrichment for every KEV CVE:

```bash
# Add NVD_API_KEY to .env first. Without a key this is rate-limited and slow.
python -m app.ingestion.cli \
  --sources cwe capec attack kev nvd-kev nvd-keyword:log4j epss osv --embed
```

The pipeline always orders reference vocabularies correctly (CWE → ATT&CK → CAPEC), merges idempotently, and writes an `IngestionRun` node with per-source stats.

### 6.5 Validate and test

```bash
cd ..
python scripts/validate_graph.py --json reports/graph-validation.json
python scripts/verify_samples.py --json reports/sample-verification.json
cd backend && python -m pytest -q
```

Expected: graph validation passes with zero failed hard checks; sample verification reports `55/55 checks passed`; pytest reports **77 passed**. The same commands were re-run for this revision and are recorded in [`RAPPORT_TESTS.md`](RAPPORT_TESTS.md).

### 6.6 Run the API

```bash
cd backend
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

Or with Docker: `docker compose up -d --build backend` (bound to `127.0.0.1:8000` on the host).

Health is public; all other endpoints require `X-API-Key` (admin endpoints require `X-Admin-Key`):

```bash
set -a; . ../.env; set +a
curl http://localhost:8000/api/health
curl -H "X-API-Key: $APP_API_KEY" http://localhost:8000/api/statistics
```

Swagger UI: <http://localhost:8000/docs>

`docker compose up -d --build` runs Neo4j and the backend together; this repository's live verification used a native Neo4j process because the Docker daemon was unavailable.

---

## 7. Configuration

| Variable | Purpose | Verified value |
|---|---|---|
| `NEO4J_URI` | Bolt URI | `bolt://localhost:7687` |
| `NEO4J_USER` / `NEO4J_PASSWORD` | Neo4j credentials | required |
| `NEO4J_DATABASE` | Database name | `neo4j` |
| `OLLAMA_URL` | Ollama base URL | `http://localhost:11434` |
| `OLLAMA_MODEL` | Local chat model | `qwen3.5:0.8b` |
| `GEMINI_MODEL` | Gemini chat model (`LLM_PROVIDER=gemini`) | `gemini-2.0-flash` (the snapshot here used `gemini-3.1-flash-lite`) |
| `LLM_TIMEOUT_SECONDS` | Generation timeout | `600` for CPU |
| `EMBEDDING_MODEL` | Sentence-transformers model | `BAAI/bge-small-en-v1.5` |
| `EMBEDDING_DIMENSIONS` | Must match indexes | `384` |
| `APP_API_KEY` | User API key | required, secret |
| `ADMIN_API_KEY` | Ingestion API key | required, secret |
| `NVD_API_KEY` | Optional NVD rate-limit key | empty in this snapshot |
| `CHAT_RATE_LIMIT` | Chat limit | `10/minute` |
| `DEFAULT_RATE_LIMIT` | Other API limit | `60/minute` |
| `MAX_SEEDS` / `MAX_DEPTH` | Retrieval breadth | `12` / `4` |
| `MAX_NODES` | Graph expansion cap | `200` |
| `MAX_CONTEXT_CHARS` | Evidence budget | `9000` |
| `VECTOR_THRESHOLD` | Vector similarity cutoff | `0.55` |
| `CORS_ORIGINS` | Browser origins; empty disables CORS | empty |

`MAX_NODES=200` and `MAX_CONTEXT_CHARS=9000` are deliberate: smaller values truncated multi-hop evidence in the benchmark and caused avoidable GAPs.

---

## 8. API

| Method | Path | Auth | Purpose |
|---|---|---|---|
| `GET` | `/api/health` | none | Neo4j, Ollama and vector-index status |
| `POST` | `/api/chat` | `X-API-Key` | Grounded answer with citations, paths and GAPs |
| `GET` | `/api/graph/search?q=...` | `X-API-Key` | Exact-ID/fulltext/vector search |
| `GET` | `/api/graph/entity/{id}` | `X-API-Key` | Entity properties, 100 relationships, sources |
| `GET` | `/api/graph/path?from=...&to=...` | `X-API-Key` | Verified shortest paths |
| `GET` | `/api/statistics` | `X-API-Key` | Node/relationship counts, sources, models |
| `POST` | `/api/admin/ingestion` | `X-Admin-Key` | Start a background ingestion run |
| `GET` | `/api/admin/ingestion/{run_id}` | `X-Admin-Key` | Poll ingestion status |

Example chat request:

```bash
curl -s -X POST http://localhost:8000/api/chat \
  -H "X-API-Key: $APP_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"message":"What is CVE-2021-44228 and why is it critical?","options":{"max_depth":4}}'
```

The response contains `answer_markdown`, `citations`, `graph_paths`, `gaps`, `warnings`, `timings_ms` and `query_type`. Evidence markers such as `[E3]` are validated against the retrieved bundle; unknown markers produce warnings and are not exposed as citations.

---

## 9. Flutter app

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

Client defaults:

- Android emulator: `http://10.0.2.2:8000`
- Web/desktop: `http://localhost:8000`
- Physical device: set the PC LAN URL in **Settings → Backend URL** and start the API with `--host 0.0.0.0`
- API key: enter it in **Settings**. The app never bundles a production secret; development builds may pass `--dart-define=APP_API_KEY=...`.

Screens: **Home** (health, statistics, suggested questions), **Chat** (Markdown, citations, graph paths, GAP cards, conversation history), **Explorer** (search and entity details), **Settings** (URL, key, connection test, data sources, model info, theme).

Live backend contract test (skipped automatically when no key is supplied):

```bash
flutter test test/live_api_test.dart \
  --dart-define=LIVE_API_KEY="$APP_API_KEY" \
  --dart-define=LIVE_BASE_URL=http://127.0.0.1:8000
```

Release web build (add the serving origin to `CORS_ORIGINS` before using it in a browser):

```bash
flutter build web --release
```

The Android manifest includes `INTERNET` and development cleartext HTTP (`usesCleartextTraffic="true"`). Use HTTPS for a production deployment.

---

## 10. Evaluation and verification

### Graph and source fidelity

```text
python scripts/validate_graph.py --json reports/graph-validation.json  → PASS, 0 failed hard checks
python scripts/verify_samples.py --json reports/sample-verification.json → 55/55 checks passed
```

The sample verifier compares graph values to bundled official raw files: NVD descriptions/KEV/EPSS, CWE names, CAPEC names, ATT&CK technique names and five sampled relationships for each of the six relationship types (OSV edges are checked against the live OSV API).

### Benchmark

```bash
python backend/tests/eval/run_benchmark.py --strict --output reports/benchmark
```

Results for the frozen 24-question benchmark ([`reports/benchmark.json`](reports/benchmark.json)):

| Metric | Result |
|---|---:|
| Entity Recall@10 | **1.000** |
| MRR | **1.000** |
| Traversal coverage | **0.923** |
| Edge verification pass rate | **1.000** |
| Path verification pass rate | **1.000** |
| Property / count verification | **1.000** |
| No-path and no-direct-edge traps | **1.000** |
| Unverified returned path edges | **0** |
| Latency p50 / p95 | **1,396 ms / 2,419 ms** |

Benchmark questions and expected values are frozen from Cypher in [`backend/tests/eval/benchmark.yaml`](backend/tests/eval/benchmark.yaml). Live chat spot checks for Q21-Q24 can be run with:

```bash
python backend/tests/eval/run_benchmark.py --chat-ids q21 q22 q23 q24
```

### Test status

- Backend: **77 passed**, 0 failed, 0 errors (fake Neo4j/Ollama, 3.3 s, `pytest_junit.xml`).
- Flutter: **26 passed, 1 skipped**; `flutter analyze` reports `No issues found!`
- End-to-end integration: **10/10 scenarios** against the running API and the real graph ([`reports/integration-scenarios.json`](reports/integration-scenarios.json)).
- Flutter release web build: successful.
- Android emulator/physical-device UI flow: **not executed in this environment** (no Android SDK/AVD and no attached phone). This remains an acceptance GAP rather than a claimed pass.

Every count above was re-measured for this revision; details, including the anomalies found, are in [`RAPPORT_TESTS.md`](RAPPORT_TESTS.md).

---

## 11. Security

- API keys are required and validated with constant-time comparison; admin ingestion is separated from chat access.
- Rate limits are enabled by default (`10/minute` chat, `60/minute` default).
- Request bodies are capped; empty or oversized messages are rejected.
- All Cypher uses parameters. Dynamic labels/relationship types come only from allowlists; path depth is validated as an integer.
- Graph endpoints are read-only. Ingestion only runs through the admin API or CLI.
- Chat refuses exploit/payload/attack-instruction requests and prompt-injection attempts before calling the LLM.
- Retrieved evidence is delimited as data, and GAP lines are **not** citable evidence markers.
- CORS is disabled unless explicit browser origins are configured.
- No synthetic CVEs, IDs or URLs are generated. Missing links are reported as GAPs.

---

## 12. Limitations and known GAPs

1. **NVD coverage is partial.** 1,808 of 1,843 CVE nodes are KEV stubs without descriptions or weaknesses. Only 44 `HAS_WEAKNESS` edges exist. This is the largest limitation of the snapshot.
2. **CAPEC mapping gaps are real.** For example, CWE-502 maps to CAPEC-586, but CAPEC-586 has no `MAPS_TO` edge in CAPEC 3.9; therefore no CWE-502 → Technique path exists. The API returns no path plus a GAP.
3. **No Group-to-CVE attribution.** The schema has no such edge. Shared techniques/CAPECs are inferences, not proof; Q21 is handled deterministically.
4. **Orphan nodes remain.** 1,810 CVE, 645 CWE, 132 CAPEC, 26 Technique and 4 Group nodes have no relationship in this snapshot. The graph is intentionally not padded with invented edges.
5. **ATT&CK scope is Enterprise only.** ICS and Mobile matrices are not ingested.
6. **OSV scope is small.** 30 CVEs were queried, producing 13 packages and 35 `AFFECTS` edges; this is not a complete dependency inventory.
7. **NVD keyword `log4j` biases the full-record sample.** It is useful for the Log4Shell demonstration, not a representative vulnerability sample.
8. **LLM quality varies.** Generated prose may name an identifier that the evidence does not contain (observed with CWE-78); the validator flags it in `warnings` and no false citation is produced. Retrieval, citations and deterministic guards are tested; generated prose is not a substitute for the cited sources.
9. **Docker is verified, with reservations.** `docker compose up -d` was run for this revision: both containers came up, Neo4j reported healthy and the API served the same 4,384-node graph. The backend image was started from its existing build (`./backend/app` is bind-mounted read-only, so it runs the current code); a full `--build` was not exercised here.
10. **Mobile device acceptance is unverified.** Flutter analyze/tests, live API contract tests and a release web build passed, but no Android emulator or physical-device UI run was possible.
11. **Freshness.** KEV/EPSS/NVD should be refreshed regularly (`kev epss nvd-incremental`); MITRE vocabularies should be refreshed when upstream releases new versions.
12. **Dataset licensing.** NVD and KEV are public US-government data; EPSS requires attribution; MITRE data is subject to MITRE terms; OSV entries retain per-source licences. Verify before redistribution.

---

## 13. Repository layout

```text
backend/
  app/
    api/            FastAPI routers and auth dependencies
    db/             Neo4j driver, schema and index definitions
    ingestion/      downloader, seven source parsers, loaders, pipeline CLI
    models/         domain, API and evidence models
    services/       embedding, retrieval, traversal, citations, LLM, RAG
  data/raw/         downloaded official sources + manifest (git-ignored)
  tests/            pytest suite
  tests/eval/       24-question frozen benchmark and runner
mobile/
  lib/              Flutter app (Riverpod, go_router, Dio)
  test/             unit, widget and live API contract tests
scripts/
  validate_graph.py Graph integrity/provenance/index validation
  verify_samples.py Source-fidelity sample verification
  integration_scenarios.py 10 end-to-end scenarios against the running API
  context_precision.py Deterministic context-utilisation diagnostic
docs/               design and validation notes
reports/            validation, benchmark, integration and RAGAS reports
docker-compose.yml  Neo4j + backend
.env.example        configuration template
```

---

## 14. Useful commands

```bash
# Refresh exploitation scores and recent NVD data
python -m app.ingestion.cli --sources kev epss nvd-incremental --embed

# Refresh MITRE vocabularies
python -m app.ingestion.cli --sources cwe capec attack --embed

# Rebuild graph schema/indexes
python -m app.db.init_schema

# Backend tests
cd backend && python -m pytest -q

# Full benchmark
cd .. && python backend/tests/eval/run_benchmark.py --strict --output reports/benchmark

# End-to-end scenarios (needs the API running)
python scripts/integration_scenarios.py

# RAGAS evaluation (resumable)
cd backend && .venv\Scripts\python.exe tests/eval/run_ragas.py --metrics faithfulness answer_relevancy context_recall --repeats 2 --checkpoint ..\reports\ragas\v2\generation.jsonl --score-checkpoint ..\reports\ragas\v2\scores.jsonl --output ..\reports\ragas\v2
```

### Documentation

| Document | Content |
| --- | --- |
| [`README.md`](README.md) | This file: overview, setup, API, evaluation (English). |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | Components, request lifecycle, graph model, design decisions (fr). |
| [`GUIDE_INSTALLATION.md`](GUIDE_INSTALLATION.md) | Step-by-step installation from a clean machine (fr). |
| [`GUIDE_UTILISATION.md`](GUIDE_UTILISATION.md) | Using the client, reading a cited answer, calling the API (fr). |
| [`RAPPORT_TESTS.md`](RAPPORT_TESTS.md) | Test campaign: unit, integration, benchmark, Flutter, anomalies (fr). |
| [`reports/ragas/RAPPORT_RAGAS_V2.md`](reports/ragas/RAPPORT_RAGAS_V2.md) | RAGAS V2 results and V1/V2 comparison (fr). |
| [`LIMITATIONS.md`](LIMITATIONS.md) | Verified limitations, gaps and what is not claimed (fr). |
| [`docs/CHAPTER16_VALIDATION.md`](docs/CHAPTER16_VALIDATION.md) | Chapter 16 acceptance checklist. |

For a defensive-education deployment, keep the API and Neo4j bound to localhost or a trusted network and place HTTPS and authentication at the edge.
