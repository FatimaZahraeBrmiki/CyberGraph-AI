# ARCHITECTURE — CyberGraph AI

Document d'architecture du système réellement livré : composants, flux de
données, modèle de graphe, décisions de conception et points d'extension.
Il décrit le code présent dans `backend/`, `mobile/` et `scripts/`.

## 1. Vue d'ensemble

```text
Sources officielles                    Neo4j 5.26 Community
NVD · CWE · CAPEC · ATT&CK   ──▶   nœuds + relations sources
KEV · EPSS · OSV                    index fulltext + 6 index vectoriels
                                              │
                                              ▼
                                   Backend FastAPI (Python 3.12)
        query_processing → retrieval → traversal → citations
                    → génération LLM → validation → réponse
                                              │
                                              ▼
                                   Client Flutter (Riverpod + Dio)
                        chat · entité · explorateur · réglages
```

Trois processus suffisent : Neo4j, l'API FastAPI et, en option, Ollama.
Redis n'est pas utilisé ; le cache est un simple `lru_cache` process.

## 2. Composants backend

| Module | Rôle |
| --- | --- |
| `app/main.py` | Application FastAPI, middlewares (requête, CORS, limitation de débit), gestionnaires d'erreurs, montage des routeurs sous `/api`. |
| `app/config.py` | `Settings` Pydantic (variables d'environnement + `.env`), validation des secrets obligatoires. |
| `app/api/` | Routeurs : `health`, `chat`, `graph`, `admin` ; `deps.py` fournit `require_api_key` / `require_admin_key` (comparaison à temps constant). |
| `app/db/neo4j_client.py` | Driver néo4j synchrone partagé, `init_driver`, `get_driver`, fermeture propre. |
| `app/db/init_schema.py` | Contraintes d'unicité, index fulltext `entity_text`, index vectoriels 384 d. |
| `app/ingestion/` | `download.py` (téléchargement + manifeste SHA-256), `sources/*` (7 parseurs), `loaders.py` (MERGE idempotents), `pipeline.py` (orchestration, `IngestionRun`), `cli.py`. |
| `app/models/` | Modèles Pydantic : domaine (`CVE`, `CWE`, `CAPEC`, …), API (`ChatRequest`, `ChatResponse`), preuves (`Evidence`, `Citation`). |
| `app/services/embedding.py` | `EmbeddingService` : `BAAI/bge-small-en-v1.5` (384 d.), calcul en lot. |
| `app/services/retrieval.py` | `Retriever` : extraction d'identifiants, recherche exacte, fulltext, vectorielle ; `RetrievalResult`. `GraphService` pour les fiches/chemins. |
| `app/services/traversal.py` | `GraphExpander` : expansion par type de graine, plafonds (`max_depth`, `max_nodes`), vérification des arêtes. |
| `app/services/citations.py` | Cœur de la preuve : `EvidenceBuilder` (sélection budgétée), `CitationCheck` (validation phrase/marqueur), provenance, avertissements. |
| `app/services/query_processing.py` | Normalisation de la question, détection de type (identifiant, chemin, comparaison), garde-fous. |
| `app/services/llm.py` | `OllamaClient`, prompt système (18 règles), `build_llm`, `NO_EVIDENCE_ANSWER`, `LLMUnavailable`. |
| `app/services/gemini.py` | `GeminiClient` (endpoint compatible OpenAI), `health()`. |
| `app/services/rag.py` | `RAGService.answer` : orchestration complète, `finalize_answer`, avertissements. |
| `app/services/answer_cleanup.py` | Nettoyage de la prose (Markdown final, sections `## Answer` / `## Limits`). |
| `app/services/ingestion_manager.py` | Exécution d'ingestion en tâche de fond pour l'API admin. |

## 3. Cycle d'une requête `POST /api/chat`

1. **Authentification et garde-fous** — clé `X-API-Key`, limitation de débit,
   refus déterministe des demandes d'exploitation, du hors-périmètre et des
   tentatives d'injection (avant tout appel LLM).
2. **Analyse de la question** — `query_processing` normalise, extrait les
   identifiants explicites (CVE/CWE/CAPEC/T…) et choisit la stratégie.
3. **Récupération** — `Retriever` combine recherche exacte par identifiant,
   fulltext `entity_text` et similarité vectorielle (seuil `0.55`), avec
   plafonds `max_seeds`.
4. **Expansion** — `GraphExpander` parcourt les relations autorisées jusqu'à
   `max_depth` (≤ 4), s'arrête à `max_nodes` (200) et ne conserve que des
   arêtes réellement présentes.
5. **Assemblage des preuves** — `EvidenceBuilder` construit un bundle
   `[E1] … [En]` sous un budget `max_context_chars` (9 000), avec sections
   primaire / secondaire / analytique / GAP, et des libellés de provenance.
6. **Génération** — prompt système (règles ESTABLISHED / NOT ESTABLISHED /
   CONFLICTING / INSUFFICIENT), preuves délimitées comme données, sortie
   Markdown avec `## Answer` et `## Limits`.
7. **Validation** — `CitationCheck` vérifie chaque phrase : marqueur connu,
   phrase étayée, absence de marqueur inventé ; les GAP ne sont pas citables.
8. **Réponse** — `answer_markdown`, `citations`, `graph_paths`, `gaps`,
   `warnings`, `timings_ms`, `query_type`.

Le driver Neo4j est synchrone ; les appels graphe et embeddings sont exécutés
dans des threads (`run_in_threadpool`) pour ne pas bloquer la boucle asyncio.

## 4. Modèle de graphe

```text
(CVE)-[:HAS_WEAKNESS]->(CWE)
(CWE)-[:EXPLOITED_BY]->(CAPEC)
(CAPEC)-[:MAPS_TO]->(Technique)
(Technique)-[:MITIGATED_BY]->(Mitigation)
(Technique)-[:USED_BY]->(Group)
(CVE)-[:AFFECTS]->(Package)
```

Toute relation porte `source` et `confidence`. Il n'existe **aucune** arête
`Group` → `CVE` : l'attribution n'est pas dans le schéma, et une technique
partagée reste une hypothèse dérivée.

### Snapshot vérifié (2026-12-08)

| Nœuds | | Relations | |
| --- | ---: | --- | ---: |
| `CVE` | 1 843 | `USED_BY` | 4 815 |
| `CWE` | 984 | `MITIGATED_BY` | 1 477 |
| `Technique` | 706 | `EXPLOITED_BY` | 1 212 |
| `CAPEC` | 615 | `MAPS_TO` | 256 |
| `Group` | 178 | `HAS_WEAKNESS` | 44 |
| `Mitigation` | 44 | `AFFECTS` | 35 |
| `Package` | 13 | | |
| `IngestionRun` | 1 | | |

### Index

* Contraintes d'unicité sur `id` pour CVE, CWE, CAPEC, Technique, Mitigation,
  Group, Package.
* Index fulltext `entity_text` (recherche libre).
* Index vectoriels natifs (cosine, 384 d.) : `cve_embedding`, `cwe_embedding`,
  `capec_embedding`, `technique_embedding`, `mitigation_embedding`,
  `group_embedding`.

## 5. Ingestion

```text
téléchargement → manifeste (URL, taille, date, SHA-256)
      → parseur par source → MERGE idempotent (nœuds puis relations)
      → embeddings optionnels → IngestionRun (statistiques par source)
```

* Ordre imposé : CWE → ATT&CK → CAPEC, pour que les relations référence
  existent avant les arêtes qui les ciblent.
* Chaque exécution est rejouable : `MERGE` sur `id`, mise à jour des
  propriétés, jamais de doublon.
* `IngestionRun` conserve les compteurs par source, ce qui rend une ingestion
  auditable (`GET /api/statistics`).

## 6. Client Flutter

| Dossier | Contenu |
| --- | --- |
| `lib/core/` | Client Dio, configuration d'environnement, thème, formats. |
| `lib/features/chat/` | Écran de chat, rendu Markdown, liens de citation `cg://cite/E1`, cartes GAP, historique. |
| `lib/features/entities/` | Fiche d'entité et liste des relations. |
| `lib/features/explorer/` | Recherche et exploration de graphe. |
| `lib/features/home/` | Santé, statistiques, questions suggérées. |
| `lib/features/settings/` | URL du backend, clé API, test de connexion, sources, thème. |
| `lib/state/` | Providers Riverpod (client API, état de session). |

Navigation `go_router`, état `flutter_riverpod`, requêtes `dio`, rendu
`flutter_markdown`. La clé API n'est jamais embarquée en dur : elle est saisie
dans **Réglages** ou injectée au build via `--dart-define`.

## 7. Configuration

Toutes les valeurs viennent de l'environnement (`.env` à la racine ou dans
`backend/`). Points structurants :

