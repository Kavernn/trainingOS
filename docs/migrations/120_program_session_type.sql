-- 120 — Type de séance : program_sessions.session_type, choisi par Vince dans l'éditeur Programme.
--
-- À EXÉCUTER PAR VINCE AVANT le push du sous-lot 2 (le serveur lira la colonne).
-- Remplace toute devinette par le nom (morning_brief HEAVY/LIGHT, nutrition _REST_KEYWORDS…).
-- Valeurs : heavy | moderate | light | recovery (recovery = jour de repos pour planner.day_kind ;
-- nutrition day_type = même valeur, recovery → rest).
-- Remplissage validé par Vince le 2026-12-07 : les 5 séances jambes → heavy, tout le reste → moderate
-- (défaut de la colonne). Aucune donnée historique touchée (workout_sessions, exercise_logs intacts).
-- Les 2 fonctions de duplication de la 116 recopient désormais session_type (sinon une copie
-- retomberait silencieusement sur moderate). Corps entre apostrophes (pas de dollar-quoting) ;
-- aucune apostrophe dans les corps. RLS inchangée (aucune policy : service_role seulement).

-- (1) Colonne
ALTER TABLE public.program_sessions
  ADD COLUMN IF NOT EXISTS session_type TEXT NOT NULL DEFAULT 'moderate'
  CONSTRAINT program_sessions_session_type_check
  CHECK (session_type IN ('heavy', 'moderate', 'light', 'recovery'));

-- (2) Remplissage (validé)
UPDATE public.program_sessions SET session_type = 'heavy'
 WHERE name IN ('Legs A', 'Legs B',
                'Mercredi AM — Jambes A', 'Mercredi PM — Jambes A', 'Dimanche PM — Jambes B');

-- (3) Dupliquer une séance : identique à la 116, + session_type recopié.
CREATE OR REPLACE FUNCTION public.duplicate_program_session(p_session_id UUID, p_name TEXT)
RETURNS UUID LANGUAGE sql AS '
    WITH src AS MATERIALIZED (
        SELECT program_id, session_type FROM public.program_sessions WHERE id = p_session_id
    ), new_s AS (
        INSERT INTO public.program_sessions (program_id, name, order_index, session_type)
        SELECT src.program_id, p_name,
               (SELECT COALESCE(max(ps.order_index), 0) + 1
                  FROM public.program_sessions ps WHERE ps.program_id = src.program_id),
               src.session_type
          FROM src
        RETURNING id
    ), blk AS MATERIALIZED (
        SELECT b.id AS old_id, gen_random_uuid() AS new_id, b.type, b.order_index, b.hiit_config
          FROM public.program_blocks b WHERE b.session_id = p_session_id
    ), ins_b AS (
        INSERT INTO public.program_blocks (id, session_id, type, order_index, hiit_config)
        SELECT blk.new_id, new_s.id, blk.type, blk.order_index, blk.hiit_config FROM blk, new_s
        RETURNING id
    ), ins_e AS (
        INSERT INTO public.program_block_exercises
               (block_id, exercise_id, scheme, order_index, superset_group, superset_position,
                rest_after_superset, rest_seconds, target_rir_min, target_rir_max, is_optional)
        SELECT blk.new_id, e.exercise_id, e.scheme, e.order_index, e.superset_group,
               e.superset_position, e.rest_after_superset, e.rest_seconds, e.target_rir_min,
               e.target_rir_max, e.is_optional
          FROM public.program_block_exercises e JOIN blk ON e.block_id = blk.old_id
        RETURNING id
    )
    SELECT id FROM new_s;
';

-- (4) Dupliquer un programme : identique à la 116, + session_type recopié pour chaque séance.
CREATE OR REPLACE FUNCTION public.duplicate_program(p_program_id UUID, p_name TEXT)
RETURNS UUID LANGUAGE sql AS '
    WITH new_p AS (
        INSERT INTO public.programs (name)
        SELECT p_name FROM public.programs WHERE id = p_program_id
        RETURNING id
    ), ses AS MATERIALIZED (
        SELECT s.id AS old_id, gen_random_uuid() AS new_id, s.name, s.order_index, s.session_type
          FROM public.program_sessions s WHERE s.program_id = p_program_id
    ), ins_s AS (
        INSERT INTO public.program_sessions (id, program_id, name, order_index, session_type)
        SELECT ses.new_id, new_p.id, ses.name, ses.order_index, ses.session_type FROM ses, new_p
        RETURNING id
    ), blk AS MATERIALIZED (
        SELECT b.id AS old_id, gen_random_uuid() AS new_id, ses.new_id AS session_id,
               b.type, b.order_index, b.hiit_config
          FROM public.program_blocks b JOIN ses ON b.session_id = ses.old_id
    ), ins_b AS (
        INSERT INTO public.program_blocks (id, session_id, type, order_index, hiit_config)
        SELECT blk.new_id, blk.session_id, blk.type, blk.order_index, blk.hiit_config
          FROM blk JOIN ins_s ON ins_s.id = blk.session_id
        RETURNING id
    ), ins_e AS (
        INSERT INTO public.program_block_exercises
               (block_id, exercise_id, scheme, order_index, superset_group, superset_position,
                rest_after_superset, rest_seconds, target_rir_min, target_rir_max, is_optional)
        SELECT blk.new_id, e.exercise_id, e.scheme, e.order_index, e.superset_group,
               e.superset_position, e.rest_after_superset, e.rest_seconds, e.target_rir_min,
               e.target_rir_max, e.is_optional
          FROM public.program_block_exercises e JOIN blk ON e.block_id = blk.old_id
          JOIN ins_b ON ins_b.id = blk.new_id
        RETURNING id
    ), ins_w AS (
        INSERT INTO public.weekly_schedule (program_id, day_name, slot, session_id)
        SELECT new_p.id, w.day_name, w.slot, ses.new_id
          FROM public.weekly_schedule w CROSS JOIN new_p
          LEFT JOIN ses ON ses.old_id = w.session_id
         WHERE w.program_id = p_program_id
        RETURNING program_id
    )
    SELECT id FROM new_p;
';

-- Droits identiques à la 116 (CREATE OR REPLACE les conserve ; réaffirmés par sûreté).
REVOKE EXECUTE ON FUNCTION public.duplicate_program_session(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.duplicate_program_session(UUID, TEXT) TO service_role;
REVOKE EXECUTE ON FUNCTION public.duplicate_program(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.duplicate_program(UUID, TEXT) TO service_role;

-- ── Vérification ────────────────────────────────────────────────────────────
-- (a) Types par séance → heavy pour les 5 séances jambes, moderate partout ailleurs (21 lignes).
SELECT p.name AS programme, s.name AS seance, s.session_type
  FROM public.program_sessions s JOIN public.programs p ON p.id = s.program_id
 ORDER BY p.name, s.session_type, s.name;

-- (b) Les 2 fonctions recopient session_type → deux lignes, copie_type = true ;
--     proacl : service_role (et le propriétaire) seulement.
SELECT proname, pg_get_functiondef(oid) LIKE '%session_type%' AS copie_type, proacl
  FROM pg_proc
 WHERE proname IN ('duplicate_program_session', 'duplicate_program')
   AND pronamespace = 'public'::regnamespace;
