-- 129a — Un log par variante (exercice, équipement) et par séance : AJOUT de la nouvelle clé.
--
-- À EXÉCUTER PAR VINCE AVANT le déploiement du serveur qui écrit avec
-- on_conflict = session_id,exercise_id,side,occurrence_key,weight_type.
-- L'ancienne clé 097 (exercise_logs_occurrence_identity_key) RESTE en place : le serveur encore
-- en ligne continue d'écrire sur elle. Elle est retirée par 129b, juste après le déploiement.
-- NULLS NOT DISTINCT (PostgreSQL ≥ 15) : un log sans équipement (NULL) est une variante comme
-- une autre ; deux NULL de la même carte sont un conflit, pas deux lignes.
-- Aucune ligne touchée : la clé élargie est déjà respectée (la clé 097, plus stricte, l'impose).
-- RLS : table existante, policies inchangées.

BEGIN;
ALTER TABLE public.exercise_logs
    ADD CONSTRAINT exercise_logs_variant_identity_key
    UNIQUE NULLS NOT DISTINCT (session_id, exercise_id, side, occurrence_key, weight_type);
COMMIT;

-- Vérification : 2 contraintes uniques (l'ancienne 097 et la nouvelle 129a).
-- SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint
--  WHERE conrelid = 'public.exercise_logs'::regclass AND contype = 'u' ORDER BY conname;
