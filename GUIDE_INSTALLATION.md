# GUIDE D'INSTALLATION — CyberGraph AI

Procédure complète, dans l'ordre, pour installer le projet sur une machine
Windows, Linux ou macOS. Les commandes ont été exécutées sur Windows 11 avec
Python 3.12, Neo4j 5.26 Community (Docker) et Flutter 3.50.1.

Temps indicatif : 20 min hors téléchargement des données, 45 min avec
l'ingestion et les embeddings.

## 1. Prérequis

| Outil | Version | Vérification |
| --- | --- | --- |
| Python | 3.11 ou 3.12 | `python --version` |
| Docker Desktop (ou Neo4j natif 5.26) | 5.26 Community | `docker --version` |
| Flutter (client uniquement) | 3.50+ | `flutter --version` |
| Ollama (optionnel, sans Gemini) | récent | `ollama --version` |
| RAM | 8 Go minimum | Neo4j 1 Go heap + embeddings |

Le backend fonctionne sans Ollama si `LLM_PROVIDER=gemini` ; il fonctionne
sans Gemini si Ollama sert un modèle local.

## 2. Récupérer le projet

```bash
git clone <url-du-depot> p03
cd p03
```

## 3. Créer le fichier de configuration

```bash
cp .env.example .env
```

Renseignez au minimum, dans `.env` à la racine :

| Variable | Rôle | Exemple |
| --- | --- | --- |
| `NEO4J_URI` | URI Bolt | `bolt://localhost:7687` |
| `NEO4J_USER` / `NEO4J_PASSWORD` | Identifiants Neo4j | `neo4j` / mot de passe fort |
| `APP_API_KEY` | Clé des endpoints utilisateur | chaîne aléatoire ≥ 24 car. |
| `ADMIN_API_KEY` | Clé de l'ingestion | autre chaîne aléatoire |
| `LLM_PROVIDER` | `gemini` ou `ollama` | `gemini` |
| `GEMINI_MODEL` | Modèle Gemini | `gemini-3.1-flash-lite` |
| `GEMINI_API_KEY` | Clé Google AI Studio | secrète |
| `OLLAMA_URL` / `OLLAMA_MODEL` | Modèle local | `http://localhost:11434` / `qwen3.5:0.8b` |
| `MAX_CONTEXT_CHARS` | Budget de preuves | `9000` |

Génération de clés (PowerShell) :

```powershell
[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
```

Le backend refuse de démarrer si `NEO4J_PASSWORD`, `APP_API_KEY` ou
`ADMIN_API_KEY` est vide. `.env` est ignoré par Git : ne le committez jamais.

## 4. Démarrer Neo4j

### Docker (recommandé)

```bash
docker compose up -d neo4j
docker compose ps          # attendre "healthy"
```

Neo4j écoute sur `127.0.0.1:7474` (navigateur) et `127.0.0.1:7687` (Bolt).
Les volumes `p03_neo4j_data` et `p03_neo4j_logs` conservent les données entre
les redémarrages ; `docker compose down` les garde, `down -v` les détruit.

### Neo4j natif

Démarrez votre instance 5.26 avec `bolt://localhost:7687`, puis créez le
schéma :

```bash
cd backend
python -m app.db.init_schema
```

## 5. Installer le backend

```bash
cd backend
python -m venv .venv
# Windows
.\.venv\Scripts\activate
# Linux/macOS
source .venv/bin/activate

pip install --extra-index-url https://download.pytorch.org/whl/cpu -r requirements.txt
python -m app.db.init_schema
```

Vérification rapide :

```bash
python -c "from app.config import get_settings; print(get_settings().neo4j_uri)"
```

## 6. Charger les données

### Snapshot réduit (reproductible, sans clé NVD)

```bash
python -m app.ingestion.cli \
  --sources cwe capec attack kev nvd-keyword:log4j epss osv --limit 30 --embed
```

### Couverture NVD complète

