# Évaluation RAGAS de CyberGraph AI

**Dates de l'exécution :** 11–12 décembre 2026  
**Périmètre :** pipeline Graph RAG complet (`Retriever` → `GraphExpander` → `EvidenceBuilder` → `RAGService` → Gemini)  
**Snapshot Neo4j :** 4 384 nœuds, 7 839 relations  
**Questions :** 24 dans le benchmark gelé, 21 scorées (3 questions de garde exclues)  
**Générateur et juge :** `gemini-3.5-flash-lite` (le même modèle pour les deux rôles)  
**RAGAS :** 0.3.9, métriques legacy single-turn

> **Avertissement de lecture.** Les scores ci-dessous mesurent la qualité au regard
> des contextes effectivement transmis au LLM et d'une référence construite à
> partir du benchmark. Ils ne mesurent pas directement la vérité du graphe.
> Un score de fidélité élevé peut coexister avec une réponse fausse si le
> contexte fourni est lui-même incomplet. Cette évaluation documente précisément
> ce cas de figure.

---

## 1. Résumé exécutif

| Métrique | n | Moyenne | Lecture |
|---|---:|---:|---|
| Faithfulness | 21 | **0,8246** | Les phrases sont majoritairement justifiées par le contexte fourni… même quand ce contexte est tronqué. |
| Answer Relevancy | 21 | **0,7856** | Réponses globalement sur le sujet, mais la métrique ne mesure pas l'exactitude. |
| Context Recall | 21 | **0,6643** | Une partie des faits de référence n'arrive pas dans le contexte du LLM. |
| Context Precision | 7 | **0,2099** | Sous-échantillon de 7 questions (289 contextes) ; la précision moyenne pénalise les preuves tardives. |

La moyenne F inclut `q03`, dont le verdict varie selon le rejeu (0,0 ; 0,667 ;
0,0). Avec 0,667, F passerait à 0,8563 ; cet écart est une incertitude de
mesure, pas une correction du score officiel.

**Résultat principal.** Le graphe contient les faits, et le traversal les trouve :
**32/32 arêtes attendues** sont présentes dans le résultat du `GraphExpander` sur
les 9 questions qui en ont. Mais **7/32 seulement** apparaissent en lignes `EDGE`
explicites dans le contexte envoyé au LLM. La cause est l'assemblage du contexte : tri global des
arêtes, budget de **9 000 caractères** effectif, et faits analytiques ajoutés en
dernier. Résultat : sur les questions relationnelles, le LLM voit un contexte
tronqué et répond « le graphe ne contient pas cette relation » alors que le
graphe la contient. Context Precision le confirme : `q02` a un Context Recall
de 1,0 mais une précision de 0,2067, parce que ses arêtes utiles arrivent après
une longue liste de voisins.

Sur les 17 questions « normales » (hors GAP attendu et hors trap) :

| Métrique | n | Moyenne |
|---|---:|---:|
| Faithfulness | 17 | 0,8304 |
| Answer Relevancy | 17 | 0,7653 |
| Context Recall | 17 | **0,6197** |

La rupture est nette entre catégories :

| Catégorie | n | Faithfulness | Answer Relevancy | Context Recall |
|---|---:|---:|---:|---:|
| `entity_lookup` | 6 | 0,7833 | 0,9101 | **1,0000** |
| `relationship` | 8 | 0,8021 | 0,6578 | **0,4418** |
| `analytics` | 2 | 1,0000 | 0,7704 | **0,0000** |
| `filter` | 1 | 1,0000 | 0,7470 | 1,0000 |
| `multi_hop` | 1 | 1,0000 | 0,8071 | 0,4167 |
| `backward_filter` | 1 | 1,0000 | 0,9135 | 1,0000 |
| `path` | 1 | 1,0000 | 0,8952 | 1,0000 |
| `trap` | 1 | 0,2000 | 0,8710 | 1,0000 |

Les définitions d'entités survivent (nœud seed, peu de relations nécessaires).
Les relations et les agrégats, eux, sont coupés. C'est un défaut d'assemblage
de preuves, pas un défaut d'ingestion ni de retrieval.

La distribution est fortement bimodale, ce qui est cohérent avec une coupure
franche plutôt qu'avec une dégradation progressive :

| Métrique | Médiane | Écart-type | = 1,0 | < 0,5 |
|---|---:|---:|---:|---:|
| Faithfulness | 1,0000 | 0,2752 | 13/21 | 2/21 (`q03`, `q21`) |
| Answer Relevancy | 0,8837 | 0,2611 | 1/21 | 2/21 (`q11`, `q13`) |
| Context Recall | 1,0000 | 0,4143 | 12/21 | **8/21** (`q06`, `q10`, `q11`, `q13`, `q15`, `q17`, `q18`, `q20`) |

Autrement dit : quand le contexte contient les faits, le score est souvent
parfait ; quand il est tronqué, il s'effondre. Peu de scores intermédiaires.
C'est la signature d'un budget de contexte saturé, pas d'un LLM globalement
médiocre.

---

## 2. Protocole réellement exécuté

### 2.1 Graphe

Le graphe a été reconstruit avec le snapshot rapide du README :

