-- 119 — Nutrition (Santé lot 6) : une estimation rétroactive peut être déclarée « réelle ».
--
-- Exécutée par Vince le 2026-12-07, AVANT le push du lot 6b (le serveur lit forced_real dans
-- get_nutrition_daily_full ; sans la colonne, la lecture nutrition échoue).
-- Colonne nullable, aucune ligne existante modifiée. NULL / false = non forcé.
-- Jour estimé = une entrée source='estimated_percent' dont forced_real n'est pas vrai
-- (db_stats.get_nutrition_daily_full, champ estimated).
--
-- Vérification :
--   SELECT column_name, data_type, is_nullable FROM information_schema.columns
--    WHERE table_name = 'nutrition_entries' AND column_name = 'forced_real';
--   → boolean, YES.

ALTER TABLE public.nutrition_entries ADD COLUMN IF NOT EXISTS forced_real BOOLEAN;