Ajoutez `NVD_API_KEY` puis :

```bash
python -m app.ingestion.cli \
  --sources cwe capec attack kev nvd-kev nvd-keyword:log4j epss osv --embed
```

L'ingestion est idempotente (`MERGE`) : la relancer ne crée pas de doublons et
met à jour les propriétés. Chaque exécution écrit un nœud `IngestionRun`.

Contrôle du résultat :

```bash
python -c "from app.db.neo4j_client import get_driver, init_driver; init_driver(); d=get_driver(); print([r.data() for r in d.session().run('MATCH (n) RETURN labels(n)[0] AS l, count(*) AS c ORDER BY c DESC')])"
```

Attendu sur le snapshot de référence : `CVE 1843, CWE 984, Technique 706,
CAPEC 615, Group 178, Mitigation 44, Package 13` (4 384 nœuds).

## 7. Lancer l'API

```bash
cd backend
uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Ou avec Docker (reconstruit l'image) :

```bash
docker compose up -d --build backend
```

Contrôle :

```bash
curl http://localhost:8000/api/health
curl -H "X-API-Key: $APP_API_KEY" http://localhost:8000/api/statistics
```

`/api/health` doit renvoyer `"status":"ok"`, `"neo4j":true` et la liste des
six index vectoriels. Documentation interactive : <http://localhost:8000/docs>.

## 8. Installer le client Flutter

```bash
cd mobile
flutter pub get
flutter analyze        # attendu : "No issues found!"
flutter test           # attendu : 26 tests passés, 1 ignoré
flutter run
```

Renseignez dans **Réglages** l'URL du backend et la clé `APP_API_KEY` :

* émulateur Android : `http://10.0.2.2:8000`
* web/desktop : `http://localhost:8000`
* appareil physique : `http://<IP-LAN>:8000` et lancez l'API avec
  `--host 0.0.0.0`.

## 9. Vérifier l'installation

```bash
# Backend
cd backend && .\.venv\Scripts\python.exe -m pytest tests/ -q

# Graphe et fidélité aux sources
python scripts/validate_graph.py --json reports/graph-validation.json
python scripts/verify_samples.py  --json reports/sample-verification.json

# Benchmark de récupération
python backend/tests/eval/run_benchmark.py --strict --output reports/benchmark
```

Valeurs attendues : validation sans échec critique, 55/55 contrôles de
fidélité, benchmark `Recall@10 = 1.000`, `MRR = 1.000`.

## 10. Dépannage

| Symptôme | Cause probable | Solution |
| --- | --- | --- |
| `docker compose` : pipe introuvable | Docker Desktop arrêté | démarrer Docker Desktop, attendre l'icône verte |
| `/api/health` : `neo4j:false` | Neo4j arrêté ou mot de passe différent | `docker compose ps`, vérifier `NEO4J_PASSWORD` |
| `401 Unauthorized` | `X-API-Key` absent ou faux | fournir `APP_API_KEY` |
| `429 Too Many Requests` | limitation de débit | patienter ou ajuster `CHAT_RATE_LIMIT` |
| `503 LLM indisponible` | Gemini sans clé ou Ollama non lancé | `ollama serve`, ou renseigner `GEMINI_API_KEY` |
| Génération très lente | modèle local sur CPU | utiliser un modèle flash Gemini |
| `ModuleNotFoundError: rapidfuzz` | métrique RAGAS non-LLM | optionnelle ; l'évaluation principale n'en dépend pas |
| `flutter` : `lockfile` inaccessible | droits sur le SDK | lancer Flutter avec un utilisateur propriétaire du SDK |

## 11. Désinstallation

```bash
docker compose down            # conserve les volumes
docker compose down -v         # SUPPRIME les données du graphe (irréversible)
```

Supprimer `backend/.venv` et `mobile/.dart_tool` suffit à repartir de zéro côté
code ; les données brutes téléchargées vivent dans `backend/data/raw/`.
