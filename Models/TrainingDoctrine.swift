import Foundation
import OSLog

private let doctrineLogger = Logger(subsystem: "TrainingOS", category: "doctrine")

/// Constantes doctrinales du domaine training (valeurs figées côté client).
/// Séparé des structs Codable de WorkoutModels.swift — ici, du littéral figé,
/// pas de la donnée backend.
enum TrainingDoctrine {

    /// Jours de la semaine, abréviations FR. Ordre : lundi = index 0.
    /// Source unique pour toute grille hebdo (programme, stats, séance).
    static let dayNames: [String] = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"]

    /// Same MTL weekday convention as the Structure weekly grid.
    static func dayName(on date: Date) -> String {
        dayNames[(Calendar.mtl.component(.weekday, from: date) + 5) % 7]
    }

    /// Ordre canonique des séances du split hebdomadaire. Les séances custom
    /// (hors de cette liste) viennent après, triées alphabétiquement — voir
    /// consommateurs (ProgrammeView.orderedSeances, SeanceView.sessionList).
    static let canonicalSeanceOrder: [String] = [
        "Push A", "Pull A", "Legs", "Push B", "Pull B + Full Body",
        "Yoga / Tai Chi", "Recovery",
    ]

    // Seuils de volume (MEV/MAV/MRV) : PAS ici. Source unique serveur
    // (api/utils.py MUSCLE_LANDMARKS), reçus avec le volume (/api/weekly_volume).

    // MARK: - Mapping muscle_group DB → groupe doctrinal
    //
    // Valeurs réelles de exercises.muscle_group (SELECT DISTINCT 2026-07-16) :
    // Épaules(20), Dos(16), Quadriceps(16), Pectoraux(15), Biceps(11),
    // Ischio-jambiers(8), Triceps(8), Abdominaux(5), Avant-bras(5), glutes(5),
    // Mollets(4), Core(3), Trapèzes(3), Cou(2).
    // "Fessiers" est canonique ; l'ancien libellé anglais "glutes" reste
    // absorbé par le mapping pour la rétrocompatibilité.
    // Fusions doctrinales : Biceps+Avant-bras (avant-bras stimulés indirectement,
    // pas de MEV RP propre) ; Abdominaux+Core (redondance sémantique).

    private static let _dbToDoctrinal: [String: String] = [
        "Pectoraux":         "Pectoraux",
        "Dos":               "Dos",
        "Épaules":           "Épaules",
        "Biceps":            "Biceps",
        "Biceps+Avant-bras": "Biceps",  // safety net (valeur historique)
        "Avant-bras":        "Biceps",  // fusion doctrinale
        "Triceps":           "Triceps",
        "Quadriceps":        "Quadriceps",
        "Ischio-jambiers":   "Ischio-jambiers",
        "Fessiers":          "Fessiers",
        "glutes":            "Fessiers",
        "Mollets":           "Mollets",
        "Trapèzes":          "Trapèzes",
        "Abdominaux":        "Core",   // fusion doctrinale
        "Core":              "Core",
    ]

    /// Hanches/Autre restent visibles dans les analytics détaillés ; aucun seuil
    /// MEV/MAV inventé pour ces catégories déjà présentes dans l’éditeur.
    /// Valeurs DB explicitement hors du suivi de volume (aucun seuil pertinent
    /// en musculation classique). Exclusion intentionnelle, silencieuse.
    private static let _excludedFromVolume: Set<String> = ["Cou", "Hanches", "Autre"]

    /// Résout une valeur DB `muscle_group` vers son groupe doctrinal.
    /// - Retourne nil si explicitement exclue (`_excludedFromVolume`).
    /// - Retourne nil + warning OSLog si non mappée ni exclue — le crime
    ///   "groupe silencieusement muet" devient un signal visible. Réponse
    ///   attendue : ajouter la valeur au mapping ou au set d'exclusion.
    static func doctrinalMuscleGroup(for dbValue: String) -> String? {
        if _excludedFromVolume.contains(dbValue) { return nil }
        if let mapped = _dbToDoctrinal[dbValue]  { return mapped }
        doctrineLogger.warning("unknown muscle_group '\(dbValue, privacy: .public)' — ni mappé ni exclu. Ajouter à _dbToDoctrinal ou _excludedFromVolume.")
        return nil
    }

    /// Nombre de séries d'un schéma « séries x reps » (« 4x6-8 », « 3 × 10 »,
    /// « 3x30s »). nil = format non reconnu (« 1xmax », « 3-4 × 8-12 ») : jamais
    /// de 3 séries inventées. Même règle que api/utils.py parse_scheme_strict.
    static func setCount(in scheme: String) -> Int? {
        guard let match = scheme.firstMatch(of: #/^\s*(\d+)\s*[xX×]\s*\d+/#),
              let sets = Int(match.1), sets > 0 else { return nil }
        return sets
    }
}