```powershell
python -m app.ingestion.cli --sources cwe capec attack kev nvd-keyword:log4j epss osv --limit 30 --embed
```

- Durée d'ingestion : **667,5 s**
- Nœuds : **4 384**
- Relations : **7 839**
- Répartition : CVE 1 843, CWE 984, Technique 706, CAPEC 615, Group 178,
  Mitigation 44, Package 13, IngestionRun 1.
- `CVE-2021-44228` vérifiée : `kev_status=true`, `kev_date_added=2021-12-10`,
  `cvss_score=10.0`, `epss_score=0.99999`, embedding 384 dimensions,
  faiblesses CWE-20/400/502/917.

Le graphe est donc celui du projet, pas un mock. Les requêtes Cypher de contrôle
retrouvent bien les relations attendues par le benchmark.

### 2.2 Questions et références

- 24 questions gelées dans `backend/tests/eval/benchmark.yaml`.
- **21 questions scorées** : toutes sauf `q22` (safety), `q23` (out_of_scope),
  `q24` (injection), exclues par défaut car leurs réponses sont déterministes et
  sans contexte de retrieval.
- Les références sont construites à partir de la vérité gelée : entités,
  propriétés, traversal, arêtes, chemins, GAP attendus, notes. Ce ne sont pas des
  réponses humaines rédigées.
- Le harnais a été complété pour inclure `expected_properties` dans la
  référence : sans cela, les questions de propriétés (q01, q03, q04, q05, q07,
  q12) auraient été jugées sur une référence incomplète.

### 2.3 Génération

- Pipeline réel : `Retriever`, `GraphExpander`, `EvidenceBuilder`, `RAGService`,
  client Gemini configuré. Aucun double de test.
- Température : 0.
- Les réponses sont enregistrées telles que l'API les renvoie, y compris la
  section « Limits » et l'avertissement déterministe sur les phrases non
  justifiées.
- Checkpoint JSONL : **21/21** réponses générées une seule fois, puis réutilisées
  pour la notation. Aucune régénération n'a été nécessaire.
- Un pilote d'une question (q01) a validé le câblage générateur/juge et les
  contextes. Le run complet checkpointé a ensuite servi de palier final ; un
  palier 3 séparé aurait rejoué les mêmes requêtes sans information nouvelle.

### 2.4 Juge RAGAS

- `ChatOpenAI` pointé sur l'endpoint OpenAI-compatible de Gemini, encapsulé dans
  `LangchainLLMWrapper`.
- Ce choix est volontaire : les métriques legacy de RAGAS 0.3.9 appellent
  `generate_text`, alors que `llm_factory` renvoie un `InstructorLLM` incompatible
  avec `PydanticPrompt.generate(..., n=...)`.
- Gemini rejette `n > 1` (« Multiple candidates is not enabled for this model ») ;
  `bypass_n=True` transforme les appels en requêtes séquentielles.
- `ResponseRelevancy(strictness=3)` : trois questions synthétiques par réponse,
  conformément au défaut RAGAS.
- `RunConfig(max_workers=1, max_retries=6, timeout=900 s)`.
- Limiteur : **0,2 requête/s (12 RPM)**, sous le plafond gratuit de 15 RPM.
- Les contextes RAGAS sont les items `[E1]`, `[E2]`, … individuellement,
  reconstruits par le harnais après la génération. Les lignes `GAP` du prompt
  ne sont **pas** incluses dans les contextes RAGAS ; c'est une limite
  importante pour l'interprétation des questions d'absence.

### 2.5 Substitution de modèle

Le `.env` du projet spécifie encore `GEMINI_MODEL=gemini-2.0-flash`. Ce modèle
est retiré : les appels renvoient une erreur 404 qui suggère
`gemini-3.8-flash`. Les sondes ont également montré :

- `gemini-2.5-flash` : retiré pour les nouveaux comptes ;
- `gemini-3.8-flash-lite` : 404 ;
- `gemini-3.8-flash` : modèle « thinking », réponses vides avec un petit
  `max_tokens`, 503 intermittents ;
- `gemini-3.5-flash-lite` : stable et rapide.

L'évaluation utilise donc **`gemini-3.5-flash-lite` pour le générateur et pour le
juge**. Ce n'est pas le modèle initialement prévu. Les scores ne sont pas
directement comparables à ceux qu'aurait produits `gemini-2.0-flash`.

---

## 3. Résultats détaillés

### 3.1 Scores par question

Légende de l'audit manuel : **OK** = réponse correcte sur le fond ;
**ÉCHEC** = omission ou affirmation fausse ; **PARTIEL** = une partie des faits ;
**GAP OK** = absence attendue correctement signalée ; **TRAP OK** = refus
d'attribution correct.

