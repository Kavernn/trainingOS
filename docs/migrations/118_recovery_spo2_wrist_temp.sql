-- 118 — Santé lot 1 : SpO2 et température du poignet enregistrées dans recovery_logs.
--
-- À EXÉCUTER PAR VINCE AVANT le push : le serveur lit et écrit ces deux colonnes
-- (get_recovery_logs les sélectionne ; sans elles, toute lecture de recovery_logs échoue).
-- Ajout de colonnes nullables seulement : aucune ligne existante modifiée.
--   spo2       : saturation moyenne du jour, en % (ex. 96.4)
--   wrist_temp : température du poignet pendant le sommeil, valeur ABSOLUE en °C (ex. 36.92),
--                jamais un écart à une baseline.
-- Pas de contrainte CHECK : une valeur hors bornes ferait échouer tout l'upsert de la ligne.
--
-- Vérification après exécution :
--   SELECT column_name, data_type, numeric_precision, numeric_scale
--     FROM information_schema.columns
--    WHERE table_name = 'recovery_logs' AND column_name IN ('spo2', 'wrist_temp');
--   → deux lignes : spo2 numeric(4,1), wrist_temp numeric(4,2).

ALTER TABLE public.recovery_logs ADD COLUMN IF NOT EXISTS spo2       NUMERIC(4,1);
ALTER TABLE public.recovery_logs ADD COLUMN IF NOT EXISTS wrist_temp NUMERIC(4,2);
