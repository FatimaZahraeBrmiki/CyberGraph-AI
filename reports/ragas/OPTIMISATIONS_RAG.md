# Optimisations du pipeline RAG

Ce document décrit les correctifs effectivement appliqués au code (pas des
propositions), le défaut qu'ils corrigent et l'effet attendu. Aucun score
RAGAS n'est revendiqué ici : la campagne V2 n'a pas pu être exécutée (voir
`RAPPORT_RAGAS_V2.md`).

## 1. Vue d'ensemble

| Défaut (audit) | Fichier | Correctif |
| --- | --- | --- |
| D1 sélection aveugle à la question | `app/services/citations.py` | profil de question + priorité par paliers |
| D2 budget non appliqué | `app/services/citations.py` | `GAP`/`NOTE` comptés **dans** le budget |
| D3 analytique après les voisins | `app/services/citations.py` | réserve de budget dédiée à l'analytique |
| D4 abandons silencieux | `app/services/citations.py`, `app/services/rag.py` | `omitted`, `NOTE`, avertissement API |
| D5 provenance d'arête empruntée | `app/services/citations.py` | `edge_citation()` |
| D6 identifiants d'arête non connus | `app/services/citations.py` | extrémités ajoutées à `entity_ids` |
| D7 prompt sans contrat épistémique | `app/services/llm.py` | prompt système réécrit (18 règles) |
| D8 mesure non reproductible | `tests/eval/run_ragas.py` | checkpoint par métrique, répétitions, empreinte |
| S1–S5 défauts secondaires | `citations.py`, `llm.py`, `rag.py` | voir sections 4–6 |

L'architecture est inchangée : Neo4j, `GraphExpander`, le client de génération
et les garde-fous déterministes sont ceux d'avant.

---

## 2. `EvidenceBuilder` : sélection par priorité

L'ancien `build()` triait les arêtes par un score global puis les ajoutait
dans cet ordre. Le nouveau `assemble_evidence(result, question, processed=None,
max_chars=None)` construit d'abord un **profil de la question**
(`question_profile`) : identifiants cités, types de relation demandés
(`HAS_WEAKNESS`, `EXPLOITED_BY`, `MITIGATED_BY`, `USED_BY`, `MAPS_TO`,
`AFFECTS`), intention analytique (« le plus », « combien », « top »).

Puis chaque preuve reçoit un palier :

| Palier | Contenu |
| --- | --- |
| 0 | entités nommées dans la question, chemins explicites, relations demandées dont les deux extrémités sont nommées |
| 1 | relations demandées par la question |
| 2 | relations attachées à l'entité nommée (distance BFS ≤ 1) |
| 3 | voisinage à 2–3 sauts |
| 4 | reste du traversal |

La distance est calculée par `_edge_distances()` (BFS borné à 4 sauts depuis
les ancres). Les ancres (`_anchors`) sont les entités que la question nomme ;
à défaut, les germes du retrieval, plafonnées à 4.

**Ordre de remplissage** (chaque groupe a son quota, le surplus est reporté et
peut être repris en fin de parcours) :

1. entités nommées (`MAX_ANCHOR_SEEDS = 4`, toujours financées en premier) ;
2. chemins explicites (`MAX_PATHS = 10`) ;
3. relations primaires, paliers 0–2 (`EDGE_CAP_BY_TIER` = 24/16/12/10/6),
   avec 62 % du budget primaire ;
4. analytique (`MAX_ANALYTICS = 4`, 12 lignes max par fait) : **budget
   réservé avant les éléments secondaires** ;
5. autres germes du retrieval (20 % du budget, 4 max) ;
6. relations secondaires (palier ≥ 3, 22 % du budget) ;
7. nœuds voisins (10 max) ;
8. remplissage final avec ce qui reste, sans jamais dépasser le budget.

Budget pour `max_context_chars = 9000` : 1 080 caractères pour les `GAP`,
300 réservés à la `NOTE` de troncature, 7 620 pour les preuves, dont 1 600
réservés à l'analytique quand la question en demande.

### Garanties

* l'entité nommée dans la question n'est **jamais** évincée : elle est
  financée avant tout le reste, et sa ligne est compactée si le budget est
  très serré (test `test_named_entity_survives_a_tiny_budget`, budget 1 200) ;
* une relation demandée n'est plus noyée par le voisinage
  (`test_asked_relation_is_not_displaced_by_neighbours` : 8/8
  `MITIGATED_BY` conservées avec 40 arêtes de bruit et 60 nœuds) ;
* l'analytique survit à un graphe bruité
  (`test_analytics_survive_a_noisy_graph`) ;
