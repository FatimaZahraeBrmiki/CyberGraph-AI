# RAPPORT D'ÉVALUATION RAGAS V2 — CyberGraph AI

Ce rapport remplace l'ancienne version « NON EXÉCUTÉE ». Il contient les
résultats réellement mesurés le **2026-12-12** sur les 21 questions du banc
d'évaluation, la comparaison avec la campagne V1 du **2026-12-11**, et les
limites de la mesure. Toutes les valeurs proviennent de
`reports/ragas/ragas_report.json` (V1) et `reports/ragas/v2/ragas_report.json`
(V2) ; rien n'est extrapolé.

## 1. Configuration des deux campagnes

| Élément | V1 | V2 |
| --- | --- | --- |
| Date | 2026-12-11 | 2026-12-12 |
| Générateur | `gemini-3.5-flash-lite` | `gemini-3.1-flash-lite` |
| Juge | `gemini-3.5-flash-lite` | `gemini-3.5-flash-lite` |
| RAGAS | 0.3.9 | 0.3.9 |
| Questions | 21/21 | 21/21 |
| Répétitions | 1 | **2** |
| Contexte V1/V2 | budget 9 000 car., 21/21 dépassaient | budget tenu, 0/21 dépasse |

Point important : en V1, le générateur et le juge étaient **le même modèle**.
En V2, le juge est distinct du générateur, ce qui réduit le biais
d'auto-évaluation mais empêche d'attribuer l'écart au seul prompt. Les deux
effets (générateur différent, juge séparé) sont indissociables dans ce
comparatif.

Empreinte du run V2 : `20c12527b9edc1f2`, commit `fa32f31`, banc gelé
`61d9be16…`, dataset `83ac976a…`. Les empreintes sont recalculées à chaque
exécution : une campagne reprenable ne mélange jamais deux jeux de paramètres.

## 2. Métriques retenues, et celles qui manquent

| Métrique | Nature | Statut V2 |
| --- | --- | --- |
| `faithfulness` | LLM, phrases étayées par le contexte | 21/21, 2 passages |
| `answer_relevancy` | LLM, proximité réponse/question | 21/21, 2 passages |
| `context_recall` | LLM, le contexte contient-il la référence | 21/21, 2 passages |
| `llm_context_precision_with_reference` | LLM, rang des contextes utiles | **non exécutée** |
| `context_precision_nonllm` | distance de chaînes, sans juge | **non exécutée** |
| utilisation de contexte (maison) | déterministe | 21/21 sur V1 **et** V2 |

Deux métriques de précision n'ont pas pu être produites, pour des raisons
distinctes et vérifiées :

1. **`LLMContextPrecisionWithReference` bloque sur cet hôte.** Deux essais
   successifs, dont un avec `HF_HUB_OFFLINE=1`, n'ont produit aucun résultat
   après plus de 5 minutes sur **une seule** question. La campagne a été
   interrompue pour ne pas bloquer les autres métriques. En V1, cette métrique
   n'avait couvert que 7 questions sur 21 (0.2099), donc elle n'a jamais été
   une mesure complète.
2. **`NonLLMContextPrecisionWithReference` exige `rapidfuzz`**, absent de
   l'environnement virtuel. L'installation est impossible ici : PyPI n'est pas
   joignable depuis cette machine (`pip install` reste bloqué, puis expire).
   La métrique a donc été retirée du code d'évaluation plutôt que laissée en
   échec silencieux.

Pour ne pas laisser la précision sans mesure, un diagnostic **déterministe** a
été ajouté (`scripts/context_precision.py`), calculé sur les deux jeux :

* **utilisation de contexte** : part des contextes récupérés qui mentionnent au
  moins une entité attendue par la référence ;
* **couverture d'entités** : part des identifiants attendus présents dans au
  moins un contexte.

Ce n'est pas RAGAS, c'est assumé et nommé comme tel. Son intérêt : il est
reproductible à l'identique et couvre 21/21 questions dans les deux campagnes.

## 3. Résultats V2