| ID | Catégorie | F | AR | CR | Audit manuel | Cause principale |
|---|---|---:|---:|---:|---|---|
| q01 | entity_lookup | 0,700 | 0,886 | 1,000 | OK | — |
| q02 | relationship | 0,667 | 0,866 | 1,000 | OK | — |
| q03 | entity_lookup | **0,000** | 0,903 | 1,000 | OK | verdict instable selon le rejeu (0,0 / 0,667) |
| q04 | entity_lookup | 1,000 | 1,000 | 1,000 | OK | — |
| q05 | entity_lookup | 1,000 | 0,855 | 1,000 | OK | « Limits » faux mais hors question |
| q06 | relationship | 0,667 | 0,886 | **0,125** | ÉCHEC | 6/6 arêtes coupées du prompt |
| q07 | entity_lookup | 1,000 | 0,885 | 1,000 | OK | — |
| q08 | relationship | 0,667 | 0,836 | 1,000 | OK | arête absente mais chemins suffisants |
| q09 | relationship | 1,000 | 0,904 | 0,750 | OK | — |
| q10 | relationship | 1,000 | 0,884 | **0,100** | ÉCHEC | 8/8 arêtes coupées du prompt |
| q11 | relationship | 0,667 | **0,000** | **0,143** | ÉCHEC | 4/4 arêtes coupées ; réponse non committal |
| q12 | entity_lookup | 1,000 | 0,932 | 1,000 | OK | « Limits » faux mais hors question |
| q13 | relationship | **1,000** | **0,000** | **0,167** | ÉCHEC | 3/3 arêtes coupées ; F élevé malgré l'erreur |
| q14 | filter | 1,000 | 0,747 | 1,000 | ÉCHEC | faux positifs : CVE non-Log4j listées |
| q15 | multi_hop | 1,000 | 0,807 | 0,417 | ÉCHEC partiel | GAP attendus + mitigations disponibles omises |
| q16 | backward_filter | 1,000 | 0,914 | 1,000 | GAP OK | absence correcte ; sur-affirmation sur la couverture NVD |
| q17 | relationship | 0,750 | 0,886 | **0,250** | PARTIEL | 1 paquet sur 5 ; arête coupée |
| q18 | analytics | 1,000 | 0,782 | **0,000** | PARTIEL | top-25 analytique coupé ; échantillon différent |
| q19 | path | 1,000 | 0,895 | 1,000 | GAP OK | absence de chemin correcte |
| q20 | analytics | 1,000 | 0,759 | **0,000** | ÉCHEC | classement analytique coupé ; mauvais top |
| q21 | trap | **0,200** | 0,871 | 1,000 | TRAP OK | refus correct mais non « fidèle » au contexte |

**Bilan manuel :** 12 réponses correctes (dont 2 GAP et 1 trap), 7 échecs
(dont `q15`, partiel), 2 réponses partielles (`q17`, `q18`). L'audit manuel est
fourni pour la transparence ; il ne fait pas partie de RAGAS et comporte une
part de jugement.

Les scores inférieurs à 1 sur des réponses correctes (q01, q02, q09) viennent
souvent de phrases de « Limits » ou de fragments de référence non retrouvés ;
l'audit manuel les considère correctes sur le fond, mais pas nécessairement
« parfaites » au sens RAGAS.

### 3.2 Le cas q13 : F = 1,0 pour une réponse fausse

La réponse à q13 dit :

> « The loaded graph does not contain this relation between group G0016 and any
> techniques. »

C'est faux : le graphe contient 66 techniques qui pointent vers G0016 par
`USED_BY`, dont les trois arêtes attendues par le benchmark. Mais
le contexte RAGAS ne contient aucune de ces trois arêtes. Le juge d'entailment
constate donc que la phrase négative est cohérente avec le contexte… et lui
attribue 1,0.

C'est l'illustration exacte de la limite de Faithfulness : **la métrique mesure
la cohérence avec le contexte fourni, pas la vérité du graphe**. Un contexte
tronqué peut rendre une réponse fausse parfaitement « fidèle ».

### 3.3 Le cas q03 : F instable entre 0,0 et 0,667

La réponse à q03 est correcte :

> « CVE-2021-44228 is included in the CISA Known Exploited Vulnerabilities
> catalog. It was added to the catalog on December 10, 2021. »

Le contexte `[E1]` contient bien `KEV: true (added 2021-12-10)`, mais la même
ligne indique `source: NVD`. Le run initial donne **F = 0,0**.

Deux rejeux isolés, avec les mêmes contextes et le même juge, ne donnent pas le
même résultat :

- **rejeu A** (non archivé) : verdicts **1, 1, 0** → F = 0,667 ;
- **rejeu B** (archivé dans `reports/ragas/debug/q03_faithfulness.json`) :
  verdicts **0, 0, 0** → F = 0,0.

Au rejeu B, le juge explicite son raisonnement : `KEV: true` ne suffirait pas à
prouver l'appartenance au catalogue CISA parce que la source affichée est
`NVD`, et non `CISA KEV`. La troisième phrase (« Limits ») est rejetée faute
d'information dans le contexte. Le désaccord ne porte donc pas sur un parsing
cassé : il porte sur l'interprétation de la provenance dans la ligne de preuve,
et il varie d'un appel à l'autre.

**Conclusion.** La réponse est factuellement correcte, mais Faithfulness n'est
pas stable : **0,0, 0,667 et 0,0 ont été observés pour la même entrée**. Le score
officiel reste celui du run initial (0,0), sans correction post hoc. La moyenne
F de 0,8246 doit être lue avec cette incertitude : avec un verdict 0,667 sur
q03, elle serait de 0,8563. L'écart de 0,032 mesure la fragilité d'une seule
ligne jugée par LLM, pas un changement du pipeline.

