-- 125 — Barre EZ fixe préchargée : sauts de 5 lb entre barres → increment = 5 (confirmé par Vince 2026-12-08).
--
-- À EXÉCUTER PAR VINCE. État lu en base le 2026-12-08 (après 124) :
--   EZ Bar Curl 2.5 · Reverse curls 5.0 · Skull Crusher (EZ) 2.5 · Spider Curl 5.0
-- Seuls EZ Bar Curl et Skull Crusher (EZ) changent ; les 2 autres sont déjà à 5 (garde-fou).
-- Configuration de l'exercice uniquement : aucun log touché.

BEGIN;

UPDATE public.exercises SET increment = 5 WHERE id = '3b6c646a-133d-4618-9680-387786037816' AND name = 'EZ Bar Curl'        AND increment IS DISTINCT FROM 5;
UPDATE public.exercises SET increment = 5 WHERE id = 'b953ce24-0fe9-4180-ba98-919e90f99597' AND name = 'Reverse curls'      AND increment IS DISTINCT FROM 5;
UPDATE public.exercises SET increment = 5 WHERE id = '75c741f8-8ed6-4eb1-bf08-a45419908038' AND name = 'Skull Crusher (EZ)' AND increment IS DISTINCT FROM 5;
UPDATE public.exercises SET increment = 5 WHERE id = '86bb5979-dd4b-47e4-9ec1-829f8125a76e' AND name = 'Spider Curl'        AND increment IS DISTINCT FROM 5;

-- Contrôle : 4 lignes ez_bar, toutes à increment 5.
SELECT name, weight_type, type, increment FROM public.exercises
WHERE deleted_at IS NULL AND weight_type = 'ez_bar'
ORDER BY name;

COMMIT;
