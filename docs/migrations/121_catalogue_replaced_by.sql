-- 121 — Catalogue C1 : replaced_by + nettoyage des données du catalogue.
--
-- EXÉCUTÉE PAR VINCE le 2026-12-07 (SQL editor), telle qu'écrite ici. Aucune donnée historique touchée : exercise_logs,
-- workout_sessions, session_plan_overrides, exercise_prs, goals intacts. Seules les lignes
-- de STRUCTURE program_block_exercises sont rattachées à l'exercice gardé (section 8).
-- Pas de dollar-quoting, pas de CREATE INDEX. Pas de nouvelle table → RLS inchangée.
-- Badges (load_profile) : PAS ici — déduction serveur en C2 après validation de la liste.

BEGIN;

-- (1) replaced_by : un exercice ARCHIVÉ pointe vers l'actif qui le remplace.
--     Fiche / progression / e1RM / plateau liront ses logs avec ceux de l'actif (C3).
ALTER TABLE public.exercises
  ADD COLUMN IF NOT EXISTS replaced_by UUID REFERENCES public.exercises(id) ON DELETE SET NULL;
ALTER TABLE public.exercises
  ADD CONSTRAINT exercises_replaced_by_archived_check
  CHECK (replaced_by IS NULL OR (deleted_at IS NOT NULL AND replaced_by <> id));

-- (2) Les 4 valeurs non canoniques (alias de exercise_taxonomy_data.muscle_aliases).
--     Chest press : Pectoral moyen (choix de Vince : presse plate), pas l'alias claviculaire.
UPDATE public.exercises SET muscle_specific = 'Pectoral moyen'
 WHERE name = 'Chest press' AND muscle_specific = 'Pectoral majeur — chef claviculaire';
UPDATE public.exercises SET secondary_muscles = array_replace(secondary_muscles, 'Pectoral majeur — chef costal', 'Pectoral inférieur')
 WHERE name = 'Dumbbell Pull Over';
UPDATE public.exercises SET secondary_muscles = array_replace(array_replace(secondary_muscles,
       'Trapèze — chef inférieur', 'Trapèze inférieur'), 'Trapèze — chef moyen', 'Trapèze moyen')
 WHERE name = 'Wide-Grip Cable Row';

-- (3) Secondaires des 12 composés (proposition ; une ligne par exercice, retire celles que tu refuses).
--     Tuile de volume de chaque valeur vérifiée (analytics_adapter) : aucune tuile brute créée.
UPDATE public.exercises SET secondary_muscles = ARRAY['Ischio-jambiers']                          WHERE name = 'Barbell Glute Bridge'           AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Quadriceps','Deltoïde antérieur']          WHERE name = 'Burpee'                         AND deleted_at IS NULL; -- classement Pectoraux/core/cardio incohérent : à revoir en C2
UPDATE public.exercises SET secondary_muscles = ARRAY['Grand rond','Triceps — longue portion']    WHERE name = 'Cable Pull Over'                AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Pectoral inférieur','Deltoïde antérieur']  WHERE name = 'Dips'                           AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Trapèze supérieur','Obliques']             WHERE name = 'Farmer''s Carry'                AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Grand fessier']                            WHERE name = 'Goblet Squat'                   AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Grand fessier']                            WHERE name = 'Medicine Ball Rotational Throw' AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Triceps','Deltoïde médial']                WHERE name = 'Overhead Press'                 AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Triceps','Deltoïde antérieur']             WHERE name = 'Push-Up'                        AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Grand fessier','Ischio-jambiers','Trapèze supérieur'] WHERE name = 'Rack Pull'           AND deleted_at IS NULL;
UPDATE public.exercises SET secondary_muscles = ARRAY['Biceps','Rhomboïdes']                      WHERE name = 'Single-Arm Cable Row'           AND deleted_at IS NULL;
-- Single-Arm Triceps Extension : PAS de secondaire (isolation ; seul son badge HYPER est faux → C2).

-- (4) Soléaire / Tibial antérieur → Mollets.
--     RECOMMANDÉ : en code (C2), 2 alias dans utils._MUSCLE_ALIASES (« soléaire », « tibial
--     antérieur » → calves) : le détail anatomique reste en base. La variante données ci-dessous
--     efface ce détail (muscle_specific vide → le groupe Mollets compte). Décommente si tu la préfères.
-- UPDATE public.exercises SET muscle_specific = NULL WHERE name IN ('Seated Calf Raise', 'Tibialis Raises') AND deleted_at IS NULL;

-- (5) Système cardiovasculaire hors volume : muscle_specific vidé → muscle principal = groupe
--     « Autre », déjà exclu du volume (analytics_adapter._EXCLUDED_FROM_VOLUME).
UPDATE public.exercises SET muscle_specific = NULL
 WHERE muscle_specific = 'Système cardiovasculaire' AND name IN ('Zone-2 (vélo/rameur)', 'Intervalles (VO2)');

