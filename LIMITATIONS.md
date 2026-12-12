# LIMITATIONS — CyberGraph AI

Ce document liste les limites **mesurées** du livrable, avec la valeur observée
et la conséquence concrète pour l'utilisateur. Il ne s'agit pas d'une liste de
souhaits : chaque point a été constaté sur le graphe, les tests ou les rapports
de cette session.

Dernière vérification : snapshot Neo4j du **2026-12-08** (ingestion 20:13 → 20:36 UTC).

## 1. Couverture des données

### 1.1 NVD partiel — la limite principale

| Mesure | Valeur constatée |
| --- | --- |
| Nœuds `CVE` | 1 843 |
| CVE « stubs » KEV (pas de description ni de CWE) | 1 808 |
| CVE avec enregistrement NVD complet | 35 |
| Arêtes `HAS_WEAKNESS` | 44 |
| CVE avec score EPSS | 1 842 |
| CVE avec score CVSS | 34 |

L'ingestion NVD a été faite sans clé API, avec le mot-clé `log4j`, et le
catalogue KEV a créé les autres CVE sous forme de nœuds d'identité seulement.
Conséquence : pour une CVE hors échantillon, le système connaît l'identifiant,
la date de publication, KEV/EPSS, mais **pas** la description, ni les CWE, donc
ni CAPEC, ni technique, ni mitigation. Le chat répond alors avec des lignes
`GAP` explicites au lieu d'inventer la chaîne.

### 1.2 Écart CAPEC réel

CWE-502 → CAPEC-586 existe, mais CAPEC-586 n'a **aucune** arête `MAPS_TO` dans
CAPEC 3.9. Le chemin CWE → CAPEC → Technique s'arrête donc là, et l'API renvoie
« aucun chemin vérifié » + GAP. Ce n'est pas un bug du traversal : c'est une
absence dans la source officielle.

### 1.3 Attribution

Le schéma ne contient **aucune** arête `Group` → `CVE`. Une technique partagée
entre un groupe et une CVE est une hypothèse dérivée, pas une attribution. Les
questions d'attribution (q21 du benchmark) sont traitées par une règle
déterministe qui refuse de conclure ; c'est volontaire et testé.

### 1.4 Nœuds orphelins

| Label | Orphelins | Total |
| --- | ---: | ---: |
| `CVE` | 1 810 | 1 843 |
| `CWE` | 645 | 984 |
| `CAPEC` | 132 | 615 |
| `Technique` | 26 | 706 |
| `Group` | 4 | 178 |
| `Mitigation` | 0 | 44 |
| `Package` | 0 | 13 |

Ces nœuds n'ont aucune relation dans ce snapshot. Ils restent utiles à la
recherche par identifiant et à la fiche d'entité, mais ne peuvent pas produire
de chemin. Le graphe n'est pas complété par des arêtes inventées.

### 1.5 Périmètre ATT&CK et OSV

* ATT&CK **Enterprise uniquement** (706 techniques, 44 mitigations, 178
  groupes) : les matrices ICS et Mobile ne sont pas ingérées.
* OSV : 30 CVE interrogées → 13 paquets Maven et 35 arêtes `AFFECTS`. Ce n'est
  pas un inventaire de dépendances complet.

## 2. Qualité de la génération

* Le générateur est un modèle « flash » (Gemini) ou un petit modèle local
  (Ollama). Les réponses restent parfois maladroites ; la fidélité aux preuves
  est mesurée par RAGAS (voir `RAPPORT_RAGAS_V2.md`) et n'est pas de 1,0.
* La latence de génération est très variable : sur les 21 questions du
  benchmark V2, la médiane est de **2,4 s** et le maximum de **51,3 s**
  (retries). Avec un modèle local sur CPU, comptez plusieurs minutes.
* Une réponse (q01) a nommé deux identifiants absents des preuves
  (`CWE-78`, `CWE-79`) : le validateur l'annonce dans `warnings`, aucune
  citation n'est créée pour eux, mais le texte les mentionne quand même.
