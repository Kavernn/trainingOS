-- 122 — Catalogue C2 : familles isolation_chest / isolation_back + badges déduits (load_profile).
--
-- À EXÉCUTER PAR VINCE APRÈS le déploiement de C2a (taxonomie) et C2b (deduce_load_profile).
-- Généré par la fonction serveur exercise_taxonomy.deduce_load_profile sur /api/inventory
-- (2026-12-08, après le SQL Face Pull / rear delt / Sissy / MB Rotational Throw).
-- Aucune donnée historique touchée : seules des colonnes de classification de `exercises`.
-- Garde-fou : chaque UPDATE porte l'ancienne valeur ; une ligne modifiée entre-temps n'est pas touchée.

BEGIN;

-- (1) Mouvements d'isolation pectoraux / dos
UPDATE public.exercises SET movement_pattern = 'isolation_chest' WHERE name = 'Cable Crossover' AND deleted_at IS NULL AND movement_pattern IN ('push_horizontal', 'pull_vertical');
UPDATE public.exercises SET movement_pattern = 'isolation_chest' WHERE name = 'Cable Fly / Pec Dec' AND deleted_at IS NULL AND movement_pattern IN ('push_horizontal', 'pull_vertical');
UPDATE public.exercises SET movement_pattern = 'isolation_chest' WHERE name = 'Dumbbell Fly' AND deleted_at IS NULL AND movement_pattern IN ('push_horizontal', 'pull_vertical');
UPDATE public.exercises SET movement_pattern = 'isolation_chest' WHERE name = 'Incline Cable Fly' AND deleted_at IS NULL AND movement_pattern IN ('push_horizontal', 'pull_vertical');
UPDATE public.exercises SET movement_pattern = 'isolation_back' WHERE name = 'Straight-Arm Cable Pulldown' AND deleted_at IS NULL AND movement_pattern IN ('push_horizontal', 'pull_vertical');

-- (2) Badges déduits : 19 changements (ancien → nouveau)
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Barbell Close-Grip Bench Press' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Barbell Decline Bench Press' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Barbell Incline Bench Press' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_heavy' WHERE name = 'Barbell Jump Shrug' AND deleted_at IS NULL AND load_profile IS NULL;
UPDATE public.exercises SET load_profile = 'compound_heavy' WHERE name = 'Barbell Row' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Barbell Sumo Deadlift' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Barbell Upright Row' AND deleted_at IS NULL AND load_profile = 'isolation';
UPDATE public.exercises SET load_profile = NULL WHERE name = 'Box Jump' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Chin-Up' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_heavy' WHERE name = 'Cossack Squat' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'compound_heavy' WHERE name = 'Deep Barbell Squat' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'endurance' WHERE name = 'Hollow Body Crunch' AND deleted_at IS NULL AND load_profile = 'isolation';
UPDATE public.exercises SET load_profile = NULL WHERE name = 'Jump Squat' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = NULL WHERE name = 'Medicine Ball Rotational Throw' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Overhead Press' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Pull-Up' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'compound_heavy' WHERE name = 'Romanian Deadlift' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';
UPDATE public.exercises SET load_profile = 'compound_hypertrophy' WHERE name = 'Sandbag Bear Hug Squat' AND deleted_at IS NULL AND load_profile = 'compound_heavy';
UPDATE public.exercises SET load_profile = 'isolation' WHERE name = 'Single-Arm Triceps Extension' AND deleted_at IS NULL AND load_profile = 'compound_hypertrophy';

COMMIT;

-- Vérification (lecture seule) : doit renvoyer 5 puis la liste ci-dessus
-- SELECT name, movement_pattern FROM public.exercises WHERE movement_pattern IN ('isolation_chest','isolation_back') AND deleted_at IS NULL;
-- SELECT name, load_profile FROM public.exercises WHERE deleted_at IS NULL ORDER BY load_profile NULLS FIRST, name;