-- (6) Dumbbell Pull Over : haltère (pas machine), tirage vertical (extension d'épaule), pas poussée.
UPDATE public.exercises
   SET weight_type = 'dumbbell', type = 'dumbbell', movement_pattern = 'pull_vertical',
       category = 'pull', pattern = 'pull'
 WHERE name = 'Dumbbell Pull Over' AND deleted_at IS NULL;

-- (7) Équipement en français : NON APPLIQUÉ ICI, volontairement.
--     equipment[] est un des deux champs à retirer (weight_type survit). Traduire ses valeurs
--     exige aussi la taxonomie (EQUIPMENT) + le Swift généré, sinon validate_catalogue les rejette
--     et les puces du formulaire ne se cochent plus. Les libellés FR de weight_type sont
--     d'affichage (taxonomie, C2/C4), pas des données.

-- (8) Les 6 archivés renommés → leur remplaçant actif (leurs 42 logs redeviennent lisibles en C3).
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Lateral Raises (un bras)' AND a.deleted_at IS NOT NULL AND k.name = 'Unilateral lateral raises' AND k.deleted_at IS NULL;
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Rear Delt Fly'            AND a.deleted_at IS NOT NULL AND k.name = 'Dumbbell Rear Delt Flys'   AND k.deleted_at IS NULL;
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Cable Seated Row'         AND a.deleted_at IS NOT NULL AND k.name = 'Seated Cable Row'          AND k.deleted_at IS NULL;
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Cable Crunch'             AND a.deleted_at IS NOT NULL AND k.name = 'Weighted Crunch'           AND k.deleted_at IS NULL;
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Lateral Raise'            AND a.deleted_at IS NOT NULL AND k.name = 'Dumbbell Lateral Raise'    AND k.deleted_at IS NULL;
UPDATE public.exercises a SET replaced_by = k.id FROM public.exercises k WHERE a.name = 'Barbell Bent Over Row'    AND a.deleted_at IS NOT NULL AND k.name = 'Barbell Row'               AND k.deleted_at IS NULL;

-- (9) Doublons — UNE LIGNE PAR PAIRE (archivé → gardé). Retire les lignes refusées.
--     Chaque ligne : (a) rattache les lignes de programme de l'archivé au gardé (UNIQUE(block_id,
--     exercise_id) fait échouer la transaction si une séance contenait déjà les deux) ;
--     (b) soft-delete + replaced_by. Gardé = le plus loggé / présent dans Hiver 2027.
--     Aucun override futur ne vise ces exercices (vérifié 2026-12-07).
--  RDL : Barbell Romanian Deadlift (5 logs) → Romanian Deadlift (19, Hiver 2027/Legs A)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Barbell Romanian Deadlift' AND k.name = 'Romanian Deadlift' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Barbell Romanian Deadlift' AND k.name = 'Romanian Deadlift' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Hammer : Dumbbell Hammer Curl (10, GymProgramme v4/Mardi AM) → Hammer Curl (11, Hiver 2027/Pull A)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Dumbbell Hammer Curl' AND k.name = 'Hammer Curl' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Dumbbell Hammer Curl' AND k.name = 'Hammer Curl' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Mollets : Calf Raise (1) → Standing Calf Raise (14, Hiver 2027/Legs A)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Calf Raise' AND k.name = 'Standing Calf Raise' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Calf Raise' AND k.name = 'Standing Calf Raise' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Face pull : Rear delts Face Pull (4, GymProgramme v4/Mardi PM) → Face Pull (31, Hiver 2027/Pull A)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Rear delts Face Pull' AND k.name = 'Face Pull' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Rear delts Face Pull' AND k.name = 'Face Pull' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  DB bench : DB Bench Press (7) → Flat DB Press (14)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'DB Bench Press' AND k.name = 'Flat DB Press' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'DB Bench Press' AND k.name = 'Flat DB Press' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Skull crusher : Barbell Lying Triceps Extension Skull Crusher (7, barre EZ) → Skull Crusher (EZ) (2, chefs du triceps renseignés)
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Barbell Lying Triceps Extension Skull Crusher' AND k.name = 'Skull Crusher (EZ)' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Barbell Lying Triceps Extension Skull Crusher' AND k.name = 'Skull Crusher (EZ)' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Leg curl : « Leg Curl » (12, GymProgramme v4) → Lying Leg Curl (8, Hiver 2027/Legs A) — choix de Vince.
UPDATE public.program_block_exercises p SET exercise_id = k.id FROM public.exercises d, public.exercises k WHERE p.exercise_id = d.id AND d.name = 'Leg Curl' AND k.name = 'Lying Leg Curl' AND d.deleted_at IS NULL AND k.deleted_at IS NULL; UPDATE public.exercises d SET deleted_at = now(), replaced_by = k.id FROM public.exercises k WHERE d.name = 'Leg Curl' AND k.name = 'Lying Leg Curl' AND d.deleted_at IS NULL AND k.deleted_at IS NULL;
--  Non proposés (mouvements distincts) : Single-Arm Triceps Extension / Cross-Body, Bench / Pause Bench,
--  Lat Pulldown / Neutral-Grip / Single-Arm, Overhead Press / Single Arm DB OHP, Barbell Curl / Preacher.

COMMIT;

-- Vérification après exécution (lecture seule) :
-- SELECT a.name AS archive, k.name AS remplace_par FROM public.exercises a JOIN public.exercises k ON k.id = a.replaced_by ORDER BY 1;
-- SELECT name, muscle_specific, secondary_muscles FROM public.exercises WHERE deleted_at IS NULL AND (muscle_specific LIKE '% — chef %' OR EXISTS (SELECT 1 FROM unnest(secondary_muscles) m WHERE m LIKE '% — chef %'));