* q21 (piège d'attribution) est répondue en 0 ms de génération : la règle
  déterministe tranche avant l'appel au modèle, ce qui explique aussi sa
  fidélité basse — le refus n'est pas « étayé » par les contextes.
* Le validateur de citations signale les phrases non étayées, mais il ne
  réécrit pas la prose : une réponse peut contenir une phrase prudente et une
  phrase trop affirmative, toutes deux visibles.

## 3. Limites de la mesure RAGAS

* `LLMContextPrecisionWithReference` **n'a pas pu être calculée** : elle
  bloque sur cet hôte (aucun résultat après plus de 5 minutes sur une seule
  question, deux essais). En V1 elle ne couvrait que 7 questions sur 21.
* La variante déterministe (`NonLLMContextPrecisionWithReference`) exige
  `rapidfuzz`, absent de l'environnement virtuel, et PyPI n'est pas joignable
  depuis cette machine. Aucune valeur de précision V2 n'est donc publiée ;
  `scripts/context_precision.py` fournit à la place un diagnostic maison
  (utilisation de contexte, couverture d'entités) sur 21/21 questions.
* Le juge est un LLM (`gemini-3.5-flash-lite`), distinct du générateur
  (`gemini-3.1-flash-lite`), mais un juge LLM reste un instrument bruité :
  ±0,05 sur `faithfulness` est dans le bruit. La dispersion entre passages
  (0.0007 à 0.0203) ne mesure que la stabilité du juge, pas son biais.
* Générer et juger avec deux modèles différents empêche d'attribuer l'écart
  V1 → V2 au seul prompt : remplacer le générateur et séparer le juge sont
  deux changements simultanés.
* Les questions de garde-fou (sécurité, hors périmètre, injection) sont exclues
  du score : elles n'ont pas de contexte à juger. Elles sont vérifiées par des
  tests déterministes (pytest / Flutter), pas par RAGAS.

## 4. Limites d'environnement de cette session

* **Docker vérifié partiellement** : `docker compose up -d` a démarré Neo4j
  (healthy) et le backend, qui sert le même graphe de 4 384 nœuds. L'image
  backend n'a **pas** été reconstruite (`--build` non exécuté) ; le code
  courant est servi via le montage en lecture seule de `backend/app`.
* **Démarrage à froid** : le premier échange après un redémarrage du backend
  coûtait ~85 s (chargement du modèle d'embedding). Un préchauffage en tâche
  de fond a été ajouté : dans le conteneur, le modèle est prêt en 11,3 s et la
  première question répond en 5,0 s.
* **Mobile non exécuté sur appareil** : `flutter analyze` (0 problème) et
  `flutter test` (26 tests) passent, mais aucun émulateur Android ni téléphone
  n'était disponible pour un parcours UI complet.
* Les 3 tests pytest qui utilisent `tmp_path` échouaient sous un bac à sable
  en lecture seule (création de répertoire refusée sous `%TEMP%`) ; avec la
  politique de fichiers actuelle, les 77 tests passent. Détail dans
  `RAPPORT_TESTS.md`.
* **Non-déterminisme du classifieur** : la question « Which KEV CVEs with
  CWE-79 exist? » a produit deux réponses différentes selon l'exécution
  (« not established » avec 0 citation, puis une liste de CVE avec 1 citation).
  La température est 0,1 mais la sélection des graines de récupération peut
  varier ; les scénarios d'intégration vérifient donc la cohérence avec le
  graphe, pas une réponse unique.

## 5. Sécurité et exploitation

* Les clés (`APP_API_KEY`, `ADMIN_API_KEY`, `GEMINI_API_KEY`,
  `NEO4J_PASSWORD`) vivent dans `.env`, ignoré par Git. Aucune clé n'est
  présente dans le code ni dans les rapports.
* Neo4j et l'API sont liés à `127.0.0.1` dans `docker-compose.yml`. Pour une
  exposition réseau, placez HTTPS et une authentification en amont ; le
  `usesCleartextTraffic` Android est réservé au développement.
* Les réponses refusent les demandes d'exploitation offensive et les tentatives
  d'injection, mais ce sont des filtres déterministes sur des motifs : ils ne
  remplacent pas une revue humaine pour un usage en production.
* La limitation de débit par défaut (10/min chat, 60/min API) est en mémoire
  process : elle ne tient pas compte de plusieurs instances.

## 6. Fraîcheur et licences

* KEV, EPSS et NVD doivent être rafraîchis régulièrement
  (`--sources kev epss nvd-incremental`) ; les vocabulaires MITRE au rythme de
  leurs releases. Le snapshot publié date du 2026-12-08.
* NVD et KEV sont des données publiques du gouvernement américain ; EPSS exige
  une attribution FIRST ; les données MITRE sont soumises aux conditions MITRE ;
  chaque entrée OSV conserve la licence de sa source. Vérifiez avant toute
  redistribution.
