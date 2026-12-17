-- 129b — Retrait de l'ancienne clé 097 : une carte peut enfin porter plusieurs équipements.
--
-- À EXÉCUTER PAR VINCE JUSTE APRÈS le déploiement du serveur (on_conflict sur la clé 129a).
-- Entre le déploiement et 129b, une carte à deux équipements est refusée en 503
-- « variant_key_pending », rien n'est écrit, les séries restent sur l'appareil.
--
-- IRRÉVERSIBLE EN PRATIQUE : dès qu'une carte aura deux variantes (deux lignes de même
-- session_id, exercise_id, side, occurrence_key), l'ancienne clé ne pourra plus être remise
-- sans supprimer ou fusionner des logs — ce qui est exclu (aucune donnée historique modifiée).

BEGIN;
ALTER TABLE public.exercise_logs
    DROP CONSTRAINT exercise_logs_occurrence_identity_key;
COMMIT;

-- Vérification : une seule contrainte unique, exercise_logs_variant_identity_key.
-- SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint
--  WHERE conrelid = 'public.exercise_logs'::regclass AND contype = 'u' ORDER BY conname;