* le contexte ne dépasse jamais le budget, `GAP` et `NOTE` inclus
  (`test_gap_lines_are_inside_the_budget_and_never_citable`) ;
* les `GAP` restent du contexte, jamais des preuves citables : aucun marqueur
  `[E]` ne leur est attribué.

### Contrats préservés

* `EvidenceBuilder.build(result, question, processed=None)` reste l'entrée
  publique (délégation d'une ligne vers `assemble_evidence`) ;
* la première preuve est toujours `[E1] NODE <id> …` et le marqueur `E1`
  désigne le germe ;
* `EvidenceItem(marker, text, citation)` reste constructible à 3 arguments ;
* le format `GAP <texte>` est inchangé ;
* le validateur continue de produire exactement les mêmes `warnings` pour
  les cas couverts par les tests existants.
---

## 3. Provenance et vérifiabilité des citations

**Arêtes.** `edge_citation()` prend `source` et `source_url` sur l'arête
elle-même, et non sur le nœud cible. Une arête `EXPLOITED_BY` déclarée par
`MITRE CWE+CAPEC` est désormais citée comme telle, avec
`relationship = "CWE-79 -EXPLOITED_BY-> CAPEC-63"`. Test :
`test_edge_citation_uses_the_dataset_that_asserted_it`.

**Champs CVE.** `_node_line` étiquette la provenance de chaque champ :
`CVSS (NVD record)`, `KEV (CISA KEV catalog): not listed in the loaded
catalog`, `EPSS (FIRST EPSS)`. La formule « not listed in the loaded
catalog » remplace « false », qui laissait croire à une absence certaine.

**Identifiants.** `bundle.entity_ids` inclut désormais les deux extrémités de
chaque arête placée. Un identifiant cité uniquement dans une arête
(`CAPEC-63` par exemple) n'est plus signalé à tort comme « Identifiers not
present in the evidence » (test `test_edge_endpoints_count_as_known_identifiers`).

**Noms d'affichage.** `_display_name(node)` sert de repli quand `name` manque,
pour qu'aucune ligne de preuve ne soit anonyme.

---

## 4. Abandons visibles

`EvidenceBundle` porte `omitted: dict[str, int]` (par type d'item),
`budget` et `used_chars`, plus la propriété `omitted_total`. Quand des
éléments sont écartés :

1. une ligne **non citable** `NOTE n lower-priority evidence item(s) did not
   fit the N-character context budget. Their absence describes this context
   only; it is not a fact about the graph.` est ajoutée au contexte ;
2. `RAGService._answer_warnings()` ajoute un avertissement explicite à la
   réponse HTTP (`Context budget 7620/9000 characters: 12 lower-priority
   evidence item(s) omitted (node=12)`), en plus des avertissements du
   validateur.

Une troncature ne peut donc plus être confondue avec une absence dans le
graphe.

---

## 5. Validation des affirmations (consultative)

`validate_citations` produit en plus `CitationCheck.claim_warnings`, tenu
**hors** de `warnings` pour ne pas transformer un signal d'audit en
invalidation (les contrats `assert not check.warnings` restent vrais).
Quatre familles :

* **relation contredite** : « A uses B » alors que la preuve porte
  `HAS_WEAKNESS` (`CLAIM_RELATIONS`) ;
* **attribution de dataset** : « the CISA KEV catalog… » sur une preuve qui
  ne vient pas de KEV (`DATASET_HINTS`) ;
* **absence érigée en preuve** : « pas dans KEV, donc pas exploité »
  (`ABSENCE_CONCLUSION_RE`) ;
* **affirmation absolue** : « all/tous … » sans qualificatif
  (`ABSOLUTE_CLAIM_RE`, `ABSOLUTE_QUALIFIER_RE`).

`RAGService` les journalise (`logger.info`) et les expose préfixées
`Advisory claim check:`.

---

## 6. Prompt de génération

`SYSTEM_PROMPT` (dans `app/services/llm.py`) est réécrit autour d'un contrat
épistémique explicite, sans changer les titres Markdown attendus
(`## Answer`, `## Evidence chain`, `## Inferred conclusions`, `## Limits`) :

* répondre à la question posée, pas au voisinage ;
* distinguer ÉTABLI / NON ÉTABLI / CONTRADICTOIRE / INSUFFISANT ;
* une absence dans le contexte n'est pas une absence dans le graphe ;
* attribuer chaque fait au dataset qui le porte (NVD, CISA KEV, FIRST EPSS,
  MITRE ATT&CK/CWE/CAPEC) ;
* pas de superlatif ni d'affirmation absolue sans preuve explicite ;
* une phrase = un fait = un ou plusieurs marqueurs `[E]` ; pas d'invention de
  marqueur ;
* conclure par `## Limits` quand la base ne permet pas de trancher.

---

## 7. Évaluation RAGAS : reproductibilité

`tests/eval/run_ragas.py` :

* `--judge-model` documenté comme devant différer du générateur, avec
  avertissement explicite sur `stderr` si les deux modèles sont identiques ;
* `--repeats N` : N passes par métrique, moyenne et écart-type
  (`aggregate_std`, `<metrique>_std` par question) ;
* `--score-checkpoint` (défaut `reports/ragas/scores.jsonl`) : une ligne par
  `(question, métrique, répétition)`, permettant d'arrêter après n'importe
  quelle métrique et de reprendre sans re-payer le quota ; la couverture est
  publiée par métrique (`coverage`) au lieu d'être implicite ;
* chaque métrique est évaluée séparément : la précision de contexte peut
  donc être mesurée progressivement sur 21/21 même sous quota serré ;
* empreinte de run (`run.fingerprint`) = SHA-256 tronqué de
  (générateur, juge, hash du benchmark, hash du dataset, commit, métriques),
  stockée dans chaque ligne de checkpoint : un score d'un autre run n'est
  jamais réutilisé ;
* métadonnées de reproductibilité dans le rapport : `git_commit`,
  `benchmark_sha256`, `dataset_sha256`, température du juge, `max_workers`,
  profondeur de traversal, liste des métriques ;
* agrégat par catégorie (`by_category`).

---

## 8. Tests de non-régression ajoutés

`backend/tests/test_evidence_selection.py` (15 tests) :

| Test | Garantie |
| --- | --- |
| `test_asked_relation_is_not_displaced_by_neighbours` | 8/8 `MITIGATED_BY` avec 40 arêtes de bruit |
| `test_analytics_survive_a_noisy_graph` | l'analytique atteint le prompt |
| `test_gap_lines_are_inside_the_budget_and_never_citable` | budget tenu, `GAP` non citables |
| `test_named_entity_survives_a_tiny_budget` | germe conservé à 1 200 caractères |
| `test_omitted_evidence_is_reported` | `omitted_total > 0` + `NOTE` |
| `test_edge_citation_uses_the_dataset_that_asserted_it` | provenance d'arête |
| `test_edge_endpoints_count_as_known_identifiers` | pas de faux « Identifiers not present » |
| `test_claim_check_flags_a_contradicted_relation` | relation contredite |
| `test_claim_check_accepts_the_relation_the_edge_states` | pas de faux positif |
| `test_claim_check_flags_wrong_source_attribution` | attribution KEV erronée |
| `test_claim_check_flags_absence_used_as_proof` | absence ≠ preuve |
| `test_claim_check_flags_an_absolute_claim` | superlatif non étayé |
| `test_claim_warnings_never_invalidate_the_answer` | `claim_warnings` hors `warnings` |
| `test_question_profile_names_the_relation_the_benchmark_expects` | profil ↔ `benchmark.yaml` |
| `test_named_entities_become_the_anchors` | ancres = entités nommées |

Les deux derniers lisent `benchmark.yaml` : ils échouent si le profil ou les
ancres cessent de reconnaître ce que le benchmark gelé demande.

Suite complète : **74 tests passent**. Trois tests de `test_parsers.py`
(`test_cwe_parse_real_subset`, `test_manifest_is_hash_based`,
`test_epss_rejects_missing_header`) échouent par `PermissionError`
d'environnement (`pytest-of-user`), sans lien avec ces correctifs ; ils sont
exclus de la commande de vérification ci-dessous.

---

## 9. Limites assumées

1. Les scores de priorité (60/45/30/25/…) sont heuristiques et n'ont pas été
   calibrés sur une mesure réelle : le graphe Neo4j n'était pas disponible.
2. La priorisation ne crée pas d'information : une arête absente du
   traversal reste absente du contexte.
3. `claim_warnings` est consultatif par construction.
4. Aucune campagne RAGAS V2 n'a été exécutée : voir
   `RAPPORT_RAGAS_V2.md` pour l'état exact et les commandes de reprise.

## 10. Vérification

```powershell
cd backend
.\.venv\Scripts\python.exe -m pytest tests/ -q `
  --deselect tests/test_parsers.py::test_cwe_parse_real_subset `
  --deselect tests/test_parsers.py::test_manifest_is_hash_based `
  --deselect tests/test_parsers.py::test_epss_rejects_missing_header
```

Résultat attendu : `74 passed`.

