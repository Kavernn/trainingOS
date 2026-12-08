-- 123 — Poids de barre manquant (bar_weight = 0) sur 9 exercices Barre (aucun Landmine).
--
-- À EXÉCUTER PAR VINCE après relecture. Liste lue en base le 2026-12-08 :
--   SELECT id, name, weight_type, type, bar_weight FROM exercises
--   WHERE deleted_at IS NULL AND weight_type IN ('barbell','landmine') AND coalesce(bar_weight,0) <= 0;
-- Aucune donnée historique touchée : exercise_logs stocke la charge TOTALE ; seule la
-- configuration de l'exercice change.
-- Effet actuel nul pour la Barre droite : la carte de séance prend toujours 45 lb pour
-- « barbell » (Views/Seance/ExerciseViewModel.swift:491) et le planificateur remplace 0 par 45
-- (api/planner.py:311). Pour les 2 exercices à barre EZ, 25 lb ne change que le texte du
-- planificateur (« par côté »).
-- Convention Landmine (pour mémoire, aucun ici) : total = charge chargée + bar_weight
-- (ExerciseCalculator.totalWeight, défaut 45 lb si absent).
-- Garde-fou : chaque UPDATE exige l'ancienne valeur 0 et l'id lu.

BEGIN;

-- Barre droite olympique : 45 lb
UPDATE public.exercises SET bar_weight = 45 WHERE id = '3b4b4a2f-4bf3-4526-bbaa-e4af98c0884a' AND name = 'Back Squat'         AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = '2e0827c6-05ad-486e-95b1-e40d0f4bc022' AND name = 'Barbell Curl'       AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = '45fb8027-6c8a-4104-9729-78e168056b30' AND name = 'Barbell Jump Shrug' AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = 'adf08e12-6859-4f16-afa2-fe6d54e59971' AND name = 'Pause Bench Press'  AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = '97acf66d-e86f-4a02-a262-b6ac19dd88be' AND name = 'Rack Pull'          AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = '10b42a6a-497c-42a9-a84a-45b2deacba3b' AND name = 'Romanian Deadlift'  AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 45 WHERE id = 'd07b4c3a-07c1-46e4-a607-469f0f512e0e' AND name = 'Seated Z Press'     AND coalesce(bar_weight,0) = 0;

-- Barre EZ (type legacy 'ez-bar') : 25 lb, comme « EZ Bar Curl » déjà en base
-- (« Skull Crusher (EZ) » porte 15 lb : deux valeurs EZ coexistent, à trancher par Vince).
UPDATE public.exercises SET bar_weight = 25 WHERE id = 'b953ce24-0fe9-4180-ba98-919e90f99597' AND name = 'Reverse curls'      AND coalesce(bar_weight,0) = 0;
UPDATE public.exercises SET bar_weight = 25 WHERE id = '86bb5979-dd4b-47e4-9ec1-829f8125a76e' AND name = 'Spider Curl'        AND coalesce(bar_weight,0) = 0;

-- Contrôle : doit renvoyer 0 ligne.
SELECT name, bar_weight FROM public.exercises
WHERE deleted_at IS NULL AND weight_type IN ('barbell','landmine') AND coalesce(bar_weight,0) <= 0;

COMMIT;
