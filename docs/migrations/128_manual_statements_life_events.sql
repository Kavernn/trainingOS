-- Migration 128 — Manuel de Vince (lot M1) : manual_statements + life_events
--
-- POURQUOI : le Manuel (énoncés datés, avec preuves, retirés s'ils ne sont plus confirmés) et la
-- ligne du temps des événements de vie. Aujourd'hui aucun calcul de synthèse n'est persisté
-- (corrélations recalculées et jetées) et aucun endroit ne note blessure / maladie / voyage.
--
-- manual_statements — une ligne = un ÉPISODE d'un énoncé (clé stable `key`).
--   Un énoncé retiré reste en base (retired_at + retired_reason) ; s'il réapparaît plus tard,
--   le serveur ouvre un nouvel épisode (nouvelle ligne, nouveau first_seen).
--   UNIQUE (key, first_seen) : jamais deux épisodes du même énoncé ouverts la même semaine.
--   « Un seul épisode actif par clé » est garanti par le serveur (une contrainte partielle
--   exigerait un index, interdit par les règles de migration).
--   Ajouts au périmètre demandé (à valider) :
--     history_json : valeurs hebdomadaires de l'épisode [{week, n, rho, q, class}], pour
--                    l'historique de l'écran Détail ;
--     computed_at  : dernier calcul (« mis à jour le » de l'écran Manuel).
--   class : established | to_confirm | no_effect | waiting.
--   n_required : n à atteindre (affiché tant que class = waiting).
--
-- life_events — période de vie (end_date NULL = en cours).
--   source = user (noté par Vince) | auto (détecté : décharge, changement de programme, pause).
--   auto_key : clé d'idempotence des événements auto (ex. « deload:2026-07-28 »), NULL pour
--   source = user. UNIQUE : un événement auto n'est jamais inséré deux fois.
--   exclude_from_manual : la valeur « true par défaut pour injury/illness » est appliquée par
--   le serveur à la création (un DEFAULT SQL ne peut pas dépendre d'une autre colonne) ;
--   défaut SQL false.
--
-- Règles migrations TrainingOS : pas de dollar-quoting, pas de CREATE INDEX (les contraintes
-- UNIQUE fournissent leurs index).
--
-- RLS SANS policy anon (décision Vince 2026-11-30, cf. migration 114) : seul le serveur Flask
-- accède à Supabase avec SUPABASE_SERVICE_ROLE_KEY ; l'app ne parle qu'à Vercel.
--
-- À EXÉCUTER PAR VINCE dans l'éditeur SQL Supabase AVANT le push du code M1/M2.
--
-- Vérification après exécution :
--   SELECT table_name, column_name, data_type, is_nullable, column_default
--     FROM information_schema.columns
--    WHERE table_name IN ('manual_statements', 'life_events') ORDER BY table_name, ordinal_position;
--   SELECT conrelid::regclass, conname, pg_get_constraintdef(oid) FROM pg_constraint
--    WHERE conrelid IN ('public.manual_statements'::regclass, 'public.life_events'::regclass)
--    ORDER BY 1, 2;
--   SELECT tablename, policyname, roles FROM pg_policies
--    WHERE tablename IN ('manual_statements', 'life_events');
--   → service_role_all {service_role} sur chaque table (et aucune policy pour anon)

BEGIN;

CREATE TABLE IF NOT EXISTS public.manual_statements (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    key             TEXT NOT NULL,
    title           TEXT NOT NULL,
    body            TEXT NOT NULL,
    domain          TEXT NOT NULL,
    class           TEXT NOT NULL CHECK (class IN ('established', 'to_confirm', 'no_effect', 'waiting')),
    method          TEXT NOT NULL,
    n               INTEGER NOT NULL CHECK (n >= 0),
    n_required      INTEGER NOT NULL CHECK (n_required > 0),
    effect          DOUBLE PRECISION,
    rho             DOUBLE PRECISION,
    p               DOUBLE PRECISION CHECK (p IS NULL OR (p >= 0 AND p <= 1)),
    q               DOUBLE PRECISION CHECK (q IS NULL OR (q >= 0 AND q <= 1)),
    evidence_json   JSONB NOT NULL DEFAULT '{}'::jsonb,
    history_json    JSONB NOT NULL DEFAULT '[]'::jsonb,
    first_seen      DATE NOT NULL,
    last_confirmed  DATE,
    computed_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    retired_at      DATE,
    retired_reason  TEXT,
    CONSTRAINT manual_statements_key_first_seen_key UNIQUE (key, first_seen),
    CONSTRAINT manual_statements_retired_check
        CHECK ((retired_at IS NULL) = (retired_reason IS NULL))
);

ALTER TABLE public.manual_statements ENABLE ROW LEVEL SECURITY;

CREATE POLICY "service_role_all" ON public.manual_statements
    FOR ALL TO service_role USING (true) WITH CHECK (true);

CREATE TABLE IF NOT EXISTS public.life_events (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    start_date          DATE NOT NULL,
    end_date            DATE,
    type                TEXT NOT NULL CHECK (type IN ('injury', 'illness', 'travel', 'stress',
                                                      'program', 'deload', 'pause', 'other')),
    note                TEXT,
    source              TEXT NOT NULL CHECK (source IN ('user', 'auto')),
    auto_key            TEXT,
    exclude_from_manual BOOLEAN NOT NULL DEFAULT false,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT life_events_auto_key_key UNIQUE (auto_key),
    CONSTRAINT life_events_dates_check CHECK (end_date IS NULL OR end_date >= start_date),
    CONSTRAINT life_events_auto_key_check CHECK ((source = 'auto') = (auto_key IS NOT NULL))
);

ALTER TABLE public.life_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY "service_role_all" ON public.life_events
    FOR ALL TO service_role USING (true) WITH CHECK (true);

COMMIT;
