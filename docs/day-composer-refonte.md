# Refonte Day Composer — « la séance devient la journée réorganisée »

**Statut : EN PAUSE depuis le 2026-11-24.** Le programme actif (Hiver 2027) ne compte plus qu'une séance par jour, et Ma journée n'apparaît que les jours à deux séances (`DayComposerLoader.isDoubleSessionDay`, `TrainingOS/DayComposer/DayComposerLoader.swift:118`). On pourrait repasser à deux séances bientôt. Ce document permet de reprendre le chantier sans contexte.

---

## 1. Exigence produit

- **La séance devient la journée réorganisée.** Dès que Vince modifie sa journée dans Ma journée (ordre, créneau, mise de côté), ce qu'il exécute est cette journée-là. Le plan d'origine n'est plus exécuté.
- **On ne modifie la journée que dans Ma journée.** Ma journée est l'écran d'édition. Il ne sert plus à lancer la séance.
- **L'onglet Séance est le seul point de départ.** Journée réorganisée ou non, on démarre toujours depuis l'onglet Séance.

## 2. État

### Livré (sur `master`, poussé)

| Lot | Commits | Contenu |
|---|---|---|
| Mise de côté | `a4392346` (1a), `518905e0` (1b), `fbd47f96` (1c), `e01d3bb5` (1d), `989e0188` | Modèle, stockage v3, finalisation, interface de préparation et d'exécution. Pas de repli silencieux dans le store. Pas de durée totale quand toute la journée est mise de côté. |
| Durées | `d5d2d912` (3a), `c393b6b7`, `ec047325`, `98fcbcac`, `b221f69f` | `startedAt` (v3) écrit au lancement. Un échec d'écriture de `startedAt` ne bloque pas le lancement (la durée envoyée vaut alors nil). Durée estimée sans les bonus, avec « +~X min avec bonus » à côté. |
| Accès | `b4e400a5` (4a) | Carte Ma journée dans l'onglet Aujourd'hui (`DayComposerTodayEntry`, `TrainingOS/DayComposer/DayComposerView.swift:4`). |
| Étape 1 | `29308ba7` | Règle unique `DayComposerSnapshot.isComposed` (`DayComposerModels.swift:185`) : ordre différent de l'initial, OU exercice placé dans un autre créneau que le sien, OU au moins une mise de côté. `DayComposerStore.composition` (`DayComposerStore.swift:60-69`) renvoie `.original` / `.composed` / `.incompatible`. Un plan qui a changé donne un état explicite, jamais « originale ». **Aucun consommateur pour l'instant.** 7 tests. |

### Pas livré

- **Étapes 2 à 5 : rien de commencé.** Vérifié le 2026-11-24 : après `29308ba7`, seuls `6270cc0c` (repos et bonus de séance) et `ec047325` (durée des bonus) touchent `TrainingOS/DayComposer/`, aucun ne concerne le lancement ; aucun stash, arbre de travail propre.
- Aujourd'hui, **le lancement se fait encore dans Ma journée** (`DayComposerView.start()`, `DayComposerView.swift:270-295`). L'onglet Séance ne connaît pas `isComposed`.

## 3. Découpage restant (étapes 2 à 5)

Découpage validé par Vince. Règle : une étape = un build.

1. **Étape 2 — Sortir la séquence de lancement.** Aujourd'hui, `DayComposerView.start()` enchaîne `store.save` → `store.recordLaunch` → `DayComposerLoader.loadExecution` → contrôles de contexte (date, empreinte du plan, noms Matin/Soir) → `DayComposerExecutionCoordinator.make` → barrière de stabilisation → coordinateur de fin. Il faut en faire une fonction partagée hors de la vue, appelable depuis l'onglet Séance. Le comportement ne change pas et l'interface reste identique. C'est ici que **`recordLaunch` se déplace** (voir risques).
2. **Étape 3 — Verrou d'exclusivité. DOIT précéder l'étape 4.** Si `isComposed`, la Séance normale Matin et Soir ne se monte plus nulle part : onglet Séance, Séance 2 sur l'accueil, lien profond `seance`. À la place, un message renvoie vers la journée réorganisée. Le verrou refuse fort, il ne bascule jamais en silence d'un flux à l'autre (risque 1).
3. **Étape 4 — L'onglet Séance présente la journée réorganisée.** En-tête « Journée réorganisée · Modifier ». Démarrage par la fonction partagée de l'étape 2, avec `recordLaunch`. Reprise automatique après relance de l'app (risque 2). La carte unique « Ta journée réorganisée » sur l'accueil (décision 1) fait partie de cette étape.
4. **Étape 5 — « Ma journée » sert seulement à éditer.** Plus de bouton « Commencer ». Il est remplacé par « Ta journée est prête, elle t'attend dans l'onglet Séance ». Ma journée garde la réorganisation, la mise de côté et Restaurer.

