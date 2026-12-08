-- 124 — Équipement « Barre EZ » (ez_bar) sur les 4 exercices à barre EZ fixe préchargée.
--
-- À EXÉCUTER PAR VINCE APRÈS le déploiement du serveur qui connaît ez_bar
-- (load_types + type legacy 'ez-bar' + libellé « Barre EZ »).
-- Poids inscrit = TOTAL : la carte de séance en type 'ez-bar' affiche « POIDS TOTAL » et
-- n'applique aucun calcul de disques (Views/Seance/ExerciseViewModel.swift:364, cas par défaut).
-- État lu en base le 2026-12-08 (weight_type, type, bar_weight) :
--   EZ Bar Curl         barbell / barbell / 25   ← passe du calcul par côté + 45 au poids total
--   Reverse curls       barbell / ez-bar  / 0
--   Skull Crusher (EZ)  barbell / ez_bar  / 15
--   Spider Curl         barbell / ez-bar  / 0
-- bar_weight NON touché (ignoré pour une Barre EZ). Aucun log touché : exercise_logs garde les
-- totaux enregistrés.
-- Garde-fou : chaque UPDATE exige l'id, le nom et l'ancien weight_type 'barbell'.

BEGIN;

UPDATE public.exercises SET weight_type = 'ez_bar', type = 'ez-bar' WHERE id = '3b6c646a-133d-4618-9680-387786037816' AND name = 'EZ Bar Curl'        AND weight_type = 'barbell';
UPDATE public.exercises SET weight_type = 'ez_bar', type = 'ez-bar' WHERE id = 'b953ce24-0fe9-4180-ba98-919e90f99597' AND name = 'Reverse curls'      AND weight_type = 'barbell';
UPDATE public.exercises SET weight_type = 'ez_bar', type = 'ez-bar' WHERE id = '75c741f8-8ed6-4eb1-bf08-a45419908038' AND name = 'Skull Crusher (EZ)' AND weight_type = 'barbell';
UPDATE public.exercises SET weight_type = 'ez_bar', type = 'ez-bar' WHERE id = '86bb5979-dd4b-47e4-9ec1-829f8125a76e' AND name = 'Spider Curl'        AND weight_type = 'barbell';

-- Contrôle : 4 lignes, toutes ez_bar / ez-bar, bar_weight inchangé (25, 0, 15, 0).
SELECT name, weight_type, type, bar_weight FROM public.exercises
WHERE deleted_at IS NULL AND (weight_type = 'ez_bar' OR type IN ('ez-bar', 'ez_bar'))
ORDER BY name;

COMMIT;