| Variable | Effet |
| --- | --- |
| `LLM_PROVIDER` | `gemini` ou `ollama`. |
| `GEMINI_MODEL` / `OLLAMA_MODEL` | Modèle de génération. |
| `MAX_CONTEXT_CHARS` | Budget de preuves (9 000 dans ce dépôt). |
| `MAX_SEEDS`, `MAX_DEPTH`, `MAX_NODES` | Amplitude de récupération/expansion. |
| `VECTOR_THRESHOLD` | Seuil de similarité vectorielle. |
| `APP_API_KEY`, `ADMIN_API_KEY`, `NEO4J_PASSWORD` | Secrets obligatoires, refus de démarrage si vides. |
| `CORS_ORIGINS` | Vide = CORS désactivé. |

## 8. Décisions de conception

1. **Preuve avant prose.** Le graphe est la seule source de vérité ; toute
   affirmation non étayée est signalée, et l'absence est rendue par `GAP`.
2. **Budget de contexte explicite.** Un prompt borné (9 000 caractères) évite
   les réponses diluées et garde la latence prévisible.
3. **Refus déterministes.** Sécurité, hors-périmètre, injection et attribution
   sont traités sans LLM, donc reproductibles et testables.
4. **Validation des citations.** Aucun marqueur `[E9]` fantôme n'atteint l'UI.
5. **Driver synchrone.** Le driver Neo4j sync est plus simple à raisonner ;
   l'isolation asyncio se fait au niveau des routes.
