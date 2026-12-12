# Audit technique — pipeline Graph RAG CyberGraph AI

**Périmètre** : `backend/app/services/{citations,llm,rag,traversal,retrieval,query_processing,gemini}.py`,
`backend/tests/eval/{run_ragas.py,benchmark.yaml}` et les artefacts de mesure de
`reports/ragas/` (rapport V1, dataset, diagnostics de contexte).

**Méthode** : lecture du code de production, confrontation aux mesures V1 déjà
produites (21 questions scorées sur 24), puis reproduction locale du défaut de
sélection avec des `TraversalResult` synthétiques (aucun accès Neo4j requis).
Le commit de référence est `fa32f31` (branche `master`).

> **Ce qui n'a pas pu être exécuté.** Le démon Docker est arrêté et le port
> Neo4j 7687 est fermé : la pipeline réelle n'a donc pas pu être rejouée, et
> aucune nouvelle mesure RAGAS n'a été produite. Les chiffres cités ci-dessous
> sont ceux du rapport V1 (`reports/ragas/ragas_report.json`), pas ceux d'une
> exécution post-correctifs.

---

## 1. Constat quantifié de l'état V1

`reports/ragas/context_diagnostics.json` (21 questions, `max_context_chars=
9000`, `max_nodes=200`) :

| Indicateur | Valeur V1 |
| --- | --- |
| Arêtes attendues par le benchmark | 32 |
| Arêtes effectivement trouvées par le traversal | 32 (100 %) |
| Arêtes effectivement présentes dans le prompt | **7 (21,9 %)** |
| Questions dont toutes les arêtes attendues sont dans le prompt | 2 / 9 |
| Questions dont aucune arête attendue n'atteint le prompt | **6** (q06, q08, q10, q11, q13, q17) |
| Longueur de contexte (min / médiane / max) | 9 071 / 10 704 / 10 816 caractères |
| Contextes dépassant le budget de 9 000 caractères | **21 / 21** |
| Lignes `GAP` injectées au total | 552 |

Autrement dit : la récupération est bonne, l'assemblage du contexte détruit
l'information. Le LLM ne peut pas citer ce qu'il ne voit pas, et le juge RAGAS
ne peut pas mesurer une précision de contexte sur des preuves absentes.

Scores V1 (juge `gemini-3.5-flash-lite`, RAGAS 0.3.9) :

| Métrique | Score | Couverture |
| --- | --- | --- |
| `faithfulness` | 0,8246 | 21 / 21 |
| `answer_relevancy` | 0,7856 | 21 / 21 |
| `context_recall` | 0,6643 | 21 / 21 |
| `llm_context_precision_with_reference` | **0,2099** | **7 / 21** |

La couverture partielle de la précision de contexte (7 questions) interdit de
comparer ce chiffre à une mesure complète : il porte sur les seules questions
dont le juge a bien voulu rendre un verdict.

---

## 2. Défauts critiques

### D1 — La sélection des preuves ignorait la question (critique)

`EvidenceBuilder.build` ordonnait les arêtes par un score global (degré du
nœud, confiance, ancienneté) puis les ajoutait dans cet ordre, sans jamais
regarder ce que la question demandait. Une question « quelles mesures
atténuent T1190 ? » entrait donc en concurrence avec des dizaines d'arêtes
`MAPS_TO`/`HAS_WEAKNESS` de voisinage, et les 8 arêtes `MITIGATED_BY`
attendues pouvaient être évincées avant d'atteindre le prompt.