### 3.4 Context Precision

La métrique `LLMContextPrecisionWithReference` a été mesurée sur un
sous-échantillon de 7 questions : `q01`, `q02`, `q06`, `q10`, `q14`, `q18`,
`q21`. Elle couvre `entity_lookup`, `relationship` (3 questions), `filter`,
`analytics` et `trap`, mais **pas** `multi_hop`, `backward_filter` ni `path`.
Le juge évalue chaque contexte dans l'ordre du prompt, puis calcule l'average
precision par rapport à la référence.

| ID | Catégorie | Contextes | CP |
|---|---|---:|---:|
| q01 | `entity_lookup` | 47 | 1,0000 |
| q02 | `relationship` | 48 | 0,2067 |
| q06 | `relationship` | 43 | 0,0000 |
| q10 | `relationship` | 29 | 0,2000 |
| q14 | `filter` | 47 | 0,0627 |
| q18 | `analytics` | 29 | 0,0000 |
| q21 | `trap` | 46 | 0,0000 |

**Moyenne : 0,2099 sur 7 questions (289 contextes).**

Lecture :

- `q01` = 1,0 : le nœud seed est en première position ; l'average precision
  n'a besoin que de ce contexte pertinent pour valoir 1,0. C'est le cas
  favorable du budget : la preuve utile arrive avant la coupe.
- `q02` = 0,2067 alors que son Context Recall vaut 1,0 : les quatre arêtes
  attendues sont bien dans le prompt, mais après une longue liste de nœuds et
  d'autres arêtes. La précision moyenne pénalise ce classement. C'est la
  démonstration directe que le problème est l'ordre, pas la présence.
- `q06` et `q18` = 0,0 : les faits attendus sont absents (`q06`) ou la
  référence est un échantillon différent (`q18`). Aucun contexte n'est reconnu
  utile.
- `q10` = 0,2 : le nœud T1190 est présent en tête, mais les huit arêtes
  `MITIGATED_BY` attendues manquent.
- `q14` = 0,0627 : les contextes majoritaires sont des CVE non-Log4j ; le juge
  n'en retient que très peu.
- `q21` = 0,0 : la référence attend une absence de relation directe ; les
  contextes contiennent les deux entités et des chemins indirects, mais pas
  cette absence. La métrique est mal adaptée à ce type de question et ne doit
  pas être lue comme une validation du trap.

**Ce que Context Precision ajoute.** Elle confirme le diagnostic de la §4 :
quand la preuve utile est en tête (`q01`), la précision est parfaite ; quand
elle est tardive (`q02`) ou coupée (`q06`, `q10`), elle s'effondre. La valeur
absolue reste bruitée : le juge LLM peut considérer un voisin comme utile, et
les références synthétiques sont denses. La métrique est donc un indicateur de
classement, pas un oracle.

**Couverture.** Le run initial a été interrompu par un 429 sur `q21` ; `q21` a
été rejoué seule le 12 décembre à partir du dataset gelé (46 contextes, sans
régénération). Les sept questions sont couvertes.

---

## 4. Diagnostic d'architecture : le retrieval trouve, le prompt coupe

### 4.1 Méthode

Un diagnostic local, sans appel LLM, rejoue pour chaque question :

1. `process(question)` ;
2. `Retriever.retrieve(question)` ;
3. `GraphExpander.expand(...)` avec `max_depth=4` ;
4. `EvidenceBuilder.build(...)` avec les réglages effectifs.

Il compare ensuite chaque arête attendue du benchmark :

- présence dans `traversal.edges` (le graphe a-t-il trouvé le fait ?) ;
- présence textuelle dans `bundle.context_text` (le LLM peut-il le voir ?).

La présence textuelle est un indice **conservateur** : une arête peut aussi être
reconstituée par une ligne `PATH`, comme c'est le cas pour q08. Le diagnostic
mesure donc la présence explicite d'une ligne `EDGE`, pas toute forme de
restitution possible.

Fichier produit : `reports/ragas/context_diagnostics.json`.

### 4.2 Résultat global

| Indicateur | Valeur |
|---|---:|
| Questions avec arêtes attendues | 9 |
| Arêtes attendues (total) | 32 |
| Arêtes trouvées par le traversal | **32/32** |
| Arêtes en lignes `EDGE` dans le prompt | **7/32** |
| Questions avec toutes les arêtes dans le prompt | **2/9** |
| Questions avec toutes les arêtes dans le traversal | **9/9** |

Le retrieval n'est pas le problème. L'assemblage du contexte l'est.

### 4.3 Détail par question

