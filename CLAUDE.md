# TrainingOS — Instructions Claude Code

App iOS de transformation physique/mentale. **Vince est seul dev ET seul utilisateur.**
Stack : Swift (iOS natif) + Python API (Vercel) + Supabase.

---

## RÈGLES ABSOLUES (non négociables)

1. **Diagnostic AVANT fix.** Détective d'abord, chirurgien ensuite. Théorie → preuve (fichier:ligne) → fix. Jamais de fix sur une belle théorie non prouvée.
2. **Vince valide AVANT que le code soit touché.** Tu proposes, Vince approuve, puis tu implémentes. Jamais l'inverse.
3. **Tu ne lances JAMAIS de build sur appareil ni de build pendant que Xcode installe.** xcodebuild test sur simulateur : autorisé uniquement selon la section Tests iOS.
4. **Zéro modification aux données historiques.** Absolu, sans exception.
5. **Fix chirurgical** — touche uniquement ce qui est nécessaire.
6. **Soumets chaque diff avant merge.**
7. **Un changement à la fois = un build.** Jamais N modifications en un diff indiagnosticable.
8. **Suppression : hard sur `exercise_logs`, soft (`deleted_at`) sur `exercises`.** Pas de colonne `is_deleted` (n'existe pas). Détail complet : `docs/CONVENTIONS.md` §4.

## PRINCIPES ARCHITECTURAUX

- Une seule source de vérité par type de donnée. Voir `docs/CONVENTIONS.md`.
- Pas de fallback silencieux. Pas de double mécanisme. Échouer fort (throw) si une précondition manque.
- Preuve (fichier + ligne) exigée avant toute décision.
- Débrancher les consommateurs AVANT de supprimer ce qu'ils consomment.
- Vérifier qu'un nouveau retour (None/erreur) est géré en aval.
- Anti-over-engineering : distinguer le PROBABLE du THÉORIQUE. Ne pas sur-investir dans l'improbable.
- Distinguer une ERREUR (bug à corriger) d'un CHOIX DE MODÉLISATION (Vince juge).
- **RLS Supabase** : toute nouvelle table doit inclure `ENABLE ROW LEVEL SECURITY` + policy `service_role_all` seulement, aucun accès anon (décision migration 114 : seul le serveur Flask accède à Supabase, avec la clé service_role). Sans policy, PostgREST retourne `[]` silencieusement (pas d'erreur). Vérifier après création : `SELECT tablename, policyname FROM pg_policies WHERE tablename = '<t>';`
- **Structure vs terrain (iOS mutations)** : mutations de STRUCTURE (programme, schedules matin/soir, création programme, budget) = **POST direct + throw**, jamais `offlinePost`. Un replay silencieux de structure = fantômes (précédent budget, précédent `create_seance` qui a nécessité l'idempotence backend `954fcd3`). Logs de TERRAIN (exercice, séance, recovery) = `offlinePost` toléré (gym hors-ligne légitime, replay idempotent via garde-fous serveur). Helper de référence : `postProgrammeDirect` dans `Services/APIService+Workout.swift`.
- **Anti-fantôme backend** : un endpoint ne retourne JAMAIS une valeur plausible inventée quand les données sources sont absentes ou en erreur. L'absence est un état explicite du payload (champ `null` + `reason`, ou `insufficient_data: true`). Troisième occurrence corrigée juillet 2026 : `readiness {score:65}` (readiness.py:846-855), `mesocycle_status` calendaire (analytics_load.py:353-354), `overtraining_risk` low fantôme (analytics_load.py:260-270). Sur exception : `logger.warning` + retour explicite, jamais `pass` silencieux qui retombe sur un calcul inventé.

## FORMAT DE TRAVAIL

Deux phases distinctes, jamais combinées :
1. **Audit/diagnostic** (read-only) : lire les fichiers pertinents, identifier le problème avec fichier:ligne comme preuve, rapport écrit pour approbation.
2. **Implémentation** : uniquement après validation explicite de Vince.

Langue : français. Terminologie domaine en français (séance, programme, exercice, poids, reps).

**Rapport de fin de tâche** (obligatoire) :
- **Modifié** : fichiers + nature du changement
- **Vérifié** : ce qui a été lu/contrôlé, et comment
- **Exécuté** : commandes/tests lancés + résultat observé (sortie citée)
- **Non vérifié** : build (Vince), tests non lancés, chemins non couverts
- **Incertitudes / régressions possibles**

Jamais « build OK », « tests passent » ou « vérifié » sans sortie observée dans la session.

---

## COMMANDES

- Build sur appareil : Vince, dans Xcode. Tu lances seulement xcodebuild test sur simulateur, selon la section Tests iOS.
- API base : `https://training-os-rho.vercel.app`

## Tests iOS — quand lancer quoi
- Par défaut, avant un push iOS : build + tests ciblés (les fichiers de test qui couvrent les fichiers modifiés, + ThemeGalleryTests si l'UI change). Pas de suite complète.
- Suite complète : une seule fois en fin de chantier, ou sur demande explicite de Vince. Entre les lots : build + tests ciblés + galerie.
- Les commits serveur seuls (api/) : pytest uniquement.
- Une seule suite xcodebuild à la fois sur la machine (pgrep -x xcodebuild). Supprimer ses DerivedData et .xcresult après lecture. Avant une suite complète : df -h /System/Volumes/Data, < 15 Go = arrêt.
- Le rapport dit quelle règle a déclenché (ou non) la suite complète.
- Tests iOS toujours dans un worktree du commit à pousser, jamais dans l'arbre principal partagé.

## Git — rebase autorisé
- Avant un push : `git fetch` puis `git rebase origin/master` de MES commits locaux non poussés, autorisé sans demander.
- Conflit de rebase sur un fichier que je n'ai pas touché → `git rebase --abort`, arrêt, rapport.
- Jamais réécrire un commit déjà poussé, jamais `push --force`.

---

## Push

- Rebaser SES PROPRES commits non poussés sur origin/master est autorisé sans demander (git fetch + rebase), si le rebase est sans conflit ; conflit = arrêt et rapport.

---

## DOC DE RÉFÉRENCE (lire à la demande, pas chargée par défaut)

- **Conventions de données** (sources de vérité, unités lbs, e1RM, delete strategy hard/soft) → `docs/CONVENTIONS.md`
- **Système de thèmes** (thèmes, tokens, fonds de mood fixes) → `docs/THEMING.md`
- **Architecture** (coach briefing, dashboard, couches) → `docs/ARCHITECTURE.md`
- **Pièges connus** (AlarmKit inventé, withTaskGroup iOS 26, timezone MTL) → `tasks/lessons.md`
- **Décisions** (ADRs) → `docs/DECISIONS.md`

Pour toute question sur une convention de données, un calcul (e1RM, ACWR, streak, readiness), une unité, ou un thème : **consulter la doc de référence ci-dessus AVANT d'agir**, ne pas deviner.

---

## COMPOSANTS UI — RÈGLES FORWARD

- Nouveau row label/valeur → `StatRow` (`Views/Components/StatRow.swift`)
- Nouveau CTA (bouton plein) → `PrimaryButton`
- Patterns inline existants (StatRow dispersés, 3 boutons SessionSupportViews×2 + HistoriqueView) : **NE PAS refactorer de façon proactive**. Migration opportuniste UNIQUEMENT si on touche déjà le fichier pour une autre raison — jamais un commit dédié "migrer vers le composant".

---

## SOUS-AGENTS

Pour toute EXPLORATION large (cartographier des références, auditer du code mort, tracer des dépendances) : déléguer à un sous-agent pour garder le contexte principal propre. Voir l'agent `detective` (read-only).
L'implémentation reste TOUJOURS dans la session principale, sous validation de Vince — jamais déléguée à un agent autonome.
La consigne globale Ruflo (`~/.claude/CLAUDE.md` : ruflo MCP, swarm_init, agent_spawn pour les tâches multi-fichiers) ne s'applique pas à TrainingOS : les règles de ce fichier priment.

## PLUGINS — QUAND LES UTILISER

Disponibilité ≠ autorisation. Les RÈGLES ABSOLUES priment sur tout workflow de plugin, y compris quand un outil est invoqué indirectement (via un plugin, un skill ou un sous-agent).

- **`/feature-dev:feature-dev`** : feature significative (plusieurs couches, choix d'architecture). Pas pour un bug fix ou un changement mono-fichier (6-9 sous-agents). Phase 5 : découper en diffs séparés, un build chacun (règle 7). Phase 6 : findings proposés, pas appliqués.
- **Revue** : diff non commité → `/code-review` (diff local, pas de PR supposée). PR GitHub → `/code-review:code-review <PR>`. `--comment` / `--fix` uniquement sur demande explicite (publie sur GitHub / modifie le code).
- **Simplification** (`code-simplifier`, `/simplify`) : modifient le code directement → uniquement sur demande explicite, périmètre = fichiers du diff en cours, sortie = diff soumis avant application. Ignorer ses standards JS/React ; seules les conventions TrainingOS s'appliquent. Jamais de fichier hors périmètre.
- **Swift LSP** (outil `LSP`) : définitions, références, call hierarchy Swift. Voir hiérarchie graphify ci-dessous.
- **Xcode MCP** : lecture libre (XcodeRead/Grep/LS/Glob, ListSchemes/Targets/TestPlans, GetTestList, GetBuildLog, XcodeRefreshCodeIssuesInFile). **Interdits sans demande explicite de Vince** : BuildProject, RunProject, RunAllTests, RunSomeTests, RunCodeSnippet, RenderPreview, DeviceInteraction*, et tout outil qui écrit (XcodeWrite/Update/RM/MV/MakeDir, UpdateTargetBuildSetting, UpdateFileCompilerFlags, AddEntitlement, AddInfoPlist, StringCatalogEdit, XcodeNewTarget).
- **Vercel CLI** : uniquement `vercel logs` et `vercel ls`. Aucun déploiement, aucune autre commande, sans go explicite de Vince. (Incident 2026-11-17 : `vercel api …`, inconnu de la CLI 50.39, interprété comme un déploiement du dossier `api` ; tué au timeout, aucun déploiement créé.)
- **Skills Ruflo génériques** (`verification-quality`, `pair-programming`, `sparc-methodology`, swarm/hive-mind) : non adaptés (auto-rollback, auto-commit, délégation de l'implémentation) → ne pas invoquer sur TrainingOS.
- **UI/UX** : toute tâche qui change ce que Vince voit ou touche (écran, layout, nav, typo, couleur, accessibilité, Watch) ou demande de critique UI → skill `trainingos-ui-design` (`.claude/skills/`). Problème visuel significatif croisé en cours de tâche → le signaler (1–3 lignes), sans corriger. Évolution majeure du design system = approbation de Vince. Le skill n'élargit aucun droit : les RÈGLES ABSOLUES et les limites Xcode MCP ci-dessus priment.
- **`frontend-design`** : inspiration esthétique uniquement pour SwiftUI, jamais source de conventions techniques Web. `design:design-critique` / `design:accessibility-review` : doublons génériques, préférer `trainingos-ui-design`.

## COMPACTION

Lors de la compaction, préserver toujours : la liste complète des fichiers modifiés, les décisions validées par Vince non encore implémentées, et les diagnostics en attente d'approbation.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- Après modification de code, `graphify update .` (AST-only, sans coût API) — **au moment du commit uniquement**, voir « Prévention » ci-dessous.
- **Hiérarchie d'exploration (RÈGLE)** : Pour toute question de STRUCTURE — qui appelle quoi, dépendances, définitions, navigation, "où vit X", "qui consomme Y" — consulter le graphe EN PREMIER (`graphify query` pour une question ciblée, `GRAPH_REPORT.md` pour la vue large). NE PAS lancer grep/glob pour ces questions structurelles. Grep est réservé au CONTENU TEXTUEL que le graphe n'indexe pas : strings littérales, valeurs hardcodées (ex : 1.0324), commentaires, SQL, texte dans les données. Si une exploration structurelle commence par grep alors que le graphe pouvait répondre, c'est une erreur de méthode. **Exceptions Python/api/ et Swift cross-fichier ci-dessous.**
- **Python `api/` — graphify ne résout PAS les imports sys.path (RÈGLE)** : les modules `api/*.py` s'importent en style plat (`from db_exercises import get_exercise_id`, pas `from api.db_exercises import ...`) car Vercel exécute avec `api/` sur `sys.path`. Le parseur graphify scanne depuis la racine du repo et **ne crée aucun edge `calls` cross-fichier pour ces imports**. Preuve : `graphify affected "get_exercise_id"` retourne 1 caller (intra-fichier) ; grep retourne 11 sites sur 3 fichiers (`db_sessions.py`, `db_exercises.py`, `routes/workout_exercises.py`). Donc pour toute question **"qui appelle / qui consomme / dépendances / affected" portant sur du Python dans `api/`** : **grep est la source de vérité, graphify ne compte pas comme preuve**. graphify reste OK pour : définitions et structure intra-fichier. **Swift : défaut constaté sur un seul symbole** (2026-11-15) : `graphify affected "StatRow"` → 0 nœud ; grep par mot entier → 1 usage confirmé (`Views/XP/XPView.swift:230`). `ExerciseStatRow` (`Views/Stats/StatsView+Tabs.swift:648`) est un type distinct, à ne PAS compter comme référence à `StatRow` (erreur initiale due à un grep `StatRow(` sans borne de mot). Non généralisé au-delà de ce cas, mais un 0 de graphify ne prouve pas l'absence de consommateurs Swift. Références cross-fichier Swift : vérifier par recherche à borne de mot (`grep -rnw`, `XcodeGrep` avec `\bSymbole\b`). SourceKit-LSP sans contexte de build projet (pas de `buildServer.json`, ne lit pas `.xcodeproj`) ne fournit PAS de références cross-fichier exhaustives (`findReferences StatRow` → 0) et produit de fausses erreurs (extensions `Color`/`Font` non résolues) — fiable uniquement en intra-fichier. Hiérarchie : (1) graphify pour s'orienter, (2) outil `LSP` (swift-lsp) pour définitions/symboles intra-fichier — s'il répond « No LSP server », le dire et passer au grep, (3) grep à borne de mot pour les références cross-fichier, (4) la preuve finale reste le code source lu. Aucun outil n'est réputé complet sans vérification. Ne PAS refactorer les imports vers `api.` pour plaire à l'outil (risque prod).
- **Warning graphify « -N nodes » (RÈGLE)** : ne PAS lancer `--force` sans avoir compté le delta ligne par ligne. Méthode : `python3 -c "import json; g=json.load(open('graphify-out/graph.json')); print([n['label'] for n in g['nodes'] if n.get('source_file')=='<file>'])"` pour lister les nœuds par fichier touché du commit, comparer aux symboles réellement supprimés/renommés dans les edits. `--force` UNIQUEMENT si delta expliqué. Cause fréquente : edits successifs entre deux updates — le warning ne trace pas les mtimes intermédiaires.
- **« 2 fewer nodes » post-fix nutrition (TODO — non résolu)** : incident 2026-09-03 après ajout d'une ligne d'export dans `api/db.py` — `graphify update` a refusé d'écraser en rapportant 2 nodes en moins alors qu'on ajoutait du code. Non reproductible aujourd'hui (état non préservé), cause non prouvée, PAS marqué résolu. À la prochaine récidive, capturer immédiatement AVANT tout `--force` : (a) stderr exact du refus, (b) `git diff` du fichier édité entre les deux runs, (c) `manifest.json` avant/après. Sans ces 3 pièces l'incident restera indiagnosticable.
- **Prévention** : lancer `graphify update` UNIQUEMENT au moment du commit, jamais en milieu de session — un update intermédiaire crée un snapshot que les edits suivants invalident, source du faux warning. La règle de lecture ci-dessus soigne le symptôme, celle-ci évite la cause.
