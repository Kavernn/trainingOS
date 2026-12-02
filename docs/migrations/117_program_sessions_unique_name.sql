-- 117 — Lot 6 : une séance = un nom unique dans son programme.
--
-- À EXÉCUTER PAR VINCE. Aucune donnée modifiée : une contrainte seulement.
-- Le serveur refuse déjà les doublons (create_seance, rename_seance, session_duplicate :
-- 409) ; la contrainte rend la règle vraie en base aussi (le commentaire du 115 la
-- supposait, elle n'existait pas).

-- (1) CONTRÔLE AVANT (lecture seule) : doit renvoyer 0 ligne. Sinon NE PAS continuer.
--     Contrôle du 2026-12-01 en prod : 0 ligne.
SELECT program_id, name, count(*) AS n, array_agg(id ORDER BY order_index) AS ids
  FROM public.program_sessions
 GROUP BY program_id, name
HAVING count(*) > 1;

-- (2) Contrainte.
ALTER TABLE public.program_sessions
  ADD CONSTRAINT program_sessions_program_id_name_key UNIQUE (program_id, name);

-- (3) Vérification : une ligne « UNIQUE (program_id, name) ».
SELECT conname, pg_get_constraintdef(oid)
  FROM pg_constraint
 WHERE conrelid = 'public.program_sessions'::regclass AND contype = 'u';