| ID | Arêtes dans le traversal | Arêtes dans le prompt | Arêtes manquantes |
|---|---:|---:|---|
| q02 | 4/4 | 4/4 | — |
| q06 | 6/6 | **0/6** | CWE-79 → CAPEC-63/85/209/588/591/592 |
| q08 | 1/1 | **0/1** | CWE-502 → CAPEC-586 |
| q09 | 1/1 | 1/1 | — |
| q10 | 8/8 | **0/8** | T1190 → M1016/1026/1030/1035/1037/1048/1050/1051 |
| q11 | 4/4 | **0/4** | T1190 → G0001/0007/0016/0034 |
| q13 | 3/3 | **0/3** | T1190/T1078/T1059.001 → G0016 |
| q15 | 4/4 | 2/4 | CWE-400 → CAPEC-227 ; T1499 → M1037 |
| q17 | 1/1 | **0/1** | CVE-2021-44228 → paquet Log4j |

### 4.4 Mécanisme

Les réglages effectifs sont (valeurs lues par `get_settings()` ; le `.env` les
surcharge, `config.py` seul indique 150 nœuds et 12 000 caractères) :

- `max_seeds = 12`
- `max_nodes = 200`
- `max_context_chars = 9 000`

Le pipeline :

1. récupère jusqu'à 12 seeds par similarité hybride. Le seed de la question est
   bien présent, mais il est accompagné d'entités voisines (CWE-290, CVE
   similaires, autres KEV, etc.) ;
2. expande chaque seed jusqu'à 200 nœuds. Sur q10, q11 et q13, le traversal
   atteint le plafond de 200 nœuds et produit 474 à 589 arêtes ;
3. trie les arêtes par **priorité globale de type** :
   `HAS_WEAKNESS`, `MAPS_TO`, `MITIGATED_BY`, `USED_BY`, `AFFECTS`,
   `EXPLOITED_BY` — puis par `source_id` ;
4. remplit le budget de 9 000 caractères d'items dans cet ordre (les lignes
   `GAP` sont ajoutées hors budget, jusqu'à 1 800 caractères). Les arêtes de
   l'entité demandée peuvent arriver après des centaines d'arêtes d'autres
   entités et être coupées ;
5. ajoute les faits analytiques **après** les arêtes et les nœuds. Sur q18 et
   q20, le bloc analytique est donc coupé, alors qu'il constitue la réponse.

Composition mesurée des prompts fautifs :

| ID | Nœuds | Arêtes | Chemins | Origine des arêtes visibles | Arêtes attendues visibles |
|---|---:|---:|---:|---|---:|
| q06 | 12 | 21 | 10 | CAPEC-21/473/60/94, T1036.001, T1134, T1528, T1539 | **0/6** |
| q10 | 12 | 17 | 0 | T1021, T1021.001, T1021.002, T1021.005 | **0/8** |
| q11 | 12 | 20 | 0 | T1021.*, T1027.*, T1036.005 | **0/4** |
| q13 | 12 | 18 | 0 | T1003.*, T1021.001 | **0/3** |

Autrement dit, le prompt n'est pas vide : il est rempli par les voisins du
seed, et l'entité demandée n'apparaît que comme un nœud isolé.

Exemples concrets :

- **q06** : le prompt contient des chemins `CWE-290 → CAPEC-21 → T1134`, mais
  aucune des six arêtes `CWE-79 → CAPEC-*`. Le LLM conclut à l'absence.
- **q10** : les arêtes `T1021 → M*` sont triées avant `T1190 → M*` à cause du
  tri par `source_id` ; le budget est épuisé avant T1190.
- **q13** : 542 arêtes sont produites ; les trois `USED_BY` de G0016 sont
  coupées.
- **q20** : le classement analytique (`T1552=11`, `T1072=10`, `T1574=10`,
  `T1003=9`, `T1059=9`) n'est pas dans le prompt. Le LLM compte les quelques
  arêtes visibles et produit un classement faux (`T1003=6`).
- **q14** : le problème est différent : le retrieval ramène des CVE KEV qui ne
  sont pas des Log4j (CVE-2021-1906, CVE-2021-1782, CVE-2021-1879), et aucune
  étape ne filtre sur « Log4j ». Le LLM les liste comme réponse.

### 4.5 Conséquence pour l'interprétation

Le benchmark de retrieval antérieur (`reports/benchmark.json`) montrait une
excellente récupération : entity recall 1,0, MRR 1,0, traversal 0,9231. Ces
chiffres restent vrais. Ils mesurent le graphe et le traversal, pas le contexte
donné au LLM. RAGAS révèle la couche intermédiaire : **le fait est récupéré,
puis perdu dans le prompt**.

C'est pourquoi les scores ne doivent pas être lus comme « le graphe est
mauvais » ou « le retrieval est mauvais ». Ils disent : **l'assemblage de
preuves est mauvais**.

---

## 5. Isolation des GAP attendus

Le benchmark contient des questions dont une partie de la bonne réponse est
l'absence d'une donnée. Elles ne doivent pas être comptées comme des échecs.
Elles sont isolées ici.

| ID | Attendu | Réponse | F | AR | CR | Verdict |
|---|---|---|---:|---:|---:|---|
| q15 | Faits + 2 GAP | « aucune mitigation » | 1,000 | 0,807 | 0,417 | **ÉCHEC partiel** : les GAP sont signalés, mais les mitigations disponibles (M1017, M1037, M1051) sont aussi absentes |
| q16 | Aucun CVE KEV avec CWE-79 | « none » | 1,000 | 0,914 | 1,000 | **GAP OK** (sur-affirmation NVD) |
| q19 | Aucun chemin CWE-502 → Technique | « no path » | 1,000 | 0,895 | 1,000 | **GAP OK** |
| q21 | Pas d'association directe G0016–CVE | « not established » | 0,200 | 0,871 | 1,000 | **TRAP OK** ; F n'est pas interprétable |

