-- 126 — Prescription obligatoire (validateur save_exercise, plus de repli « 3x8-12 ») :
-- remplissage du seul exercice sans default_scheme (lu en base le 2026-12-08).
--
-- À EXÉCUTER PAR VINCE après relecture.
-- Bloc plancher pelvien (tracking_type = protocol) : « 1x5min », la prescription du programme
-- de référence (scripts/seed_locked_in_2027_program.py:89, :103, :131).
-- ⚠ Revient sur la décision de 094 (« NE PAS toucher Bloc plancher pelvien, scheme='' correct »).
-- Le suivi reste binaire (bouton Fait, tracking_type protocol) ; seule la prescription affichée change.
-- Aucun log touché.

BEGIN;

UPDATE public.exercises SET default_scheme = '1x5min'
WHERE id = '5ee34b7f-0e55-4125-a681-8a7def446441' AND name = 'Bloc plancher pelvien'
  AND coalesce(btrim(default_scheme), '') = '';

-- Contrôle : doit renvoyer 0 ligne.
SELECT name, default_scheme FROM public.exercises
WHERE deleted_at IS NULL AND (default_scheme IS NULL OR btrim(default_scheme) = '');

COMMIT;
