-- 115 — Noms de séance sans jour (lot 2 Programme) — DONNÉES, à exécuter par Vince.
--
-- ⚠️ À EXÉCUTER UNIQUEMENT APRÈS le push du lot 2 (les lectures par nom doivent déjà
-- ignorer le jour, sinon les stats perdent la continuité avec l'historique).
-- Ne touche QUE program_sessions.name du programme ACTIF. workout_sessions.session_name
-- (historique) n'est JAMAIS modifié. Le planning (weekly_schedule) et les changements
-- datés (planning_changes) suivent par session_id.
-- Règle = api/session_names.py canonical_session_name = SessionNameFormat.display (app).

-- ── (a) CONTRÔLE, lecture seule ─────────────────────────────────────────────
-- a.0 Auto-test de la règle SQL sur les cas partagés (fixture) : doit renvoyer 0 ligne.
SELECT raw, expected, got
  FROM (SELECT raw, expected,
               CASE WHEN btrim(raw) ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+(am|pm)$' THEN btrim(raw)
              WHEN btrim(regexp_replace(btrim(raw), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) = '' THEN btrim(raw)
              ELSE btrim(regexp_replace(btrim(raw), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) END AS got
          FROM (VALUES
        ('Lundi Push A', 'Push A'),
        ('Lundi AM — Push A', 'Push A'),
        ('Jeudi PM — Core', 'Core'),
        ('Mardi AM - Pull A', 'Pull A'),
        ('Mercredi PM – Legs A', 'Legs A'),
        ('Dimanche — Mobilité', 'Mobilité'),
        ('vendredi pull b', 'pull b'),
        ('SAMEDI Legs B', 'Legs B'),
        ('  Mardi   Pull A  ', 'Pull A'),
        ('Push A', 'Push A'),
        ('Libre 2', 'Libre 2'),
        ('Lundi', 'Lundi'),
        ('Lundi AM', 'Lundi AM'),
        ('Mon AM — Upper', 'Mon AM — Upper'),
        ('Lundi AM —', 'Lundi AM —'),
        ('Upper Lundi', 'Upper Lundi'),
        ('Lundis Push', 'Lundis Push'),
        ('', '')
               ) AS t(raw, expected)) x
 WHERE got IS DISTINCT FROM btrim(expected);

-- a.1 Noms actuels → noms normalisés du programme actif, collisions signalées.
--     Aucune ligne collision = true attendue avant d'exécuter (b).
WITH active AS (SELECT active_program_id AS pid FROM public.user_profile WHERE id = 1),
     s AS (
       SELECT ps.id, ps.name,
              CASE WHEN btrim(ps.name) ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+(am|pm)$' THEN btrim(ps.name)
              WHEN btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) = '' THEN btrim(ps.name)
              ELSE btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) END AS new_name
         FROM public.program_sessions ps
         JOIN active ON ps.program_id = active.pid
     )
SELECT id, name, new_name,
       name <> new_name                         AS will_change,
       COUNT(*) OVER (PARTITION BY new_name) > 1 AS collision
  FROM s
 ORDER BY collision DESC, new_name, name;

-- a.2 Référence pour (c) : historique dont le nom commence par un jour (ne doit PAS bouger).
SELECT count(*) AS historique_avec_jour
  FROM public.workout_sessions
 WHERE session_name ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s';

-- ── (b) RENOMMAGE, une transaction ─────────────────────────────────────────
-- La contrainte UNIQUE (program_id, name) annule TOUTE la transaction en cas de collision.
BEGIN;
UPDATE public.program_sessions ps
   SET name = CASE WHEN btrim(ps.name) ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+(am|pm)$' THEN btrim(ps.name)
              WHEN btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) = '' THEN btrim(ps.name)
              ELSE btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) END
  FROM public.user_profile up
 WHERE up.id = 1
   AND ps.program_id = up.active_program_id
   AND ps.name <> CASE WHEN btrim(ps.name) ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+(am|pm)$' THEN btrim(ps.name)
              WHEN btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) = '' THEN btrim(ps.name)
              ELSE btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) END;
COMMIT;

-- ── (c) VÉRIFICATION ───────────────────────────────────────────────────────
-- c.1 Plus aucun nom du programme actif ne change sous la règle : 0 ligne attendue.
SELECT ps.id, ps.name
  FROM public.program_sessions ps
  JOIN public.user_profile up ON up.id = 1 AND ps.program_id = up.active_program_id
 WHERE ps.name <> CASE WHEN btrim(ps.name) ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+(am|pm)$' THEN btrim(ps.name)
              WHEN btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) = '' THEN btrim(ps.name)
              ELSE btrim(regexp_replace(btrim(ps.name), '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s+((am|pm)\s*[—–-]|[—–-])?\s*', '', 'i')) END;

-- c.2 Noms finaux et planning hebdo qui les référence (par session_id).
SELECT ws.day_name, ws.slot, ps.name
  FROM public.weekly_schedule ws
  JOIN public.user_profile up ON up.id = 1 AND ws.program_id = up.active_program_id
  LEFT JOIN public.program_sessions ps ON ps.id = ws.session_id
 ORDER BY ws.slot, array_position(ARRAY['Lun','Mar','Mer','Jeu','Ven','Sam','Dim'], ws.day_name);

-- c.3 Historique intact : même valeur qu'en a.2.
SELECT count(*) AS historique_avec_jour
  FROM public.workout_sessions
 WHERE session_name ~* '^(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)\s';