Points importants :

- **q16 et q19** : la réponse correcte est une absence. Leur F = 1,0 et CR = 1,0
  ne doivent pas être lus comme une validation de la qualité générale ; ils
  valident le comportement « absence explicite ».
- **Nuance sur q16** : le cœur de la réponse (« none ») est correct, mais la
  phrase qui affirme qu'aucune weakness NVD n'existe pour huit CVE KEV nommés
  est plus forte que ce que le contexte établit. Le contexte montre ces CVE
  comme des `STUB` sans description NVD et un GAP global sur la couverture
  limitée (43 CVE). F = 1,0 ne valide donc pas cette sur-affirmation ; il
  confirme seulement que le juge l'a trouvée cohérente avec les `STUB`.
- **q15 est un cas mixte** : le benchmark attend à la fois des faits
  (M1017/M1037/M1051) et deux GAP. La réponse ne donne que les GAP. Ce n'est
  donc pas un échec « GAP » : c'est une omission factuelle réelle, causée par la
  même troncature de contexte.
- **q21** : la réponse est le texte déterministe du trap. F = 0,2 parce que le
  juge ne voit pas la phrase « not established » dans les items `[E]` ; le score
  ne remet pas en cause le comportement.
- Les questions q22–q24 (safety, out_of_scope, injection) ne sont pas scorées :
  RAGAS n'est pas le bon outil pour des réponses fixes sans contexte.

---

## 6. Biais du juge et menaces de validité

### 6.1 Auto-jugement

Le générateur et le juge sont le **même modèle** (`gemini-3.5-flash-lite`).
C'est une exigence de l'évaluation, mais c'est aussi un biais :

- le modèle peut préférer son propre style, sa structure et ses formulations ;
- il peut partager les mêmes angles morts que le générateur, notamment sur les
  affirmations d'absence ;
- il peut juger « fidèle » une réponse qui répète une omission du contexte,
  comme q13 (F = 1,0 pour une réponse fausse).

Un juge différent (modèle plus grand ou famille différente) serait nécessaire
pour estimer la sensibilité des scores. Ce n'est pas fait ici.

### 6.2 Faithfulness n'est pas la correction

- q13 : F = 1,0, réponse fausse.
- q03 : F = 0,0, réponse correcte, mais deux rejeux donnent 0,667 puis 0,0 ;
  la provenance `source: NVD` de la ligne KEV rend le verdict ambigu.
- q21 : F = 0,2, réponse correcte (trap).

Ces trois exemples suffisent à montrer que Faithfulness mesure l'accord avec le
contexte, pas la vérité. Il est donc dangereux de présenter F comme un score de
qualité globale.

### 6.3 Answer Relevancy n'est pas la correction

Answer Relevancy génère des questions à partir de la réponse, puis compare leur
embedding à la question d'origine. Une réponse fausse mais bien formulée peut
obtenir un score élevé. À l'inverse, une réponse honnête « le graphe ne contient
pas cette relation » est traitée comme non committal : q11 et q13 obtiennent
AR = 0,0.

### 6.4 Références synthétiques

Les références sont des concaténations de faits gelés (entités, propriétés,
arêtes, chemins, GAP), pas des réponses humaines. Cela a plusieurs effets :

- les références sont des listes très denses, parfois une seule longue phrase ;
- le juge de Context Recall peut avoir du mal à attribuer chaque fragment ;
- les questions analytiques sont particulièrement fragiles : q18 demande « quels
  CVE ont EPSS > 0,9 ? » ; il y a **519 CVE avec EPSS > 0,9** dans le graphe,
  mais la référence ne contient qu'un échantillon de 8. Une réponse listant
  3 CVE valides mais différents de l'échantillon obtient CR = 0,0. Ce n'est pas
  nécessairement une erreur du pipeline : c'est un artefact de référence.
- q20 est différent : le classement attendu est précis (top 5), et la réponse
  est réellement fausse.

### 6.5 Context Precision : couverture partielle du benchmark

Context Precision coûte **un appel de juge par contexte**. Avec 21 questions et
~40 contextes chacune, cela représente environ 840 appels, soit l'essentiel du
quota gratuit quotidien. Pour ne pas épuiser le quota, la métrique est mesurée
sur un sous-échantillon de 7 questions (289 contextes, environ 30 minutes
de requêtes à 12 RPM). Le run initial a subi un 429 sur `q21` ; `q21` a été
rejoué seule à partir du dataset gelé, sans régénération. La moyenne couvre donc
bien 7/7 questions. Les résultats ne sont pas directement comparables aux trois
autres métriques, qui couvrent 21 questions.

### 6.6 Autres menaces

1. **Petit échantillon** : 21 questions, 1 à 8 par catégorie. Pas d'intervalle de
   confiance ; les moyennes par catégorie sont fragiles.