## 4. Les 5 décisions validées

1. **Une seule carte sur l'accueil, avec un lien profond** vers l'onglet Séance. Pas deux points d'entrée.
2. **Matin terminé → on affiche la journée, la partie faite est repliée.** On ne revient pas au flux normal du soir.
3. **`pushedToEvening` est conservé mais inaccessible quand `isComposed`.** Les déplacements serveur (`/api/move_planned_exercise`, `session_plan_overrides`) restent valides pour les journées non réorganisées. Une journée réorganisée ne les propose plus : il n'existe pas deux mécanismes actifs en même temps.
4. **Le snapshot passe par une fonction partagée, sans état partagé.** L'onglet Séance et Ma journée recalculent chacun le snapshot avec la même fonction pure. Pas de singleton ni d'objet observable commun.
5. **Une journée qu'on ne peut pas démarrer affiche sa raison et propose Restaurer.** Jamais de bouton muet, jamais de retour silencieux au plan d'origine.

## 5. Risques identifiés

1. **La saisie dans la Séance normale peut invalider une journée lancée.** Un log du flux normal fait le jour d'une journée réorganisée et lancée rend l'exécution incohérente : sources verrouillées, empreinte du plan, finalisation. → **Verrou d'exclusivité = étape 3, AVANT l'étape 4** (§3).
2. **La reprise après relance de l'app est à reconstruire.** Aujourd'hui, l'état d'exécution (`launch`) vit dans la vue Ma journée. Une fois le départ déplacé dans l'onglet Séance, il faut pouvoir reprendre une journée lancée après un arrêt de l'app, à partir de l'état persistant (store v3 + `startedAt` + logs serveur), sans relancer ni écraser `startedAt`.
3. **`recordLaunch` est à déplacer.** Il est appelé dans `DayComposerView.start()` (`DayComposerView.swift:280`) et réécrit `startedAt` à chaque lancement tant que les sources ne sont pas verrouillées (`DayComposerStore.sourcesLocked`, `DayComposerStore.swift:167`). Il doit suivre la séquence de lancement (étape 2). Sinon, un départ depuis l'onglet Séance n'aura pas de `startedAt`, et la durée réelle vaudra nil.

## 6. Carnet (hors refonte, à ne pas mélanger)

- **Le chronomètre du flux normal démarre tard.** Sans appui sur la bannière « Commencer la séance », il démarre à la fin de la 1re série (`WorkoutActiveView.swift` ~967-972, `onSetChange` idx > 0). L'échauffement et la 1re série ne sont pas comptés. **Ouvert.**
- **La réouverture remettait le départ à « maintenant ».** Signalé le 2026-11-17. Un correctif existe dans `42104f86` (2026-11-22) : une séance démarrée sans chrono envoie `duration_min` nil, et `startedAt` n'est jamais persisté tant qu'il est inconnu. **À revérifier en conditions réelles avant de le considérer fermé.**
- **Deux déplacements Matin→Soir coexistent, à unifier.** (a) Côté serveur : `session_plan_overrides` via `/api/move_planned_exercise` (`api/routes/workout_schedule.py:586`), visible dans `dashboard.pushed_to_evening`. (b) Côté local : la réaffectation de créneau dans Ma journée (store, `DayComposerSourceReassignmentTests`). La décision 3 évite qu'ils se télescopent, mais deux modèles subsistent.

## 7. Pour reprendre

1. Vérifier que le programme actif est revenu à deux séances par jour (sinon Ma journée n'apparaît pas).
2. Dans l'ordre : étape 2 (aucun changement visible), étape 3 (verrou), étape 4, étape 5.
3. Tests de référence : `DayComposerSourceReassignmentTests` (isComposed), `DayComposerTests` (recordLaunch, l. ~1790), `DayComposerEligibilityTests`.