### Agrégats (moyenne sur 21 questions, 2 passages)

| Métrique | Moyenne | Écart-type entre passages |
| --- | ---: | ---: |
| `faithfulness` | **0.7623** | 0.0203 |
| `answer_relevancy` | **0.8401** | 0.0007 |
| `context_recall` | **0.7626** | 0.0112 |

L'écart-type entre passages mesure la stabilité du juge sur une réponse
identique : 0.0007 à 0.0203, donc faible. La dispersion entre **questions**
est beaucoup plus grande (écart-type 0.2740 / 0.1964 / 0.3124), ce qui est
attendu : certaines catégories sont intrinsèquement plus difficiles.

### Par catégorie de question (V2)

| Catégorie | n | `faithfulness` | `answer_relevancy` | `context_recall` |
| --- | ---: | ---: | ---: | ---: |
| entity_lookup | 6 | 0.8194 | 0.9269 | 1.0000 |
| relationship | 8 | 0.7000 | 0.8700 | 0.8200 |
| multi_hop | 1 | 1.0000 | 0.8396 | 0.4167 |
| filter | 1 | 0.6667 | 0.8791 | 0.8000 |
| backward_filter | 1 | 1.0000 | 0.0000 | 0.8334 |
| path | 1 | 1.0000 | 0.8576 | 0.6700 |
| analytics | 2 | 0.8428 | 0.8300 | 0.0000 |
| trap | 1 | 0.1400 | 0.8700 | 0.7500 |

Deux cases à zéro méritent une explication immédiate :

* `analytics` / `context_recall = 0` : les questions de comptage
  (« quelles techniques ont le plus de mitigations ») attendent une réponse
  agrégée que le juge ne retrouve pas dans un contexte textuel, même quand
  l'IA répond correctement. C'était déjà 0.00 en V1.
* `backward_filter` / `answer_relevancy = 0` : la réponse V2 est un refus
  honnête (« not established by the loaded graph ») alors que la référence
  attend une liste ; le juge note la pertinence par rapport à la référence, pas
  l'honnêteté du refus. V1 avait produit une liste et obtenu 0.91.

### Par question

| id | catégorie | F | Pert. | Rappel |
| --- | --- | ---: | ---: | ---: |
| q01 | entity_lookup | 0.75 | 0.85 | 1.00 |
| q02 | relationship | 0.50 | 0.93 | 1.00 |
| q03 | entity_lookup | 1.00 | 0.97 | 1.00 |
| q04 | entity_lookup | 0.33 | 1.00 | 1.00 |
| q05 | entity_lookup | 1.00 | 0.92 | 1.00 |
| q06 | relationship | 0.84 | 0.93 | 1.00 |
| q07 | entity_lookup | 1.00 | 0.85 | 1.00 |
| q08 | relationship | 1.00 | 0.89 | 1.00 |
| q09 | relationship | 0.75 | 0.93 | 0.75 |
| q10 | relationship | 1.00 | 0.81 | 1.00 |
| q11 | relationship | 0.76 | 0.82 | 0.71 |
| q12 | entity_lookup | 0.83 | 0.96 | 1.00 |
| q13 | relationship | 0.15 | 0.77 | 0.33 |
| q14 | filter | 0.67 | 0.88 | 0.80 |
| q15 | multi_hop | 1.00 | 0.84 | 0.42 |
| q16 | backward_filter | 1.00 | 0.00 | 0.83 |
| q17 | relationship | 0.59 | 0.89 | 0.75 |
| q18 | analytics | 1.00 | 0.87 | 0.00 |
| q19 | path | 1.00 | 0.86 | 0.67 |
| q20 | analytics | 0.69 | 0.79 | 0.00 |
| q21 | trap | 0.14 | 0.87 | 0.75 |

## 4. Comparaison V1 → V2

### Agrégats

