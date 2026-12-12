# GUIDE D'UTILISATION — CyberGraph AI

Ce guide décrit l'usage courant : démarrer le service, poser des questions,
lire correctement une réponse sourcée, explorer le graphe et interroger l'API
directement. Les exemples ont été exécutés sur le snapshot du 2026-12-08
(4 384 nœuds, 7 839 relations).

## 1. Démarrer le service

```bash
docker compose up -d
docker compose ps          # neo4j healthy, backend Up
```

Sans Docker :

```bash
cd backend
uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Contrôle :

```bash
curl http://localhost:8000/api/health
```

`"status":"ok"`, `"neo4j":true` et six index vectoriels = le service est prêt.

## 2. Ouvrir le client Flutter

```bash
cd mobile
flutter run
```

Dans **Réglages**, renseignez :

* **URL du backend** : `http://10.0.2.2:8000` (émulateur Android),
  `http://localhost:8000` (web/desktop), `http://<IP-LAN>:8000` (téléphone) ;
* **Clé API** : la valeur de `APP_API_KEY` de votre `.env` ;
* **Tester la connexion** pour valider.

## 3. Les écrans

| Écran | Usage |
| --- | --- |
| **Accueil** | état du service, statistiques du graphe, questions suggérées. |
| **Chat** | question/réponse, citations cliquables, chemins de graphe, cartes GAP, historique. |
| **Explorateur** | recherche par identifiant ou texte, puis voisinage d'une entité. |
| **Entité** | propriétés, relations typées, sources, horodatages. |
| **Réglages** | URL, clé, test de connexion, sources chargées, modèle, thème. |

## 4. Poser de bonnes questions

Le système répond à partir du graphe chargé ; la formulation change la
qualité de la récupération.

**Questions efficaces**

* Identification : « What is CVE-2021-44228 and why is it critical? »
* Chaîne : « Which CAPEC patterns relate to CWE-502? »
* Groupe : « What techniques does group G0016 use? »
* Analyse : « Which techniques have the most mitigations? »
* Filtre inverse : « Which KEV CVEs with CWE-79 exist? »

**Questions problématiques par construction**

* Une CVE hors échantillon NVD : le graphe ne connaît que l'identifiant, KEV et
  EPSS. La réponse le dit et renvoie des GAP.
* Une attribution groupe → CVE : aucune arête de ce type n'existe. La réponse
  refuse de conclure.
* Une demande d'exploitation (payload, contournement) : refus déterministe,
  sans appel au modèle.

## 5. Lire une réponse

```markdown
## Answer
CVE-2021-44228 is a vulnerability in Apache Log4j2 ... [E1]. The NVD record
assigns this vulnerability a CVSS score of 10.0, classifying it as CRITICAL [E1].

## Limits
> This answer contains 1 sentence(s) that no evidence item could justify.
```

* **`[E1]` … `[En]`** : chaque marqueur renvoie à une preuve du bundle.
  Un appui ouvre la fiche de l'entité citée. Un marqueur inconnu est signalé
  dans `warnings` et n'est jamais présenté comme une citation.
* **`## Limits`** : le validateur indique combien de phrases ne sont pas
  étayées. Ce n'est pas un échec : c'est un aveu explicite à vérifier.
* **GAP** : relation absente du graphe (par exemple CAPEC-586 sans `MAPS_TO`).
  Un GAP n'est jamais une preuve citable.
* **`warnings`** : identifiants cités mais absents des preuves, budget de
  contexte tronqué, sources multiples, etc.
* **`graph_paths`** : chemins vérifiés arête par arête, avec leur provenance.

Règle de lecture : une phrase avec `[E#]` est vérifiable en un clic ; une
phrase sans marqueur est une nuance, pas un fait.

## 6. Interroger l'API

Toutes les routes (sauf `/api/health`) exigent `X-API-Key`.

### Chat

```bash
curl -s -X POST http://localhost:8000/api/chat \
  -H "X-API-Key: $APP_API_KEY" -H "Content-Type: application/json" \
  -d '{"message":"Which techniques does group G0016 use?","options":{"max_depth":3}}'
```

Réponse : `answer_markdown`, `citations`, `graph_paths`, `gaps`,
`warnings`, `timings_ms`, `query_type`.

Champs de latence observés (second appel, modèle Gemini, machine de test) :

```json
{"retrieval": 595, "expansion": 665, "generation": 1456}
```

### Recherche

```bash
curl -s -H "X-API-Key: $APP_API_KEY" \
  "http://localhost:8000/api/graph/search?q=CVE-2021-44228&limit=5"
```

### Entité et chemins

```bash
curl -s -H "X-API-Key: $APP_API_KEY" \
  "http://localhost:8000/api/graph/entity/CWE-502"

curl -s -H "X-API-Key: $APP_API_KEY" \
  "http://localhost:8000/api/graph/path?from=CVE-2021-44228&to=T1059"
```

Un chemin vide est une information : il signifie « aucune route vérifiée », et
la réponse l'accompagne d'un GAP plutôt que d'une arête inventée.

### Statistiques

```bash
curl -s -H "X-API-Key: $APP_API_KEY" http://localhost:8000/api/statistics
```

### Ingestion (admin)

```bash
curl -s -X POST http://localhost:8000/api/admin/ingestion \
  -H "X-Admin-Key: $ADMIN_API_KEY" -H "Content-Type: application/json" \
  -d '{"sources":["kev","epss"]}'
```

Suivi : `GET /api/admin/ingestion/{run_id}`.

## 7. Erreurs courantes

| Code | Sens | Action |
| --- | --- | --- |
| `401` | clé absente ou erronée | vérifier `X-API-Key` |
| `422` | corps invalide | message vide ou option inconnue |
| `429` | limitation de débit | attendre (10/min en chat) |
| `503` | LLM ou graphe indisponible | `docker compose ps`, `ollama serve` |
| `504`/lenteur | génération longue | réduire `max_depth`, modèle plus rapide |

Le détail des erreurs est renvoyé en JSON, sans jamais exposer de secret ni de
trace interne.

## 8. Évaluer le système

```bash
# Récupération (24 questions gelées)
python backend/tests/eval/run_benchmark.py --strict --output reports/benchmark

# Réponses (RAGAS, juge distinct du générateur)
cd backend
.\.venv\Scripts\python.exe tests\eval\run_ragas.py \
  --metrics faithfulness answer_relevancy context_recall \
  --judge-model gemini-3.5-flash-lite \
  --checkpoint ..\reports\ragas\v2\generation.jsonl \
  --score-checkpoint ..\reports\ragas\v2\scores.jsonl \
  --output ..\reports\ragas\v2
```

Le scoring est reprenable : chaque lot de questions est enregistré dans
`scores.jsonl`, un arrêt ne fait perdre que le lot en cours.

## 9. Bonnes pratiques

1. **Une question, un identifiant.** « What is CWE-502? » est mieux servi que
   « parle-moi des problèmes de désérialisation ».
2. **Demandez la chaîne, pas la conclusion.** « Quel chemin relie A à B ? »
   produit des chemins vérifiés ; « est-ce que A exploite B ? » produit un
   refus argumenté quand l'arête n'existe pas.
3. **Lisez les GAP.** Ils disent exactement ce que le snapshot ne contient pas ;
   c'est la feuille de route d'une ingestion plus complète.
4. **Rafraîchissez les scores.** KEV et EPSS évoluent :
   `--sources kev epss --embed`.
5. **Ne diffusez pas de clé.** `.env` reste local ; le client ne l'embarque
   jamais en dur.