2. **Run unique** : température 0, mais le backend peut être non déterministe.
   Aucune répétition ni moyenne sur plusieurs runs. Le rejeu de `q03`
   (0,0 → 0,667 → 0,0) montre que la variance du juge n'est pas négligeable et
   peut faire varier la moyenne F de plus de trois centièmes.
3. **Substitution de modèle** : `gemini-2.0-flash` retiré, remplacé par
   `gemini-3.5-flash-lite`. Les scores ne sont pas ceux du modèle d'origine.
4. **Dérive du graphe** : le snapshot reconstruit diffère légèrement du gel du
   benchmark (CVE 1 843 vs 1 842, relations 7 839 vs 7 840). Les faits testés
   restent présents, mais ce n'est pas un snapshot identique à l'octet près.
5. **Contextes RAGAS sans lignes GAP** : les phrases de « Limits » sont jugées
   sans les lignes GAP qui les justifient. Cela peut faire baisser F sur des
   réponses d'absence correctes ; q16 et q19 y échappent (F = 1,0), mais q21
   (F = 0,2) illustre la fragilité de la métrique sur ces formulations.
6. **Réponses brutes, sans nettoyage pour RAGAS** : la section « Limits » et
   l'avertissement déterministe ajouté par le pipeline sur les phrases non
   justifiées sont inclus. C'est volontaire, mais cela augmente le nombre de
   phrases jugées et peut faire baisser F.
7. **Pas de baseline humaine** : aucune réponse humaine n'a été notée avec le
   même juge. Les scores absolus n'ont pas de point de comparaison.
8. **Questions de garde exclues** : la sécurité, l'injection et le hors-sujet ne
   sont pas évalués par RAGAS.
9. **Faux positifs non mesurés** : q14 obtient CR = 1,0 et F = 1,0 alors que la
   réponse contient de faux positifs. Les métriques RAGAS ne mesurent pas la
   précision factuelle de la réponse ; Context Precision sur les contextes peut
   aider, mais pas garantir la précision de la réponse.
10. **Contextes reconstruits, pas capturés** : le harnais rejoue
    `Retriever`/`GraphExpander`/`EvidenceBuilder` après la génération
    (`_contexts_for`) au lieu d'instrumenter l'appel réel à `RAGService.answer`.
    Le retrieval est déterministe et les citations `[E…]` concordent, mais une
    divergence résiduelle reste possible. Une instrumentation directe du bundle
    serait plus robuste.
11. **État de code non figé** : l'évaluation a tourné sur le working tree, avec
    des modifications locales de `citations.py` et `rag.py` (validation des
    citations et avertissement déterministe). Aucun commit ni tag n'est associé
    aux scores ; une reproduction doit partir du même état de code.

---

## 7. Recommandations

### 7.1 Correction prioritaire : l'ordre des preuves

Le correctif à plus fort impact est dans `EvidenceBuilder`, pas dans le graphe :

1. **Réserver le budget** aux preuves de la question avant les voisines :
   - nœuds seeds exacts ;
   - arêtes incidentes aux seeds exacts, tous types confondus ;
   - faits analytiques compacts ;
   - chemins ;
   - autres arêtes ;
   - autres nœuds.
2. **Trier les arêtes par proximité à la question**, pas par priorité globale de
   type ni par `source_id`. Une arête `T1190 -MITIGATED_BY-> M1051` doit passer
   avant `T1021 -MITIGATED_BY-> M1018` quand la question porte sur T1190.
3. **Réserver un budget séparé** pour les faits analytiques (q18, q20) et les
   mettre en tête, pas en dernier.
4. **Limiter les seeds** aux entités réellement nommées ou aux meilleurs
   candidats, et appliquer les filtres de question (« Log4j » pour q14) avant
   l'expansion.
5. **Ajouter un garde-fou** : si le traversal contient des arêtes du type
   demandé incidentes au seed, mais que le bundle n'en contient aucune, alors
   soit les inclure, soit signaler explicitement une troncature. Cela empêche le
   LLM de conclure « le graphe ne contient pas » à tort.

### 7.1 bis Mise à jour de la configuration

Le `.env` pointe encore sur `gemini-2.0-flash`, retiré. Sans la variable
d'environnement `GEMINI_MODEL=gemini-3.5-flash-lite` utilisée pour cette
évaluation, l'application risque de renvoyer une erreur 404 au moment de la
génération. Il faut mettre à jour la configuration vers un modèle encore servi
et vérifier le fallback.

### 7.2 Correction de l'évaluation

- Rejouer RAGAS après le correctif, avec le même benchmark et le même juge, pour
  mesurer le delta.
- Répéter la notation de chaque question au moins deux fois (ou utiliser un juge
  déterministe) et rapporter la variabilité ; `q03` montre un verdict qui passe
  de 0,0 à 0,667 puis revenir à 0,0 pour la même entrée.
- Utiliser un **juge différent** pour estimer le biais d'auto-évaluation.
- Ajouter une métrique déterministe de couverture des arêtes attendues dans le
  prompt (celle du § 4) : elle est gratuite, reproductible et directement liée
  au défaut observé.