C'est exactement ce que montrent les diagnostics : le traversal trouve les 32
arêtes attendues, 7 seulement survivent à l'assemblage, et les six questions
à zéro arête sont précisément des questions de relation (mitigations,
techniques, paquets, motifs d'attaque).

**Impact** : `context_recall` plafonne à 0,6643 ; les questions q10
(mitigations de T1190) et q18 (analytique EPSS) obtiennent une précision de
contexte de 0,2 et 0,0 alors que la donnée existe en base.

### D2 — Le budget de contexte n'était pas un budget (critique)

Les lignes `GAP` (552 au total, ~26 par question) étaient ajoutées **après**
le calcul du budget, hors décompte. Résultat : 21 contextes sur 21 dépassent
les 9 000 caractères configurés, jusqu'à 10 816. Le modèle de génération
reçoit un contexte plus long que prévu, ce qui dilue les preuves utiles et
favorise les affirmations non étayées (faithfulness 0,82).

### D3 — L'analytique passait après les voisins (critique)

Les faits analytiques (EPSS, KEV, agrégats) étaient insérés après la boucle
des nœuds voisins. Dès que le voisinage remplissait le budget, l'analytique
était perdue, alors qu'elle est déterministe, courte et directement
demandée par les questions du type « quel est le CVE le plus exploité ? ».
q18 en est l'illustration : `context_precision = 0,0` et
`context_recall = 0,0`.

### D4 — Les abandons étaient silencieux (critique)

`EvidenceBundle` ne conservait aucune trace de ce qui n'avait pas tenu dans
le prompt. Un item écarté disparaissait sans avertissement, sans ligne
`NOTE`, sans compteur : impossible de distinguer « absent du graphe » de
« présent mais évincé ». C'est ce qui a masqué D1 pendant la campagne V1.

### D5 — La provenance d'une arête était empruntée au nœud (majeur)

Une citation d'arête prenait `source` sur le nœud cible (par exemple
`MITRE CAPEC`) au lieu de la provenance de l'arête elle-même (`MITRE
CWE+CAPEC`, `MITRE ATT&CK`). La citation devenait donc invérifiable : elle
désignait un dataset qui n'affirme pas la relation.

### D6 — `entity_ids` ignorait les extrémités d'arête (majeur)

Seuls les identifiants des nœuds entraient dans `entity_ids`. Un identifiant
présent uniquement comme extrémité d'arête (ex. `CAPEC-63` cité dans une
arête `EXPLOITED_BY`) déclenchait l'avertissement « Identifiers not present
in the evidence ». Le validateur punissait donc une citation correcte, ce qui
pousse le modèle à éviter des identifiants légitimes.

### D7 — Le prompt n'avait pas de contrat épistémique (majeur)

Le prompt système demandait de répondre avec des marqueurs `[E]`, sans
distinguer une information **établie** d'une information **absente**, ni un
désaccord entre sources, ni une conclusion d'absence (« pas dans KEV » ne
signifie pas « non exploité »). Les règles d'attribution de dataset étaient
implicites. Cela se lit dans les scores : `faithfulness` chute à 0,0 sur q03
et 0,2 sur q21, deux questions où la réponse doit surtout dire ce que la
base ne permet pas d'affirmer.

### D8 — La mesure elle-même n'était pas reproductible (majeur)

* générateur et juge étaient le même modèle (`gemini-3.5-flash-lite`) : le
  juge évalue des réponses dont il partage les biais ;
* une seule passe, sans écart-type : aucune idée de la variance du juge ;
* aucune empreinte de run (commit, hash du benchmark/dataset) dans le
  rapport : impossible de savoir quel code a produit quels scores ;
* pas de reprise après quota : une interruption après 7 questions de
  précision de contexte laisse un agrégat partiel non signalé comme tel.

---

## 3. Défauts secondaires

| # | Défaut | Effet |
| --- | --- | --- |
| S1 | `_node_line` lisait `name` uniquement dans les propriétés | lignes de preuve sans libellé lisible pour certains nœuds |
| S2 | priorité des `GAP` indépendante de la question | les lacunes utiles pouvaient être noyées dans 26 lignes |
| S3 | provenance des champs CVE implicite (`CVSS`, `KEV`, `EPSS`) | le modèle pouvait attribuer un champ au mauvais dataset |
| S4 | aucun test de non-régression sur l'assemblage du contexte | les régressions D1–D3 sont passées inaperçues |
| S5 | avertissements du validateur non remontés dans l'API | un contexte tronqué n'était visible que dans les logs |

---

## 4. Ce qui n'était pas un défaut (et a été préservé)

* le schéma Neo4j et les types de relation (CVE/CWE/CAPEC/Technique/
  Mitigation/Group/Package) ;
* `GraphExpander` et la stratégie de traversal (BFS par profondeur, budget de
  nœuds) ;
* le client de génération (Ollama ou Gemini via l'API compatible OpenAI) et
  les garde-fous déterministes (sécurité, injection, hors-périmètre, piège
  d'attribution) ;
* le format des marqueurs `[E1]` et des lignes `GAP <texte>` ;
* les contrats publics (`EvidenceBuilder.build(result, question)`,
  `EvidenceItem` à 3 arguments positionnels, `assert not check.warnings`).

---

## 5. Risques résiduels

1. Les poids de priorité (0–100 par palier) sont des heuristiques : ils
   n'ont pas été calibrés sur une mesure RAGAS réelle, faute de graphe
   disponible pendant cet audit.
2. La réduction de contexte reste dépendante de la qualité du traversal :
   une arête jamais récupérée ne peut pas être priorisée.
3. `claim_warnings` reste consultatif : aucun correctif n'a été appliqué aux
   réponses, pour ne pas transformer un signal d'audit en réécriture
   silencieuse.
4. Les scores V1 ne doivent pas être présentés comme un point de comparaison
   après correctifs tant que la campagne V2 n'a pas été exécutée.

