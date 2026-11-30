-- Migration 114 — planning_changes : changements datés du planning (lot 1 Programme)
--
-- POURQUOI : « quelle séance tel jour » = planning hebdomadaire (weekly_schedule,
-- permanent) + changements datés (cette semaine). Remplace user_profile.session_override
-- (un seul jour, matin seulement, clé = nom de séance), qui n'est plus lu après ce lot.
--
-- Clé : (program_id, date, slot). program_id parce que le planning est par programme
-- (migration 110) : un changement daté ne vaut que pour le programme qui l'a reçu.
-- session_id NULL = repos explicite ce jour-là sur ce créneau. Jamais de nom de séance.
-- ON DELETE CASCADE : supprimer le programme ou la séance supprime le changement (la date
-- retombe sur le planning hebdomadaire ; jamais de « repos » inventé par un SET NULL).
--
-- Règles migrations TrainingOS : pas de dollar-quoting, pas de CREATE INDEX (la contrainte
-- UNIQUE fournit l'index).
--
-- RLS SANS policy anon (décision Vince 2026-11-30) : seul le serveur Flask accède à Supabase,
-- avec SUPABASE_SERVICE_ROLE_KEY (api/db_core.py:20-21, rôle « service_role », qui contourne
-- la RLS) ; l'app iOS et la Watch parlent uniquement à Vercel (Utilities/Extensions.swift:65-67,
-- aucune URL ni clé Supabase côté client). La clé anon n'a donc AUCUN accès à cette table.
--
-- À EXÉCUTER PAR VINCE dans l'éditeur SQL Supabase AVANT le push du lot 1 (le serveur lit
-- cette table en mode strict : table absente = endpoints de planning en erreur).
--
-- Vérification après exécution :
--   SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint
--   WHERE conrelid = 'public.planning_changes'::regclass ORDER BY conname;
--   → planning_changes_pkey, planning_changes_program_date_slot_key UNIQUE (program_id, date, slot),
--     planning_changes_program_id_fkey / planning_changes_session_id_fkey (ON DELETE CASCADE),
--     planning_changes_slot_check
--   SELECT tablename, policyname, roles FROM pg_policies WHERE tablename = 'planning_changes';
--   → service_role_all {service_role} (et aucune policy pour anon)
--   SELECT proname, proacl FROM pg_proc WHERE proname = 'apply_planning_rows';
--   → une ligne ; proacl ne contient que service_role (et le propriétaire)

CREATE TABLE IF NOT EXISTS public.planning_changes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    program_id UUID NOT NULL REFERENCES public.programs(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    slot TEXT NOT NULL CHECK (slot IN ('morning', 'evening')),
    session_id UUID REFERENCES public.program_sessions(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT planning_changes_program_date_slot_key UNIQUE (program_id, date, slot)
);

ALTER TABLE public.planning_changes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "service_role_all" ON public.planning_changes
    FOR ALL TO service_role USING (true) WITH CHECK (true);

-- Écriture ATOMIQUE du planning (lot 1) : un seul appel RPC applique, dans la même
-- transaction (fonction SQL = une instruction), l'effacement de changements datés,
-- l'upsert de changements datés et l'upsert du planning hebdomadaire. Un échange
-- (swap) ou un déplacement (move) ne peut donc jamais être écrit à moitié.
-- session_id NULL = repos (planning du soir : relu comme « aucune séance »).
-- Corps entre apostrophes (pas de dollar-quoting) ; aucune apostrophe dans le corps.
-- SECURITY INVOKER (défaut) : la RLS reste celle de l'appelant ; EXECUTE réservé à
-- service_role (retiré à PUBLIC / anon / authenticated).
CREATE OR REPLACE FUNCTION public.apply_planning_rows(
    p_program_id UUID, p_changes JSONB, p_weekly JSONB, p_clear JSONB
) RETURNS VOID LANGUAGE sql AS '
    DELETE FROM public.planning_changes pc
     USING jsonb_to_recordset(p_clear) AS c(date DATE, slot TEXT)
     WHERE pc.program_id = p_program_id AND pc.date = c.date AND pc.slot = c.slot;
    INSERT INTO public.planning_changes (program_id, date, slot, session_id)
    SELECT p_program_id, c.date, c.slot, c.session_id
      FROM jsonb_to_recordset(p_changes) AS c(date DATE, slot TEXT, session_id UUID)
    ON CONFLICT (program_id, date, slot)
    DO UPDATE SET session_id = EXCLUDED.session_id, created_at = now();
    INSERT INTO public.weekly_schedule (program_id, day_name, slot, session_id)
    SELECT p_program_id, w.day_name, w.slot, w.session_id
      FROM jsonb_to_recordset(p_weekly) AS w(day_name TEXT, slot TEXT, session_id UUID)
    ON CONFLICT (program_id, day_name, slot)
    DO UPDATE SET session_id = EXCLUDED.session_id;
';

REVOKE EXECUTE ON FUNCTION public.apply_planning_rows(UUID, JSONB, JSONB, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.apply_planning_rows(UUID, JSONB, JSONB, JSONB) TO service_role;