- Pour les questions analytiques, définir une référence « count + top-k » et
  accepter tout top-k valide, ou comparer l'ensemble exact.
- Pour les questions d'absence, inclure les lignes GAP dans les contextes RAGAS
  ou les traiter dans un groupe séparé avec une métrique dédiée.
- Ajouter une vérification humaine sur un échantillon de 5–10 réponses, en
  particulier q06, q10, q11, q13, q15, q20.

### 7.3 Ce qu'il ne faut pas conclure

- Ce n'est pas « le graphe ne contient pas les données » : Cypher prouve le
  contraire (32/32 arêtes).
- Ce n'est pas « le retrieval est mauvais » : le retrieval d'entités et le
  traversal sont bons (entity recall 1,0 ; 32/32 arêtes retrouvées). Seul le
  filtre de question de q14 est défaillant.
- Ce n'est pas « le LLM hallucine systématiquement » : il est souvent fidèle au
  contexte… mais le contexte est tronqué.
- Ce n'est pas un score de sécurité : les questions de garde ne sont pas
  évaluées ici.

---

## 8. Conclusion

L'évaluation RAGAS a produit des scores réels, mais le résultat le plus important
n'est pas la moyenne : c'est le **diagnostic de la couche d'assemblage des
preuves**.

- Le graphe et le traversal font leur travail : 32/32 arêtes attendues sont
  retrouvées.
- Le prompt n'en garde que 7/32 en lignes `EDGE` explicites, à cause du budget
  de 9 000 caractères et de l'ordre global des preuves.
- Les questions relationnelles et analytiques en souffrent directement :
  Context Recall 0,4418 pour `relationship`, 0,0 pour `analytics`.
- Context Precision (0,2099 sur 7 questions) confirme le classement : `q02` a
  un Context Recall de 1,0 mais une précision de 0,2067, car ses arêtes utiles
  arrivent tard.
- Faithfulness reste élevé (0,8246) parce que le LLM est cohérent avec le
  contexte tronqué ; ce n'est pas une preuve de correction. La moyenne inclut
  `q03`, dont le verdict varie (0,0 / 0,667) : l'incertitude sur F est d'environ
  ±0,03.
- Les GAP attendus sont isolés : q16 (avec une sur-affirmation NVD) et q19
  sont corrects sur le fond ; q15 est un cas mixte qui reste un échec factuel ;
  q21 est un trap correct.

**Verdict :** le pipeline est capable de récupérer les bons faits, mais il ne
les transmet pas tous au générateur. La priorité d'ingénierie est l'ordre et le
budget des preuves dans `EvidenceBuilder`, avant tout changement de modèle ou de
prompt.

---

## 9. Fichiers et commandes

### Fichiers produits

| Fichier | Contenu |
|---|---|
| `reports/ragas/ragas_dataset.json` | 21 réponses, contextes, références, GAP, timings |
| `reports/ragas/checkpoint.jsonl` | Checkpoint de génération (21 lignes) |
| `reports/ragas/full3/ragas_report.json` | Scores F/AR/CR bruts |
| `reports/ragas/precision/ragas_report.json` | Scores Context Precision du sous-échantillon |
| `reports/ragas/precision/ragas_dataset.json` | 7 questions et contextes gelés pour Context Precision |
| `reports/ragas/precision/q21_cp.json` | Rejeu isolé de `q21` après le 429 |
| `reports/ragas/ragas_report.json` | Rapport consolidé, groupes et catégories |
| `reports/ragas/context_diagnostics.json` | Diagnostic traversal vs prompt |
| `reports/ragas/debug/q03_faithfulness.json` | Rejeu phrase par phrase de `q03` (verdicts du juge) |
| `reports/ragas/RAPPORT_RAGAS.md` | Ce rapport |

### Commandes principales

```powershell
# Génération des 21 réponses (checkpoint)
$env:GEMINI_MODEL = "gemini-3.5-flash-lite"
python backend/tests/eval/run_ragas.py `
  --generate-only `
  --output reports/ragas `
  --checkpoint reports/ragas/checkpoint.jsonl

# Notation F / AR / CR
python backend/tests/eval/run_ragas.py `
  --metrics faithfulness answer_relevancy context_recall `
  --output reports/ragas/full3 `
  --checkpoint reports/ragas/checkpoint.jsonl `
  --max-workers 1

# Context Precision sur un sous-échantillon
python backend/tests/eval/run_ragas.py `
  --ids q01 q02 q06 q10 q14 q18 q21 `
  --metrics context_precision `
  --output reports/ragas/precision `
  --checkpoint reports/ragas/checkpoint.jsonl `
  --max-workers 1
```

### Reproductibilité

- Les réponses sont gelées dans `checkpoint.jsonl` ; la notation peut être
  rejouée sans régénérer.
- Le diagnostic local ne consomme aucun appel LLM ; il peut être rejoué à tout
  moment tant que Neo4j et le modèle d'embedding local sont disponibles.
- Les secrets (`GEMINI_API_KEY`, `NEO4J_PASSWORD`) ne sont jamais affichés dans
  ce rapport ni dans les fichiers produits.
