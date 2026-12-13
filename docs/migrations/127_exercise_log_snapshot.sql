-- 127 — Traçabilité des logs : instantané du contexte de saisie, à partir de maintenant.
--
-- À EXÉCUTER PAR VINCE après relecture, AVANT le déploiement du code qui lit/écrit ces colonnes.
-- Colonnes nullables : les logs existants restent NULL (aucune ligne touchée, aucun remplissage).
--   weight_type : exercises.weight_type au moment du log (barbell, dumbbell, cable_single…)
--   bar_weight  : exercises.bar_weight au moment du log (lbs)
--   input_mode  : mode de saisie de la charge — 'total' | 'per_side' (barre : par côté + barre)
--                 | 'per_arm' (haltères, poulie double : ×2)
-- RLS : table existante, policies inchangées.

BEGIN;

ALTER TABLE public.exercise_logs ADD COLUMN IF NOT EXISTS weight_type text;
ALTER TABLE public.exercise_logs ADD COLUMN IF NOT EXISTS bar_weight numeric;
ALTER TABLE public.exercise_logs ADD COLUMN IF NOT EXISTS input_mode text;

ALTER TABLE public.exercise_logs DROP CONSTRAINT IF EXISTS exercise_logs_input_mode_check;
ALTER TABLE public.exercise_logs ADD CONSTRAINT exercise_logs_input_mode_check
  CHECK (input_mode IS NULL OR input_mode IN ('total', 'per_side', 'per_arm'));

COMMIT;

-- Vérification :
-- SELECT column_name, data_type, is_nullable FROM information_schema.columns
--  WHERE table_name = 'exercise_logs' AND column_name IN ('weight_type', 'bar_weight', 'input_mode');