6. **Idempotence.** Ingestion rejouable, schéma recréé sans destruction.
7. **Mesure séparée.** Le benchmark mesure le retrieval, RAGAS la réponse :
   deux rapports, deux questions différentes.

## 9. Évaluation

| Outil | Ce qu'il mesure | Sortie |
| --- | --- | --- |
| `backend/tests/` | Contrats unitaires et d'intégration (fake Neo4j/Ollama). | pytest |
| `backend/tests/eval/run_benchmark.py` | Recall@10, MRR, couverture de traversal, vérification des arêtes/chemins. | `reports/benchmark.json` |
| `backend/tests/eval/run_ragas.py` | `faithfulness`, `answer_relevancy`, `context_recall`, précision de contexte. | `reports/ragas/v2/` |
| `scripts/validate_graph.py` | Intégrité, provenance, index. | `reports/graph-validation.json` |
| `scripts/verify_samples.py` | Fidélité aux fichiers officiels. | `reports/sample-verification.json` |
| `mobile/test/` | Unités et widgets Flutter. | `flutter test` |

## 10. Déploiement

```text
docker compose up -d --build
  ├─ neo4j   (image 5.26-community, 127.0.0.1:7474 / 127.0.0.1:7687)
  └─ backend (build backend/Dockerfile, 127.0.0.1:8000, env_file: .env)
```

Volumes nommés `neo4j_data` et `neo4j_logs` : un `docker compose down` sans
`-v` conserve les données. En production, terminez TLS et l'authentification
en amont, et n'exposez pas Bolt publiquement.
