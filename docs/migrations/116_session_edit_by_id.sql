-- 116 — Lot 6 Programme : édition de séance PAR IDENTIFIANT, écritures multi-lignes atomiques.
--
-- À EXÉCUTER PAR VINCE AVANT le push du lot 6 (le serveur appelle ces fonctions).
-- Aucune table modifiée, aucune donnée touchée : quatre fonctions SQL seulement.
-- Corps entre apostrophes (pas de dollar-quoting) ; aucune apostrophe dans les corps.
-- Une fonction LANGUAGE sql = une transaction : tout ou rien.
-- SECURITY INVOKER (défaut) ; EXECUTE réservé à service_role (comme 114).
--
-- Vérification après exécution :
--   SELECT proname, proacl FROM pg_proc
--    WHERE proname IN ('reorder_program_rows', 'set_superset_pair', 'duplicate_program_session',
--                      'duplicate_program');
--   → quatre lignes ; proacl ne contient que service_role (et le propriétaire).

-- (1) Réordonner les lignes d'une séance : p_row_ids = ordre d'affichage voulu.
--     order_index recalculé PAR BLOC (une ligne ne change jamais de bloc).
CREATE OR REPLACE FUNCTION public.reorder_program_rows(p_row_ids UUID[])
RETURNS VOID LANGUAGE sql AS '
    UPDATE public.program_block_exercises pbe
       SET order_index = r.pos
      FROM (SELECT u.id,
                   (row_number() OVER (PARTITION BY p.block_id ORDER BY u.ord) - 1)::int AS pos
              FROM unnest(p_row_ids) WITH ORDINALITY AS u(id, ord)
              JOIN public.program_block_exercises p ON p.id = u.id) r
     WHERE pbe.id = r.id;
';

-- (2) Lier deux lignes en superset (paire A1/A2, format lu par get_session_supersets).
CREATE OR REPLACE FUNCTION public.set_superset_pair(p_first UUID, p_second UUID, p_group TEXT)
RETURNS VOID LANGUAGE sql AS '
    UPDATE public.program_block_exercises
       SET superset_group = p_group,
           superset_position = CASE WHEN id = p_first THEN 1 ELSE 2 END
     WHERE id IN (p_first, p_second);
';

-- (3) Dupliquer une séance (blocs + lignes + valeurs propres + supersets) sous un nouveau nom.
--     Renvoie l'id de la nouvelle séance. Les CTE sont matérialisées : un seul
--     gen_random_uuid() par bloc source.
CREATE OR REPLACE FUNCTION public.duplicate_program_session(p_session_id UUID, p_name TEXT)
RETURNS UUID LANGUAGE sql AS '
    WITH src AS MATERIALIZED (
        SELECT program_id FROM public.program_sessions WHERE id = p_session_id
    ), new_s AS (
        INSERT INTO public.program_sessions (program_id, name, order_index)
        SELECT src.program_id, p_name,
               (SELECT COALESCE(max(ps.order_index), 0) + 1
                  FROM public.program_sessions ps WHERE ps.program_id = src.program_id)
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

-- (4) Dupliquer un programme : séances, blocs, lignes (valeurs propres + supersets) et
--     planning hebdo (matin + soir), sous un nouveau nom. Pas de date de cycle, pas de
--     changements datés, jamais actif. Renvoie l'id du nouveau programme.
CREATE OR REPLACE FUNCTION public.duplicate_program(p_program_id UUID, p_name TEXT)
RETURNS UUID LANGUAGE sql AS '
    WITH new_p AS (
        INSERT INTO public.programs (name)
        SELECT p_name FROM public.programs WHERE id = p_program_id
        RETURNING id
    ), ses AS MATERIALIZED (
        SELECT s.id AS old_id, gen_random_uuid() AS new_id, s.name, s.order_index
          FROM public.program_sessions s WHERE s.program_id = p_program_id
    ), ins_s AS (
        INSERT INTO public.program_sessions (id, program_id, name, order_index)
        SELECT ses.new_id, new_p.id, ses.name, ses.order_index FROM ses, new_p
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

REVOKE EXECUTE ON FUNCTION public.reorder_program_rows(UUID[]) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.set_superset_pair(UUID, UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.duplicate_program_session(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reorder_program_rows(UUID[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_superset_pair(UUID, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.duplicate_program_session(UUID, TEXT) TO service_role;
REVOKE EXECUTE ON FUNCTION public.duplicate_program(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.duplicate_program(UUID, TEXT) TO service_role;
