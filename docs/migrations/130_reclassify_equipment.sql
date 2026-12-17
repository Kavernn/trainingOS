-- 130 — Reclassement de l'équipement au catalogue (lot 1 « Types d'équipement »).
--
-- À EXÉCUTER PAR VINCE EN DERNIER : après 129a, le déploiement du serveur, 129b et
-- l'installation de l'app iOS du lot 1 (l'app installée doit connaître smith, plate_machine,
-- dumbbell_single). Liste vérifiée par Vince en base le 2026-12-17.
-- Catalogue seulement : AUCUN log modifié (exercise_logs garde son instantané weight_type).
-- Chaque UPDATE est gardé par le nom, l'ancien weight_type et deleted_at IS NULL : une ligne
-- déjà reclassée n'est pas réécrite ; un exercice chronométré (endurance, règle 067) n'est jamais touché.
-- `type` suit weight_type (ancien vocabulaire : cable_single → 'cable').

BEGIN;

UPDATE public.exercises SET weight_type = 'smith', type = 'smith'
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name IN ('Incline Smith Machine Press', 'Smith Bench Press')
   AND weight_type IS DISTINCT FROM 'smith';

UPDATE public.exercises SET weight_type = 'plate_machine', type = 'plate_machine'
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name IN ('Hack Squat', 'Leg Press')
   AND weight_type IS DISTINCT FROM 'plate_machine';

UPDATE public.exercises SET weight_type = 'plate_machine', type = 'plate_machine', bar_weight = 0
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name = 'T-Bar Row';

UPDATE public.exercises SET weight_type = 'cable_double', type = 'cable_double'
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name IN (
   'Single-Arm Cable Row', 'Single-Arm Cable Triceps Pushdown', 'Single-Arm Cross-Body Triceps Extension',
   'Single-Arm Triceps Extension', 'Unilateral lateral raises', 'Cable External Rotation',
   'Cable Woodchopper', 'Cable Lateral Raise', 'Pallof Press', 'Bayesian Biceps Curl')
   AND weight_type IS DISTINCT FROM 'cable_double';

UPDATE public.exercises SET weight_type = 'cable_single', type = 'cable'
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name = 'Wide-Grip Cable Row'
   AND weight_type IS DISTINCT FROM 'cable_single';

UPDATE public.exercises SET weight_type = 'dumbbell_single', type = 'dumbbell_single'
 WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name IN ('Goblet Squat', 'Dumbbell Pull Over')
   AND weight_type IS DISTINCT FROM 'dumbbell_single';

COMMIT;

-- Vérification : 18 lignes attendues, chacune avec son nouveau weight_type
-- (T-Bar Row : bar_weight = 0).
-- SELECT name, weight_type, type, bar_weight FROM public.exercises
--  WHERE deleted_at IS NULL AND weight_type IS DISTINCT FROM 'endurance' AND name IN (
--   'Incline Smith Machine Press','Smith Bench Press','Hack Squat','Leg Press','T-Bar Row',
--   'Single-Arm Cable Row','Single-Arm Cable Triceps Pushdown','Single-Arm Cross-Body Triceps Extension',
--   'Single-Arm Triceps Extension','Unilateral lateral raises','Cable External Rotation',
--   'Cable Woodchopper','Cable Lateral Raise','Pallof Press','Bayesian Biceps Curl',
--   'Wide-Grip Cable Row','Goblet Squat','Dumbbell Pull Over')
--  ORDER BY weight_type, name;
