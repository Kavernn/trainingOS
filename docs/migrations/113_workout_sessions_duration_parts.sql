-- Migration 113 — workout_sessions.duration_parts : durée d'une séance = somme de ses parties
--
-- POURQUOI (point 1, reprise « Finir la séance », validé par Vince le 2026-11-30) : une séance
-- terminée puis reprise envoie une 2e fin. Avant : matin = succès sans écriture (2e partie perdue),
-- soir / bonus = écrasement (1re partie perdue). Désormais chaque fin porte part_started_at
-- (heure de début du chrono de la partie) et le serveur écrit parts[part_started_at] = minutes
-- (affectation → renvoi de la file idempotent), duration_min = somme des parties.
--
-- Lignes existantes : AUCUNE réécriture. Une ligne déjà terminée sans parties est initialisée
-- avec {"legacy": duration_min} au moment de sa prochaine écriture seulement (serveur).
--
-- DÉPLOIEMENT : cette migration AVANT le push serveur (le serveur lit duration_parts dans ses
-- SELECT ; sans la colonne, la lecture de la séance échoue), puis l'app.
--
-- VÉRIFICATION APRÈS APPLICATION :
--   SELECT column_name, data_type, is_nullable, column_default
--   FROM information_schema.columns
--   WHERE table_name = 'workout_sessions' AND column_name = 'duration_parts';

ALTER TABLE workout_sessions
  ADD COLUMN IF NOT EXISTS duration_parts JSONB NOT NULL DEFAULT '{}'::jsonb;