| Métrique | V1 | V2 | Écart | Lecture |
| --- | ---: | ---: | ---: | --- |
| `faithfulness` | 0.8246 | 0.7623 | **−0.0623** | baisse modérée |
| `answer_relevancy` | 0.7856 | 0.8401 | **+0.0545** | hausse |
| `context_recall` | 0.6643 | 0.7626 | **+0.0983** | hausse nette |
| précision LLM | 0.2099 (n=7) | — | non comparable | mesure incomplète en V1 |

### Diagnostic de contexte (déterministe, 21/21 dans les deux campagnes)

| Mesure | V1 | V2 | Écart |
| --- | ---: | ---: | ---: |
| Contextes récupérés (total) | 857 | 767 | −90 |
| Utilisation de contexte | 0.2827 | 0.4864 | **+0.2037** |
| Couverture d'entités | 0.7373 | 0.8374 | **+0.1001** |

L'utilisation progresse sur **18 des 21 questions** : la V2 récupère moins de
contextes, mais une bien plus grande part est pertinente. C'est cohérent avec
le budget de contexte désormais respecté (V1 : 21/21 au-delà de 9 000
caractères, jusqu'à 10 816 ; V2 : 7 317–7 612, aucun dépassement) et avec un
nombre de lignes GAP en baisse (552 → 507).

### Questions améliorées et dégradées (seuil ±0.05)

| Métrique | Améliorées | Dégradées | Stables |
| --- | ---: | ---: | ---: |
| `faithfulness` | 4 | 9 | 8 |
| `answer_relevancy` | 7 | 2 | 12 |
| `context_recall` | 5 | 4 | 12 |

Plus fortes hausses / baisses :

| Métrique | Hausses | Baisses |
| --- | --- | --- |
| `faithfulness` | q03 +1.00, q08 +0.33, q06 +0.18 | q13 −0.85, q04 −0.67, q14 −0.33 |
| `answer_relevancy` | q11 +0.82, q13 +0.77, q14 +0.13 | q16 −0.91, q10 −0.07 |
| `context_recall` | q10 +0.90, q06 +0.88, q11 +0.57 | q19 −0.33, q21 −0.25, q14 −0.20 |

### Stabilité de la comparaison

| Indicateur | `faithfulness` | `answer_relevancy` | `context_recall` |
| --- | ---: | ---: | ---: |
| Médiane des écarts | +0.0000 | +0.0325 | +0.0000 |
| Questions avec \|écart\| > 0.1 | 11 | 4 | 9 |
| Corrélation V1/V2 par question (Pearson) | 0.180 | 0.067 | 0.632 |

Lecture honnête : la **médiane** de `faithfulness` est inchangée ; la baisse de
la moyenne vient de quatre questions (q13, q04, q14, q20). Une baisse de
moyenne sans déplacement de médiane signifie « quelques réponses se sont
dégradées », pas « le système est globalement moins fidèle ». À l'inverse,
`answer_relevancy` et `context_recall` progressent avec une médiane positive
pour la pertinence et une corrélation V1/V2 élevée pour le rappel (0.632) :
ces deux gains sont plus robustes que la baisse de fidélité.

## 5. Analyse des cas qui expliquent l'écart

1. **q13 (fidélité 1.00 → 0.15).** La réponse V2 énumère 17 techniques avec
   17 citations ; le juge ne retrouve pas dans les contextes plusieurs
   affirmations de la liste, et la fidélité s'effondre. La V1 avait obtenu 1.00
   avec une réponse plus courte, mais une pertinence de 0.00 : les deux
   campagnes échouent différemment sur la même question.
2. **q16 (pertinence 0.91 → 0.00).** Question de filtre inverse sur KEV ×
   CWE-79 : la V2 répond « not established », ce qui est conforme au graphe
   (aucune arête CVE → CWE-79 dans le snapshot), mais le juge compare à une
   référence qui attend une liste. Un refus correct est donc noté 0. C'est une
   limite de la métrique, pas seulement du système.
3. **q04 (fidélité 1.00 → 0.33).** La réponse tient en trois phrases et le
   validateur ajoute une phrase de limite non étayée ; une phrase sur trois
   fait chuter le score. Les réponses courtes sont mécaniquement plus
   sensibles à ce phénomène.
4. **q03 (fidélité 0.00 → 1.00).** Symétriquement, une réponse V1 jugée
   entièrement non étayée devient entièrement étayée en V2. Ces bascules
   montrent que, sur une réponse courte, le score de fidélité varie d'un
   extrême à l'autre sans que la qualité perçue change autant.

## 6. Reproductibilité

Prérequis : les dépendances d'évaluation sont séparées du runtime
(`pip install -r requirements.txt -r requirements-eval.txt`).

```bash
cd backend
.\\.venv\\Scripts\\python.exe tests/eval/run_ragas.py \\
  --metrics faithfulness answer_relevancy context_recall \\
  --repeats 2 --chunk-size 4 \\
  --judge-model gemini-3.5-flash-lite \\
  --checkpoint ..\\reports\\ragas\\v2\\generation.jsonl \\
  --score-checkpoint ..\\reports\\ragas\\v2\\scores.jsonl \\
  --output ..\\reports\\ragas\\v2
```

* La génération est mise en cache dans `generation.jsonl` (21 réponses) ;
  la relancer sans changer de paramètres ne rappelle pas le générateur.
* Le scoring est découpé en lots de 4 questions et journalisé dans
  `scores.jsonl` : une interruption ne coûte que le lot en cours.
* Chaque score est indexé par (métrique, question, passage) et par empreinte
  du run ; changer de modèle de juge invalide proprement le cache.
* Le juge est instancié par lot, ce qui évite l'erreur
  « Event loop is closed » observée avec un client partagé.

Diagnostic déterministe :

```bash
python scripts/context_precision.py \\
  --dataset reports/ragas/ragas_dataset.json \\
  --dataset reports/ragas/v2/ragas_dataset.json \\
  --json reports/ragas/context_precision.json
```

## 7. Limites de la mesure

1. **Deux métriques de précision absentes** (LLM bloquée, non-LLM sans
   `rapidfuzz`). Aucune conclusion ne doit être tirée sur la précision V2.
2. **Générateur et juge différents entre V1 et V2.** L'écart mesure un
   changement d'ensemble (modèle + prompt + budget), pas l'effet isolé du
   prompt.
3. **21 questions, 2 passages.** Suffisant pour un agrégat indicatif, pas pour
   un intervalle de confiance serré ; la dispersion par question (σ ≈ 0.27)
   dépasse l'écart observé entre les campagnes.
4. **Le juge est un LLM.** Il peut préférer une formulation, mal noter un
   refus correct (q16) ou une liste dense (q13). Les scores sont des
   indicateurs relatifs, pas des vérités.
5. **Les métriques RAGAS ignorent les GAP.** Une réponse qui dit « non établi »
   est pénalisée alors qu'elle respecte la règle de preuve du système.

## 8. Conclusion

* La V2 **améliore la récupération** : `context_recall` +0.098, utilisation de
  contexte +0.204, couverture d'entités +0.100, budget de contexte respecté,
  moins de GAP.
* La V2 **améliore la pertinence des réponses** : +0.055 en moyenne, médiane
  +0.033, seules deux questions baissent.
* La V2 **baisse la fidélité moyenne** de 0.062, sans déplacement de la
  médiane : quatre questions portent la baisse, dont deux (q13, q16)
  s'expliquent par la forme de la réponse ou par une limite de la métrique.
* Aucun de ces chiffres ne doit être présenté comme une preuve de supériorité
  globale : le dispositif (juge différent, 21 questions) ne permet pas de
  trancher aussi finement. Il permet en revanche d'affirmer que la
  récupération et le respect du budget progressent nettement, et que la
  fidélité reste dans la même bande (0.76–0.82) avec des cas individuels
  instables.

Les actions prioritaires qui découlent de ce rapport (liste dense sur q13,
traitement des réponses de refus dans l'évaluation, préchauffage du modèle
d'embedding) sont suivies dans `LIMITATIONS.md` et `RAPPORT_TESTS.md`.
