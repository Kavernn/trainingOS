import Foundation
import os

// MARK: - Session Kind
// Enum ciblé pour distinguer les 3 types de séance. Introduit à l'étape 2b
// (CTA création bonus) — les ~100 littéraux "morning"/"evening" restants dans
// le code sont laissés en String (migration opportuniste au fil des touches).
enum SessionKind: String, Codable, CaseIterable {
    case morning, evening, bonus

    var displayName: String {
        switch self {
        case .morning: return "Matin"
        case .evening: return "Soir"
        case .bonus:   return "Bonus"
        }
    }

    /// Ordre canonique morning → evening → bonus (aligné backend
    /// _SESSION_TYPE_ORDER dans get_today_sessions_all).
    var order: Int {
        switch self {
        case .morning: return 0
        case .evening: return 1
        case .bonus:   return 2
        }
    }
}

// MARK: - Log Exercise Response
struct LogExerciseResponse: Codable {
    let success: Bool?
    let newWeight: Double?
    let oneRM: Double?
    let isPR: Bool?
    let baselineCount: Int?
    let confidence: String?

    enum CodingKeys: String, CodingKey {
        case success
        case newWeight     = "new_weight"
        case oneRM         = "1rm"
        case isPR          = "is_pr"
        case baselineCount = "baseline_count"
        case confidence
    }
}

// MARK: - Dashboard Exercise Muscle Metadata
struct ExerciseMuscleMetadata: Codable, Equatable {
    let muscleGroup: String?
    let muscleSpecific: String?
    let secondaryMuscles: [String]
    let legacyMuscles: [String]

    enum CodingKeys: String, CodingKey {
        case muscleGroup      = "muscle_group"
        case muscleSpecific   = "muscle_specific"
        case secondaryMuscles = "secondary_muscles"
        case legacyMuscles    = "muscles"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        muscleGroup      = try? c.decode(String.self, forKey: .muscleGroup)
        muscleSpecific   = try? c.decode(String.self, forKey: .muscleSpecific)
        secondaryMuscles = (try? c.decode([String].self, forKey: .secondaryMuscles)) ?? []
        legacyMuscles    = (try? c.decode([String].self, forKey: .legacyMuscles)) ?? []
    }
}

// MARK: - Dashboard
struct DashboardData: Codable {
    let today: String
    /// Type choisi dans l'éditeur (heavy|moderate|light|recovery) ; nil = repos ou hors programme.
    let todaySessionType: String?
    /// Badge Séance : repos = aucune séance prévue ou type récupération (jamais deviné par le nom).
    var isRestToday: Bool { todaySessionType == nil || todaySessionType == "recovery" }
    /// Libellé français du type écrit par le serveur (Lourde, Modérée, Légère, Récupération) ; nil = aucun.
    let todaySessionTypeLabel: String?
    let week: Int
    let todayDate: String

    let alreadyLoggedToday: Bool
    let hasPartialLogs: Bool
    let completed: Bool
    let schedule: [String: String]
    let sessions: [String: SessionEntry]
    let goals: [String: GoalProgress]
    let fullProgram: [String: [String: SafeString]]
    let exerciseMuscleMetadata: [String: ExerciseMuscleMetadata]
    let nutritionTotals: NutritionTotals
    let nutritionSettings: NutritionSettings?
    /// Cible calorique adaptative (source unique : tdee.compute_target_calories()).
    /// `nil` si <7j de TDEE historique — anti-fantôme : afficher "—", pas un nombre inventé.
    let targetCalories: Int?
    let profile: UserProfile
    let totalWorkoutMinToday: Double?
    let hasEveningSession: Bool
    let eveningSessionName: String?
    let secondSessionCompleted: Bool
    /// Séance 2 à faire : PM au planning soir (serveur, jamais héritée du matin) ou exos
    /// poussés vers le soir, et pas encore faite. Règle unique Dashboard + onglet Séance.
    static func isSecondSessionPending(hasEveningSession: Bool, pushedCount: Int, completed: Bool) -> Bool {
        (hasEveningSession || pushedCount > 0) && !completed
    }
    var secondSessionPending: Bool {
        Self.isSecondSessionPending(hasEveningSession: hasEveningSession, pushedCount: pushedToEvening.count,
                                    completed: secondSessionCompleted)
    }
    let hasBonusSession: Bool
    let bonusSessionName: String?
    let bonusSessionCompleted: Bool
    /// Date de début du mésocycle (YYYY-MM-DD) — source serveur unique
    /// (programs.cycle_start_date). Remplace le @AppStorage local iOS.
    let cycleStartDate: String?
    /// Exos poussés matin→soir today (étape 3b, source unique backend).
    /// Remplace SeanceSplitStore.load(date: today) — même type/sémantique.
    let pushedToEvening: Set<String>
    /// Étape 4 — exos poussés vers bonus today. Même sémantique que pushedToEvening.
    let pushedToBonus: Set<String>
    /// {name: exercise_id} union des sessions du programme (cf. SeanceData.exerciseIds).
    let exerciseIds: [String: String]

    enum CodingKeys: String, CodingKey {
        case today, week
        case todaySessionType = "today_session_type"
        case todaySessionTypeLabel = "today_session_type_label"
        case todayDate = "today_date"
        case alreadyLoggedToday = "already_logged_today"
        case hasPartialLogs = "has_partial_logs"
        case completed
        case schedule, sessions, goals
        case fullProgram = "full_program"
        case exerciseMuscleMetadata = "exercise_muscle_metadata"
        case nutritionTotals = "nutrition_totals"
        case nutritionSettings = "nutrition_settings"
        case targetCalories = "target_calories"
        case profile
        case totalWorkoutMinToday = "total_workout_min_today"
        case hasEveningSession = "has_evening_session"
        case eveningSessionName = "evening_session_name"
        case secondSessionCompleted = "second_session_completed"
        case hasBonusSession = "has_bonus_session"
        case bonusSessionName = "bonus_session_name"
        case bonusSessionCompleted = "bonus_session_completed"
        case cycleStartDate = "cycle_start_date"
        case pushedToEvening = "pushed_to_evening"
        case pushedToBonus = "pushed_to_bonus"
        case exerciseIds = "exercise_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today               = try c.decode(String.self, forKey: .today)
        todaySessionType    = try c.decodeIfPresent(String.self, forKey: .todaySessionType)
        todaySessionTypeLabel = try c.decodeIfPresent(String.self, forKey: .todaySessionTypeLabel)
        week                = try c.decode(Int.self, forKey: .week)
        todayDate           = try c.decode(String.self, forKey: .todayDate)
        alreadyLoggedToday  = (try? c.decode(Bool.self, forKey: .alreadyLoggedToday)) ?? false
        hasPartialLogs      = (try? c.decode(Bool.self, forKey: .hasPartialLogs)) ?? false
        completed           = (try? c.decode(Bool.self, forKey: .completed)) ?? false
        schedule            = try c.decode([String: String].self, forKey: .schedule)
        sessions            = try c.decode([String: SessionEntry].self, forKey: .sessions)
        goals               = try c.decode([String: GoalProgress].self, forKey: .goals)
        fullProgram         = try c.decode([String: [String: SafeString]].self, forKey: .fullProgram)
        exerciseMuscleMetadata = (try? c.decode([String: ExerciseMuscleMetadata].self, forKey: .exerciseMuscleMetadata)) ?? [:]
        nutritionTotals     = try c.decode(NutritionTotals.self, forKey: .nutritionTotals)
        nutritionSettings   = try? c.decode(NutritionSettings.self, forKey: .nutritionSettings)
        targetCalories      = try? c.decode(Int.self, forKey: .targetCalories)
        profile             = try c.decode(UserProfile.self, forKey: .profile)
        totalWorkoutMinToday = try? c.decode(Double.self, forKey: .totalWorkoutMinToday)
        // Rétrocompatible : cache pré-fix Volet F → false/nil → comportement dashboard actuel.
        hasEveningSession      = (try? c.decode(Bool.self, forKey: .hasEveningSession)) ?? false
        eveningSessionName     = try? c.decode(String.self, forKey: .eveningSessionName)
        secondSessionCompleted = (try? c.decode(Bool.self, forKey: .secondSessionCompleted)) ?? false
        // Bonus session (décision D1 — citoyen de première classe). Rétrocompat cache pré-bonus.
        hasBonusSession        = (try? c.decode(Bool.self, forKey: .hasBonusSession)) ?? false
        bonusSessionName       = try? c.decode(String.self, forKey: .bonusSessionName)
        bonusSessionCompleted  = (try? c.decode(Bool.self, forKey: .bonusSessionCompleted)) ?? false
        cycleStartDate         = try? c.decode(String.self, forKey: .cycleStartDate)
        // Étape 3b — rétrocompat cache pré-3b.
        pushedToEvening        = Set((try? c.decode([String].self, forKey: .pushedToEvening)) ?? [])
        // Étape 4 — rétrocompat cache pré-4.
        pushedToBonus          = Set((try? c.decode([String].self, forKey: .pushedToBonus)) ?? [])
        exerciseIds            = (try? c.decode([String: String].self, forKey: .exerciseIds)) ?? [:]
    }
}

struct SessionSlot: Codable {
    let type: String       // "morning"|"evening"|"bonus"
    let label: String      // "AM"|"PM"|"Bonus"
    let rpe: Double?
    let durationMin: Double?

    enum CodingKeys: String, CodingKey {
        case type, label, rpe
        case durationMin = "duration_min"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type  = (try? c.decode(String.self, forKey: .type))  ?? ""
        label = (try? c.decode(String.self, forKey: .label)) ?? type

        func decodeDouble(_ key: CodingKeys) -> Double? {
            if let v = try? c.decode(Double.self, forKey: key) { return v }
            if let v = try? c.decode(Int.self, forKey: key) { return Double(v) }
            return nil
        }
        rpe         = decodeDouble(.rpe)
        durationMin = decodeDouble(.durationMin)
    }
}

struct SessionEntry: Codable {
    let exos: [String]?
    let rpe: Double?
    let comment: String?
    let loggedAt: String?
    let durationMin: Double?
    let energyPre: Int?
    let sessionVolume: Double?
    let totalReps: Int?
    let totalSets: Int?
    /// Nombre de slots agrégés ce jour (matin+soir+bonus). Backend garantit
    /// `session_count: len(entries)` sans fallback (analytics_stats.py:108).
    /// Un cache périmé pré-session_count décoderait en nil → le `try?` au niveau
    /// de StatsView.loadData() retombe sur un cache miss silencieux + refetch,
    /// pas de crash. Donc on garde requis ici pour aligner "fait = prévu" en slots.
    let sessionCount: Int
    let slots: [SessionSlot]?

    enum CodingKeys: String, CodingKey {
        case exos, rpe, comment, slots
        case loggedAt      = "logged_at"
        case durationMin   = "duration_min"
        case energyPre     = "energy_pre"
        case sessionVolume = "session_volume"
        case totalReps     = "total_reps"
        case totalSets     = "total_sets"
        case sessionCount  = "session_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exos = try? c.decode([String].self, forKey: .exos)
        comment = try? c.decode(String.self, forKey: .comment)
        loggedAt = try? c.decode(String.self, forKey: .loggedAt)
        slots = try? c.decode([SessionSlot].self, forKey: .slots)

        func decodeDouble(_ key: CodingKeys) -> Double? {
            if let v = try? c.decode(Double.self, forKey: key) { return v }
            if let v = try? c.decode(Int.self, forKey: key) { return Double(v) }
            if let s = try? c.decode(String.self, forKey: key) { return Double(s) }
            return nil
        }
        func decodeInt(_ key: CodingKeys) -> Int? {
            if let v = try? c.decode(Int.self, forKey: key) { return v }
            if let v = try? c.decode(Double.self, forKey: key) { return Int(v) }
            if let s = try? c.decode(String.self, forKey: key), let d = Double(s) { return Int(d) }
            return nil
        }

        rpe = decodeDouble(.rpe)
        durationMin = decodeDouble(.durationMin)
        sessionVolume = decodeDouble(.sessionVolume)
        energyPre = decodeInt(.energyPre)
        totalReps = decodeInt(.totalReps)
        totalSets = decodeInt(.totalSets)
        guard let count = decodeInt(.sessionCount) else {
            throw DecodingError.keyNotFound(CodingKeys.sessionCount, .init(
                codingPath: c.codingPath,
                debugDescription: "session_count is required (backend always emits it)"
            ))
        }
        sessionCount = count
    }
}

struct GoalProgress: Codable {
    let current: Double
    let goal: Double
    let achieved: Bool
}

// MARK: - Exercise Prescription
/// Clé `prescriptions_by_session` ({séance: {exercice: prescription}}), lue par SeanceData/SeanceSoirData.
enum PrescriptionsBySessionKey: String, CodingKey { case value = "prescriptions_by_session" }

/// Valeurs propres d'un exercice de séance (migration 111) : repos, RIR cible, bonus.
struct ProgramExerciseMeta: Codable, Equatable {
    let restSeconds: Int?
    let targetRirMin: Int?
    let targetRirMax: Int?
    let isOptional: Bool
    /// exercises.id (lecture seule) — identifie les composés de la rampe RIR même après renommage.
    let exerciseId: String?

    enum CodingKeys: String, CodingKey {
        case restSeconds = "rest_seconds", targetRirMin = "target_rir_min"
        case targetRirMax = "target_rir_max", isOptional = "is_optional", exerciseId = "exercise_id"
    }

    init(restSeconds: Int? = nil, targetRirMin: Int? = nil, targetRirMax: Int? = nil, isOptional: Bool = false,
         exerciseId: String? = nil) {
        self.restSeconds = restSeconds; self.targetRirMin = targetRirMin
        self.targetRirMax = targetRirMax; self.isOptional = isOptional; self.exerciseId = exerciseId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restSeconds  = try c.decodeIfPresent(Int.self, forKey: .restSeconds)
        targetRirMin = try c.decodeIfPresent(Int.self, forKey: .targetRirMin)
        targetRirMax = try c.decodeIfPresent(Int.self, forKey: .targetRirMax)
        isOptional   = try c.decodeIfPresent(Bool.self, forKey: .isOptional) ?? false
        exerciseId   = try c.decodeIfPresent(String.self, forKey: .exerciseId)
    }

    /// Repos effectif : celui de la séance, sinon celui de la bibliothèque (« selon besoin »).
    /// 0 conservé = « pas de repos » explicite : les minuteurs l'ignorent (secs > 0) et la durée
    /// estimée compte bien 0 s. Aucune valeur inventée.
    static func effectiveRest(session: Int?, library: Int?) -> Int? { session ?? library }

    /// « RIR 1–2 » / « RIR 2 » ; nil si pas de cible (bonus « Au choix », v4).
    var rirLabel: String? {
        guard let lo = targetRirMin, let hi = targetRirMax else { return nil }
        return lo == hi ? "RIR \(lo)" : "RIR \(lo)–\(hi)"
    }

    /// « S3 · RIR 0–1 » / « Décharge · RIR 3–4 » ; RIR prescrit seul sans mésocycle ; nil sans cible.
    func rirLabel(exercise: String, cycle: RirRamp.Cycle?) -> String? {
        guard let r = RirRamp.adjust(exercise, id: exerciseId, targetRirMin, targetRirMax, cycle: cycle) else { return nil }
        let rir = r.lo == r.hi ? "RIR \(r.lo)" : "RIR \(r.lo)–\(r.hi)"
        return [r.prefix, rir].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Rampe de RIR selon la semaine du mésocycle — affichage seul, la prescription en base ne change pas.
/// S1 +1 · S2 0 · S3+ −1 · décharge active +2. Plancher 1 pour les gros composés, 0 sinon.
enum RirRamp {
    /// Semaine (horloge serveur) + décharge active aujourd'hui.
    typealias Cycle = (week: Int, isDeload: Bool)

    /// exercises.id des 8 gros composés (plancher 1), résolus depuis le catalogue le 2026-12-14 :
    /// Back Squat, Barbell Good Morning, Bench Press, Deadlift, Incline Smith Machine Press,
    /// Overhead Press, Pull-Up, Romanian Deadlift. Un renommage garde l'id, donc le plancher.
    static let compoundIds: Set<String> = [
        "3b4b4a2f-4bf3-4526-bbaa-e4af98c0884a", "eb20250a-5db1-4acf-8fc8-da5b7314f896",
        "78d5bcfc-2142-4dbd-a432-cf7921cf6c99", "753adbf6-5828-4e48-8c4b-1afbf251866a",
        "46916740-5ca4-489f-97ab-47c84dd454a0", "b95a3324-7813-4d73-b0de-6e20867b0983",
        "e559c4a9-f67f-433e-83dd-8b8b4c916eeb", "10b42a6a-497c-42a9-a84a-45b2deacba3b",
    ]
    /// Repli seulement quand l'id manque (payload ancien / cache).
    static let compoundNames: Set<String> = [
        "Back Squat", "Deadlift", "Bench Press", "Romanian Deadlift", "Overhead Press",
        "Incline Smith Machine Press", "Pull-Up", "Barbell Good Morning",
    ]
    private static let logger = Logger(subsystem: "TrainingOS", category: "rir_ramp")

    static func isCompound(_ exercise: String, id: String?) -> Bool {
        if let id { return compoundIds.contains(id) }
        logger.warning("exercise_id absent pour \(exercise, privacy: .public) — composé identifié par nom")
        return compoundNames.contains(exercise)
    }

    static func offset(_ cycle: Cycle) -> Int {
        if cycle.isDeload { return 2 }
        switch cycle.week {
        case ...1: return 1
        case 2:    return 0
        default:   return -1
        }
    }

    /// nil = pas de RIR prescrit (rien à afficher, pas de décalage). prefix nil = pas de mésocycle.
    static func adjust(_ exercise: String, id: String?, _ lo: Int?, _ hi: Int?,
                       cycle: Cycle?) -> (prefix: String?, lo: Int, hi: Int)? {
        guard let lo, let hi else { return nil }
        guard let cycle else { return (nil, lo, hi) }
        let floor = isCompound(exercise, id: id) ? 1 : 0
        let shift = offset(cycle)
        return (cycle.isDeload ? "Décharge" : "S\(cycle.week)", max(floor, lo + shift), max(floor, hi + shift))
    }
}

/// Clé `exercise_meta` ({séance: {exercice: ProgramExerciseMeta}}), lue par SeanceData/SeanceSoirData.
enum ExerciseMetaKey: String, CodingKey { case value = "exercise_meta" }

struct ExercisePrescription: Codable {
    let sets: Int
    let repMin: Int
    let repMax: Int
    let note: String?

    enum CodingKeys: String, CodingKey {
        case sets, note
        case repMin = "rep_min"
        case repMax = "rep_max"
    }

    var label: String { "\(sets)×\(repMin)–\(repMax)" }

    /// Décharge active : séries réduites de la séance, même fourchette de reps (prescription,
    /// sinon schéma). nil si la fourchette est inconnue (aucune valeur inventée).
    static func deload(sets: Int, base: ExercisePrescription?, scheme: String,
                       note: String? = nil) -> ExercisePrescription? {
        guard let range = ExerciseCalculator.repRange(scheme: scheme, prescription: base) else { return nil }
        return ExercisePrescription(sets: sets, repMin: range.lowerBound, repMax: range.upperBound,
                                    note: note ?? "Décharge")
    }
}

// MARK: - Programs
struct ProgramInfo: Codable, Identifiable, Equatable {
    let id: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id, name
    }
}

// MARK: - Superset
struct SupersetEntry: Codable, Equatable, Hashable {
    let a: String
    let b: String
    let rest: Int?

    enum CodingKeys: String, CodingKey {
        case a = "A"
        case b = "B"
        case rest
    }
}

/// Repos d'un superset — source unique pour la Séance normale et le Day Composer.
/// A enchaîne sans repos ; B porte le repos configuré de la paire.
enum SupersetRest {
    static let defaultSeconds = 120
    static func secondMemberRest(_ rest: Int?) -> Int { rest ?? defaultSeconds }
}

// MARK: - Seance
struct MesocycleInfo: Codable {
    let week: Int
    let phase: String
    let phaseLabel: String
    let rpeTarget: String
    let note: String
    /// Doctrine 2026-11 : phase='deload' uniquement si deload_periods actif
    /// aujourd'hui (même prédicat que Stats/DNA). L'iOS lit ce champ au lieu
    /// de recalculer un deload calendaire local.
    let isDeloadToday: Bool

    enum CodingKeys: String, CodingKey {
        case week, phase, note
        case phaseLabel     = "phase_label"
        case rpeTarget      = "rpe_target"
        case isDeloadToday  = "is_deload_today"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        week          = try c.decode(Int.self,    forKey: .week)
        phase         = try c.decode(String.self, forKey: .phase)
        phaseLabel    = try c.decode(String.self, forKey: .phaseLabel)
        rpeTarget     = try c.decode(String.self, forKey: .rpeTarget)
        note          = try c.decode(String.self, forKey: .note)
        // Défaut false : rétrocompat cache pré-2026-11 (champ absent) → pas de
        // fantôme deload, le backend reste autoritaire pour la phase.
        isDeloadToday = try c.decodeIfPresent(Bool.self, forKey: .isDeloadToday) ?? false
    }
}

struct SeanceData: Codable {
    let today: String
    /// Type choisi dans l'éditeur (heavy|moderate|light|recovery) ; nil = repos ou hors programme.
    let todaySessionType: String?
    /// Écran spécial (RPE + commentaire) : séance récupération sans exercice à logger.
    var isRecoveryWithoutExercises: Bool {
        todaySessionType == "recovery" && (fullProgram[today] ?? [:]).isEmpty
    }
    let todayDate: String
    let alreadyLogged: Bool

    let schedule: [String: String]
    let fullProgram: [String: [String: SafeString]]
    let weights: [String: WeightData]
    let week: Int
    let mesocycle: MesocycleInfo?
    let inventoryTypes: [String: String]
    let inventoryTracking: [String: String]
    let inventoryUnilateral: [String: Bool]
    let inventoryRest: [String: Int]
    let inventoryHints: [String: String]
    let inventorySchemes: [String: String]
    let inventoryMuscleGroups: [String: String]
    let exerciseOrder: [String: [String]]
    let exerciseSupersets: [String: [String: SupersetEntry]]
    let prescriptions: [String: ExercisePrescription]?
    /// Valeurs propres des exercices DE CETTE SÉANCE (exercise_meta[today]) ; vide si absent.
    let exerciseMeta: [String: ProgramExerciseMeta]
    let exerciseSuggestions: [String: ProgressionSuggestion]?
    let loggedTodayNames: Set<String>
    /// Nom soir résolu (override manuel > héritage matin > nil). Backend calcule
    /// via get_today_evening(). Utilisé par les callers de SeanceSoirView pour
    /// passer le vrai nom soir au sheet sans deviner (cf. fix override).
    let eveningSessionName: String?
    /// Exos poussés matin→soir today (étape 3b, source unique backend). Remplace
    /// SeanceSplitStore.load(date: today). Décodé depuis le champ `pushed_to_evening`
    /// du payload. Défaut = Set vide si champ absent (rétrocompat cache pré-3b).
    let pushedToEvening: Set<String>
    /// Étape 4 — exos poussés vers bonus today. Même sémantique que pushedToEvening.
    let pushedToBonus: Set<String>
    /// {name: exercise_id UUID} — union de toutes les sessions du programme.
    /// SOURCE UNIQUE backend (même row exercises que le plan → clés identiques).
    /// iOS lit exerciseIds[name] au tap déplacer, envoie l'id au backend.
    /// Fail fast si nil au tap (doctrine — jamais de matching name→id à l'écrit).
    let exerciseIds: [String: String]

    enum CodingKeys: String, CodingKey {
        case today
        case todaySessionType = "today_session_type"
        case todayDate = "today_date"
        case alreadyLogged = "already_logged"
        case schedule
        case fullProgram = "full_program"
        case weights, week, mesocycle, prescriptions
        case inventoryTypes       = "inventory_types"
        case inventoryTracking    = "inventory_tracking"
        case inventoryUnilateral  = "inventory_unilateral"
        case inventoryRest        = "inventory_rest"
        case inventoryHints       = "inventory_hints"
        case inventorySchemes     = "inventory_schemes"
        case inventoryMuscleGroups = "inventory_muscle_groups"
        case exerciseOrder        = "exercise_order"
        case exerciseSupersets    = "exercise_supersets"
        case exerciseSuggestions  = "exercise_suggestions"
        case loggedTodayNames     = "logged_today_names"
        case eveningSessionName   = "evening_session_name"
        case pushedToEvening      = "pushed_to_evening"
        case pushedToBonus        = "pushed_to_bonus"
        case exerciseIds          = "exercise_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today              = try c.decode(String.self, forKey: .today)
        todaySessionType   = try c.decodeIfPresent(String.self, forKey: .todaySessionType)
        todayDate          = try c.decode(String.self, forKey: .todayDate)
        alreadyLogged      = try c.decode(Bool.self, forKey: .alreadyLogged)
        schedule           = try c.decode([String: String].self, forKey: .schedule)
        fullProgram        = try c.decode([String: [String: SafeString]].self, forKey: .fullProgram)
        weights            = try c.decode([String: WeightData].self, forKey: .weights)
        week               = try c.decode(Int.self, forKey: .week)
        mesocycle          = try? c.decode(MesocycleInfo.self, forKey: .mesocycle)
        inventoryTypes     = (try? c.decode([String: String].self, forKey: .inventoryTypes))    ?? [:]
        inventoryTracking  = (try? c.decode([String: String].self, forKey: .inventoryTracking)) ?? [:]
        inventoryUnilateral = (try? c.decode([String: Bool].self,  forKey: .inventoryUnilateral)) ?? [:]
        inventoryRest      = (try? c.decode([String: Int].self,    forKey: .inventoryRest))     ?? [:]
        inventoryHints     = (try? c.decode([String: String].self, forKey: .inventoryHints))    ?? [:]
        inventorySchemes   = (try? c.decode([String: String].self, forKey: .inventorySchemes))  ?? [:]
        inventoryMuscleGroups = (try? c.decode([String: String].self, forKey: .inventoryMuscleGroups)) ?? [:]
        exerciseOrder      = (try? c.decode([String: [String]].self, forKey: .exerciseOrder))   ?? [:]
        exerciseSupersets  = (try? c.decode([String: [String: SupersetEntry]].self, forKey: .exerciseSupersets)) ?? [:]
        // Prescriptions DE CETTE SÉANCE (prescriptions_by_session[today]). L'ancienne clé
        // `prescriptions` (indexée par nom, toutes séances confondues) n'est jamais lue :
        // un exercice présent dans deux séances y prenait la fourchette de l'autre.
        prescriptions      = (try? decoder.container(keyedBy: PrescriptionsBySessionKey.self)
            .decode([String: [String: ExercisePrescription]].self, forKey: .value))?[today]
        exerciseMeta      = (try? decoder.container(keyedBy: ExerciseMetaKey.self)
            .decode([String: [String: ProgramExerciseMeta]].self, forKey: .value))?[today] ?? [:]
        exerciseSuggestions = try? c.decode([String: ProgressionSuggestion].self, forKey: .exerciseSuggestions)
        loggedTodayNames   = Set((try? c.decode([String].self, forKey: .loggedTodayNames)) ?? [])
        pushedToEvening    = Set((try? c.decode([String].self, forKey: .pushedToEvening)) ?? [])
        pushedToBonus      = Set((try? c.decode([String].self, forKey: .pushedToBonus)) ?? [])
        exerciseIds        = (try? c.decode([String: String].self, forKey: .exerciseIds)) ?? [:]
        eveningSessionName = try? c.decode(String.self, forKey: .eveningSessionName)
    }

    init(today: String, todaySessionType: String? = nil, todayDate: String, alreadyLogged: Bool,
         schedule: [String: String], fullProgram: [String: [String: SafeString]],
         weights: [String: WeightData], week: Int, mesocycle: MesocycleInfo? = nil,
         inventoryTypes: [String: String], inventoryTracking: [String: String] = [:],
         inventoryUnilateral: [String: Bool] = [:],
         inventoryRest: [String: Int] = [:], inventoryHints: [String: String] = [:],
         inventorySchemes: [String: String] = [:],
         inventoryMuscleGroups: [String: String] = [:],
         exerciseOrder: [String: [String]], exerciseSupersets: [String: [String: SupersetEntry]] = [:],
         prescriptions: [String: ExercisePrescription]? = nil,
         exerciseMeta: [String: ProgramExerciseMeta] = [:],
         exerciseSuggestions: [String: ProgressionSuggestion]? = nil,
         loggedTodayNames: Set<String> = [],
         eveningSessionName: String? = nil,
         pushedToEvening: Set<String> = [],
         pushedToBonus: Set<String> = [],
         exerciseIds: [String: String] = [:]) {
        self.today               = today
        self.todaySessionType    = todaySessionType
        self.todayDate           = todayDate
        self.alreadyLogged       = alreadyLogged
        self.schedule            = schedule
        self.fullProgram         = fullProgram
        self.weights             = weights
        self.week                = week
        self.mesocycle           = mesocycle
        self.inventoryTypes      = inventoryTypes
        self.inventoryTracking   = inventoryTracking
        self.inventoryUnilateral = inventoryUnilateral
        self.inventoryRest       = inventoryRest
        self.inventoryHints      = inventoryHints
        self.inventorySchemes    = inventorySchemes
        self.inventoryMuscleGroups = inventoryMuscleGroups
        self.exerciseOrder       = exerciseOrder
        self.exerciseSupersets   = exerciseSupersets
        self.prescriptions       = prescriptions
        self.exerciseMeta        = exerciseMeta
        self.exerciseSuggestions = exerciseSuggestions
        self.loggedTodayNames    = loggedTodayNames
        self.eveningSessionName  = eveningSessionName
        self.pushedToEvening     = pushedToEvening
        self.pushedToBonus       = pushedToBonus
        self.exerciseIds         = exerciseIds
    }
}

struct SeanceSoirData: Codable {
    let hasEveningSession: Bool
    let today: String                 // alias backend de today_soir — évite rename côté WorkoutSeanceView (.today)
    let todaySoir: String?
    let todaySessionType: String?
    let todayDate: String
    let alreadyLogged: Bool
    let schedule: [String: String]
    let fullProgram: [String: [String: SafeString]]
    let weights: [String: WeightData]
    let week: Int
    let mesocycle: MesocycleInfo?
    let inventoryTypes: [String: String]
    let inventoryTracking: [String: String]
    let inventoryUnilateral: [String: Bool]
    let inventoryRest: [String: Int]
    let inventoryHints: [String: String]
    let inventorySchemes: [String: String]
    let inventoryMuscleGroups: [String: String]
    let exerciseOrder: [String: [String]]
    let exerciseSupersets: [String: [String: SupersetEntry]]
    let prescriptions: [String: ExercisePrescription]?
    /// Valeurs propres des exercices DE CETTE SÉANCE (exercise_meta[today]) ; vide si absent.
    let exerciseMeta: [String: ProgramExerciseMeta]
    let exerciseSuggestions: [String: ProgressionSuggestion]?
    let loggedTodayNames: Set<String>
    /// Étape 3b — cf. SeanceData.pushedToEvening. Même sémantique.
    let pushedToEvening: Set<String>
    /// Étape 4 — cf. SeanceData.pushedToBonus. Même sémantique.
    let pushedToBonus: Set<String>
    /// Étape 3b — cf. SeanceData.exerciseIds.
    let exerciseIds: [String: String]

    enum CodingKeys: String, CodingKey {
        case hasEveningSession = "has_evening_session"
        case today
        case todaySoir         = "today_soir"
        case todaySessionType  = "today_session_type"
        case todayDate         = "today_date"
        case alreadyLogged     = "already_logged"
        case schedule
        case fullProgram       = "full_program"
        case weights, week, mesocycle, prescriptions
        case inventoryTypes    = "inventory_types"
        case inventoryTracking = "inventory_tracking"
        case inventoryUnilateral = "inventory_unilateral"
        case inventoryRest     = "inventory_rest"
        case inventoryHints    = "inventory_hints"
        case inventorySchemes  = "inventory_schemes"
        case inventoryMuscleGroups = "inventory_muscle_groups"
        case exerciseOrder     = "exercise_order"
        case exerciseSupersets = "exercise_supersets"
        case exerciseSuggestions = "exercise_suggestions"
        case loggedTodayNames  = "logged_today_names"
        case pushedToEvening   = "pushed_to_evening"
        case pushedToBonus     = "pushed_to_bonus"
        case exerciseIds       = "exercise_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasEveningSession = (try? c.decode(Bool.self,               forKey: .hasEveningSession)) ?? false
        today             = (try? c.decode(String.self,             forKey: .today))             ?? ""
        todaySoir         =  try? c.decode(String.self,             forKey: .todaySoir)
        todaySessionType  = try c.decodeIfPresent(String.self, forKey: .todaySessionType)
        todayDate         = (try? c.decode(String.self,             forKey: .todayDate))         ?? ""
        alreadyLogged     = (try? c.decode(Bool.self,               forKey: .alreadyLogged))     ?? false
        schedule          = (try? c.decode([String: String].self,   forKey: .schedule))          ?? [:]
        fullProgram       = (try? c.decode([String: [String: SafeString]].self, forKey: .fullProgram)) ?? [:]
        weights           = (try? c.decode([String: WeightData].self, forKey: .weights))         ?? [:]
        week              = (try? c.decode(Int.self,                forKey: .week))              ?? 0
        mesocycle         = try? c.decode(MesocycleInfo.self, forKey: .mesocycle)
        inventoryTypes    = (try? c.decode([String: String].self,   forKey: .inventoryTypes))    ?? [:]
        inventoryTracking = (try? c.decode([String: String].self,   forKey: .inventoryTracking)) ?? [:]
        inventoryUnilateral = (try? c.decode([String: Bool].self,   forKey: .inventoryUnilateral)) ?? [:]
        inventoryRest     = (try? c.decode([String: Int].self,      forKey: .inventoryRest))     ?? [:]
        inventoryHints    = (try? c.decode([String: String].self,   forKey: .inventoryHints))    ?? [:]
        inventorySchemes  = (try? c.decode([String: String].self,   forKey: .inventorySchemes))  ?? [:]
        inventoryMuscleGroups = (try? c.decode([String: String].self, forKey: .inventoryMuscleGroups)) ?? [:]
        exerciseOrder     = (try? c.decode([String: [String]].self, forKey: .exerciseOrder))     ?? [:]
        exerciseSupersets = (try? c.decode([String: [String: SupersetEntry]].self, forKey: .exerciseSupersets)) ?? [:]
        // Prescriptions DE CETTE SÉANCE (prescriptions_by_session[today]). L'ancienne clé
        // `prescriptions` (indexée par nom, toutes séances confondues) n'est jamais lue :
        // un exercice présent dans deux séances y prenait la fourchette de l'autre.
        prescriptions     = (try? decoder.container(keyedBy: PrescriptionsBySessionKey.self)
            .decode([String: [String: ExercisePrescription]].self, forKey: .value))?[today]
        exerciseMeta      = (try? decoder.container(keyedBy: ExerciseMetaKey.self)
            .decode([String: [String: ProgramExerciseMeta]].self, forKey: .value))?[today] ?? [:]
        exerciseSuggestions = try? c.decode([String: ProgressionSuggestion].self, forKey: .exerciseSuggestions)
        loggedTodayNames  = Set((try? c.decode([String].self, forKey: .loggedTodayNames)) ?? [])
        pushedToEvening   = Set((try? c.decode([String].self, forKey: .pushedToEvening)) ?? [])
        pushedToBonus     = Set((try? c.decode([String].self, forKey: .pushedToBonus)) ?? [])
        exerciseIds       = (try? c.decode([String: String].self, forKey: .exerciseIds)) ?? [:]
    }

    /// Bridge L2 : recompose un SeanceData depuis le payload soir. eveningSessionName=nil
    /// (c'est le soir, pas de "soir d'après"). Retourne nil si early return backend
    /// (has_evening_session=false → today="") pour que la vue affiche l'état "Pas de séance".
    func asSeanceData() -> SeanceData? {
        guard hasEveningSession, !today.isEmpty else { return nil }
        return SeanceData(today: today, todaySessionType: todaySessionType, todayDate: todayDate,
                         alreadyLogged: alreadyLogged,
                         schedule: schedule, fullProgram: fullProgram, weights: weights,
                         week: week, mesocycle: mesocycle,
                         inventoryTypes: inventoryTypes, inventoryTracking: inventoryTracking,
                         inventoryUnilateral: inventoryUnilateral,
                         inventoryRest: inventoryRest, inventoryHints: inventoryHints,
                         inventorySchemes: inventorySchemes,
                         inventoryMuscleGroups: inventoryMuscleGroups,
                         exerciseOrder: exerciseOrder,
                         exerciseSupersets: exerciseSupersets,
                         prescriptions: prescriptions,
                         exerciseMeta: exerciseMeta,
                         exerciseSuggestions: exerciseSuggestions,
                         loggedTodayNames: loggedTodayNames,
                         eveningSessionName: nil,
                         pushedToEvening: pushedToEvening,
                         pushedToBonus: pushedToBonus,
                         exerciseIds: exerciseIds)
    }
}

/// Étape 4 — payload de GET /api/seance_bonus_data (route dédiée, calquée sur
/// api_seance_soir_data). Cas orphelin-compatible : hasBonusSession=false =
/// aucun exo déplacé + aucune session bonus DB → tout le reste absent du payload.
struct SeanceBonusData: Codable {
    let hasBonusSession: Bool
    let todayBonus: String?
    let todayDate: String
    let alreadyLogged: Bool
    let fullProgram: [String: [String: SafeString]]
    let weights: [String: WeightData]
    let week: Int
    let inventoryTypes: [String: String]
    let inventoryTracking: [String: String]
    let inventoryUnilateral: [String: Bool]
    let inventoryRest: [String: Int]
    let inventorySchemes: [String: String]
    let inventoryMuscleGroups: [String: String]
    let exerciseOrder: [String: [String]]
    let pushedToBonus: Set<String>
    let exerciseIds: [String: String]

    enum CodingKeys: String, CodingKey {
        case hasBonusSession = "has_bonus_session"
        case todayBonus      = "today_bonus"
        case todayDate       = "today_date"
        case alreadyLogged   = "already_logged"
        case fullProgram     = "full_program"
        case weights, week
        case inventoryTypes  = "inventory_types"
        case inventoryTracking = "inventory_tracking"
        case inventoryUnilateral = "inventory_unilateral"
        case inventoryRest   = "inventory_rest"
        case inventorySchemes = "inventory_schemes"
        case inventoryMuscleGroups = "inventory_muscle_groups"
        case exerciseOrder   = "exercise_order"
        case pushedToBonus   = "pushed_to_bonus"
        case exerciseIds     = "exercise_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasBonusSession = (try? c.decode(Bool.self,              forKey: .hasBonusSession)) ?? false
        todayBonus      =  try? c.decode(String.self,            forKey: .todayBonus)
        todayDate       = (try? c.decode(String.self,            forKey: .todayDate))       ?? ""
        alreadyLogged   = (try? c.decode(Bool.self,              forKey: .alreadyLogged))   ?? false
        fullProgram     = (try? c.decode([String: [String: SafeString]].self, forKey: .fullProgram)) ?? [:]
        weights         = (try? c.decode([String: WeightData].self, forKey: .weights))      ?? [:]
        week            = (try? c.decode(Int.self,               forKey: .week))            ?? 0
        inventoryTypes  = (try? c.decode([String: String].self,  forKey: .inventoryTypes))  ?? [:]
        inventoryTracking = (try? c.decode([String: String].self, forKey: .inventoryTracking)) ?? [:]
        inventoryUnilateral = (try? c.decode([String: Bool].self, forKey: .inventoryUnilateral)) ?? [:]
        inventoryRest   = (try? c.decode([String: Int].self,     forKey: .inventoryRest))   ?? [:]
        inventorySchemes = (try? c.decode([String: String].self, forKey: .inventorySchemes)) ?? [:]
        inventoryMuscleGroups = (try? c.decode([String: String].self, forKey: .inventoryMuscleGroups)) ?? [:]
        exerciseOrder   = (try? c.decode([String: [String]].self, forKey: .exerciseOrder))  ?? [:]
        pushedToBonus   = Set((try? c.decode([String].self, forKey: .pushedToBonus)) ?? [])
        exerciseIds     = (try? c.decode([String: String].self, forKey: .exerciseIds))     ?? [:]
    }
}

struct WeightData: Codable {
    var barWeight: Double? = nil
    let currentWeight: Double?
    let lastReps: String?
    let lastLogged: String?
    let history: [WeightHistoryEntry]?

    enum CodingKeys: String, CodingKey {
        case barWeight = "bar_weight"
        case currentWeight = "current_weight"
        case lastReps = "last_reps"
        case lastLogged = "last_logged"
        case history
    }
}

struct WeightHistoryEntry: Codable {
    let date: String?
    let weight: Double?         // average weight across sets
    let reps: String?
    let note: String?           // progression action note (+2.5, stagné…)
    let sessionNotes: String?   // user-written note for this session
    let oneRM: Double?
    let sets: [SetEntry]?       // raw per-set data
    let exerciseVolume: Double? // total volume for this exercise entry
    /// Session d'origine de ce log ("morning" | "evening" | "bonus").
    /// Ajouté 2026-07-20 pour permettre à restoreLogResults matin de filtrer
    /// contre un log soir plus riche du même jour (le tri backend privilégie
    /// la row avec le plus de sets, indistinctement matin/soir). Optionnel :
    /// backward-compat avec caches anciens et anciens builds serveur.
    let sessionType: String?
    /// Équipement (variante) de ce log, envoyé par l'app depuis le lot 1 (migration 127/129).
    /// nil = log sans contexte (avant le 13 décembre 2026) ou équipement inconnu.
    let weightType: String?

    struct SetEntry: Codable {
        let weight: Double
        let reps: String
        let totalWeight: Double?
        let setVolume: Double?
        let rir: Int?
        let rpe: Double?

        enum CodingKeys: String, CodingKey {
            case weight, reps, rir, rpe
            case totalWeight = "total_weight"
            case setVolume   = "set_volume"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            weight = (try? c.decode(Double.self, forKey: .weight))
                ?? (try? c.decode(Int.self, forKey: .weight)).map(Double.init)
                ?? 0
            if let r = try? c.decode(String.self, forKey: .reps) {
                reps = r
            } else if let r = try? c.decode(Int.self, forKey: .reps) {
                reps = String(r)
            } else if let r = try? c.decode(Double.self, forKey: .reps) {
                reps = String(Int(r))
            } else {
                reps = ""
            }
            totalWeight = (try? c.decode(Double.self, forKey: .totalWeight))
                ?? (try? c.decode(Int.self, forKey: .totalWeight)).map(Double.init)
            setVolume = (try? c.decode(Double.self, forKey: .setVolume))
                ?? (try? c.decode(Int.self, forKey: .setVolume)).map(Double.init)
            rir = (try? c.decode(Int.self, forKey: .rir))
                ?? (try? c.decode(Double.self, forKey: .rir)).map(Int.init)
            rpe = (try? c.decode(Double.self, forKey: .rpe))
                ?? (try? c.decode(Int.self, forKey: .rpe)).map(Double.init)
        }
    }

    enum CodingKeys: String, CodingKey {
        case date, weight, reps, note, sets
        case oneRM          = "1rm"
        case exerciseVolume = "exercise_volume"
        case sessionNotes   = "notes"
        case sessionType    = "session_type"
        case weightType     = "weight_type"
    }
}

// MARK: - HIIT
struct HIITEntry: Codable, Identifiable {
    let id: String
    let date: String?
    let sessionType: String?
    let rounds: Int?
    let workTime: Int?
    let restTime: Int?
    let rpe: Double?
    let notes: String?

    init(
        id: String = UUID().uuidString,
        date: String?, sessionType: String?, rounds: Int?,
        workTime: Int?, restTime: Int?, rpe: Double?, notes: String?
    ) {
        self.id          = id
        self.date        = date
        self.sessionType = sessionType
        self.rounds      = rounds
        self.workTime    = workTime
        self.restTime    = restTime
        self.rpe         = rpe
        self.notes       = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date        = try c.decodeIfPresent(String.self,  forKey: .date)
        sessionType = try c.decodeIfPresent(String.self,  forKey: .sessionType)
        rounds      = try c.decodeIfPresent(Int.self,     forKey: .rounds)
        workTime    = try c.decodeIfPresent(Int.self,     forKey: .workTime)
        restTime    = try c.decodeIfPresent(Int.self,     forKey: .restTime)
        rpe         = try c.decodeIfPresent(Double.self,  forKey: .rpe)
        notes       = try c.decodeIfPresent(String.self,  forKey: .notes)
        id          = UUID().uuidString
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(date,        forKey: .date)
        try c.encodeIfPresent(sessionType, forKey: .sessionType)
        try c.encodeIfPresent(rounds,      forKey: .rounds)
        try c.encodeIfPresent(workTime,    forKey: .workTime)
        try c.encodeIfPresent(restTime,    forKey: .restTime)
        try c.encodeIfPresent(rpe,         forKey: .rpe)
        try c.encodeIfPresent(notes,       forKey: .notes)
    }

    enum CodingKeys: String, CodingKey {
        case date, rounds, rpe, notes
        case sessionType = "session_type"
        case workTime    = "work_time"
        case restTime    = "rest_time"
    }
}

// MARK: - Equipment Conversion

enum EquipmentConversion: Equatable {
    case dumbbellToBarbell
    case barbellToDumbbell
    case machineToFree
    case freeToMachine
    case sameType

    init(from originalType: String, to replacementType: String) {
        let dumbbell  = Set(["dumbbell"])
        let barbell   = Set(["barbell", "ez_bar"])
        let machine   = Set(["machine"])
        let freeTypes = Set(["barbell", "ez_bar", "dumbbell", "cable_single", "cable_double", "bodyweight"])
        switch (originalType, replacementType) {
        case let (a, b) where dumbbell.contains(a)  && barbell.contains(b):   self = .dumbbellToBarbell
        case let (a, b) where barbell.contains(a)   && dumbbell.contains(b):  self = .barbellToDumbbell
        case let (a, b) where machine.contains(a)   && freeTypes.contains(b): self = .machineToFree
        case let (a, b) where freeTypes.contains(a) && machine.contains(b):   self = .freeToMachine
        default: self = .sameType
        }
    }

    /// Returns an estimated converted weight, or nil when types are not comparable.
    /// All cross-equipment conversions are estimates — never use for progression decisions.
    /// Progression is always tracked per (exercise, equipment) pair.
    func convert(_ weight: Double) -> Double? {
        switch self {
        case .dumbbellToBarbell:
            // Dumbbells demand ~15% more stabilisation effort than a barbell.
            // Applying a 0.85 correction yields a more realistic barbell equivalent.
            return (weight * 2) * 0.85
        case .barbellToDumbbell:
            return (weight / 2) * (1.0 / 0.85)
        default:
            return nil
        }
    }

    /// True for any conversion that is an estimate (not an exact equivalence).
    var isEstimate: Bool {
        self != .sameType
    }

    var requiresWarning: Bool {
        self == .machineToFree || self == .freeToMachine
    }

    /// User-facing note explaining conversion limitations.
    var conversionNote: String? {
        switch self {
        case .dumbbellToBarbell:
            return "Estimation — les haltères exigent plus de stabilisation que la barre"
        case .barbellToDumbbell:
            return "Estimation — barre et haltères ne sont pas directement comparables"
        case .machineToFree, .freeToMachine:
            return "Conversion impossible — patterns neuromusculaires différents"
        default:
            return nil
        }
    }
}

// MARK: - Body Weight
struct BodyWeightEntry: Codable, Identifiable {
    var id: String { date }
    let date: String
    let weight: Double
    let bodyFat: Double?
    let waistCm: Double?
    let neckCm: Double?
    let armsCm: Double?
    let chestCm: Double?
    let thighsCm: Double?
    let hipsCm: Double?

    enum CodingKeys: String, CodingKey {
        case date
        case weight   = "poids"
        case bodyFat  = "body_fat"
        case waistCm  = "waist_cm"
        case neckCm   = "neck_cm"
        case armsCm   = "arms_cm"
        case chestCm  = "chest_cm"
        case thighsCm = "thighs_cm"
        case hipsCm   = "hips_cm"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date     = try c.decode(String.self, forKey: .date)
        weight   = (try? c.decode(Double.self, forKey: .weight))
                ?? Double((try? c.decode(String.self, forKey: .weight)) ?? "")
                ?? 0
        bodyFat  = Self.decodeOptionalDouble(c, key: .bodyFat)
        waistCm  = Self.decodeOptionalDouble(c, key: .waistCm)
        neckCm   = Self.decodeOptionalDouble(c, key: .neckCm)
        armsCm   = Self.decodeOptionalDouble(c, key: .armsCm)
        chestCm  = Self.decodeOptionalDouble(c, key: .chestCm)
        thighsCm = Self.decodeOptionalDouble(c, key: .thighsCm)
        hipsCm   = Self.decodeOptionalDouble(c, key: .hipsCm)
    }

    private static func decodeOptionalDouble(
        _ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys
    ) -> Double? {
        if let v = try? c.decodeIfPresent(Double.self, forKey: key) { return v }
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }
}

// MARK: - Cardio Metrics
struct CardioMetrics: Codable {
    let vo2maxEstimated: Double?
    let vo2maxCategory: String?
    let vo2maxTrend: String?
    let thresholdPaceMinPerKm: String?
    let fcZones: FCZones?
    let hrSource: String?
    let zoneDistribution: [String: Double]?
    let acwrCardio: CardioACWR?
    let paceZones: PaceZones?
    let bestPaceSecPerKm: Double?
    let guides: CardioGuides?
    let dataCoverage: CardioCoverage?

    enum CodingKeys: String, CodingKey {
        case vo2maxEstimated     = "vo2max_estimated"
        case vo2maxCategory      = "vo2max_category"
        case vo2maxTrend         = "vo2max_trend"
        case thresholdPaceMinPerKm = "threshold_pace_min_per_km"
        case fcZones             = "fc_zones"
        case hrSource            = "hr_source"
        case zoneDistribution    = "zone_distribution"
        case acwrCardio          = "acwr_cardio"
        case paceZones           = "pace_zones"
        case bestPaceSecPerKm    = "best_pace_sec_per_km"
        case guides
        case dataCoverage        = "data_coverage"
    }
}

struct FCZones: Codable {
    let maxHr: Int
    let zone1: [Int]
    let zone2: [Int]
    let zone3: [Int]
    let zone4: [Int]
    let zone5: [Int]
    enum CodingKeys: String, CodingKey {
        case maxHr = "max_hr"
        case zone1, zone2, zone3, zone4, zone5
    }
}

struct CardioACWR: Codable {
    let ratio: Double
    let acuteLoad: Double
    let chronicLoad: Double
    let zone: String
    enum CodingKeys: String, CodingKey {
        case ratio, zone
        case acuteLoad   = "acute_load"
        case chronicLoad = "chronic_load"
    }
}

struct PaceZones: Codable {
    let easy: String
    let moderate: String
    let tempo: String
    let threshold: String
    let race: String
}

struct CardioGuides: Codable {
    let vo2max: String
    let threshold: String
    let acwr: String
    let zones: String
    let pace: String
}

struct CardioCoverage: Codable {
    let hasFc: Bool
    let hasPace: Bool
    let sessions30d: Int
    let vo2maxSessions: Int
    let hrSource: String
    enum CodingKeys: String, CodingKey {
        case hasFc          = "has_fc"
        case hasPace        = "has_pace"
        case sessions30d    = "sessions_30d"
        case vo2maxSessions = "vo2max_sessions"
        case hrSource       = "hr_source"
    }
}

// MARK: - Unified Cardio History
enum UnifiedCardioEntry: Identifiable {
    case cardio(CardioEntry)
    case hiit(HIITEntry)

    var id: String {
        switch self {
        case .cardio(let e): return "cardio-\(e.id)"
        case .hiit(let e):   return "hiit-\(e.id)"
        }
    }

    var date: String? {
        switch self {
        case .cardio(let e): return e.date
        case .hiit(let e):   return e.date
        }
    }
}

// MARK: - Cardio
struct CardioEntry: Codable, Identifiable {
    let id: String
    let date: String?
    let type: String?
    let durationMin: Double?
    let distanceKm: Double?
    let avgPace: String?
    let avgHr: Double?
    let cadence: Double?
    let calories: Double?
    let rpe: Double?
    let notes: String?
    // GPS tracking fields (nullable — historical entries unaffected)
    let startTime: String?
    let endTime: String?
    let paceAvgSeconds: Int?
    let gpsPoints: [[String: Double]]?
    let coachNote: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date           = try c.decodeIfPresent(String.self,             forKey: .date)
        type           = try c.decodeIfPresent(String.self,             forKey: .type)
        durationMin    = try c.decodeIfPresent(Double.self,             forKey: .durationMin)
        distanceKm     = try c.decodeIfPresent(Double.self,             forKey: .distanceKm)
        avgPace        = try c.decodeIfPresent(String.self,             forKey: .avgPace)
        avgHr          = try c.decodeIfPresent(Double.self,             forKey: .avgHr)
        cadence        = try c.decodeIfPresent(Double.self,             forKey: .cadence)
        calories       = try c.decodeIfPresent(Double.self,             forKey: .calories)
        rpe            = try c.decodeIfPresent(Double.self,             forKey: .rpe)
        notes          = try c.decodeIfPresent(String.self,             forKey: .notes)
        startTime      = try c.decodeIfPresent(String.self,             forKey: .startTime)
        endTime        = try c.decodeIfPresent(String.self,             forKey: .endTime)
        paceAvgSeconds = try c.decodeIfPresent(Int.self,                forKey: .paceAvgSeconds)
        gpsPoints      = try c.decodeIfPresent([[String: Double]].self, forKey: .gpsPoints)
        coachNote      = try c.decodeIfPresent(String.self,             forKey: .coachNote)
        id             = UUID().uuidString
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(date,           forKey: .date)
        try c.encodeIfPresent(type,           forKey: .type)
        try c.encodeIfPresent(durationMin,    forKey: .durationMin)
        try c.encodeIfPresent(distanceKm,     forKey: .distanceKm)
        try c.encodeIfPresent(avgPace,        forKey: .avgPace)
        try c.encodeIfPresent(avgHr,          forKey: .avgHr)
        try c.encodeIfPresent(cadence,        forKey: .cadence)
        try c.encodeIfPresent(calories,       forKey: .calories)
        try c.encodeIfPresent(rpe,            forKey: .rpe)
        try c.encodeIfPresent(notes,          forKey: .notes)
        try c.encodeIfPresent(startTime,      forKey: .startTime)
        try c.encodeIfPresent(endTime,        forKey: .endTime)
        try c.encodeIfPresent(paceAvgSeconds, forKey: .paceAvgSeconds)
        try c.encodeIfPresent(gpsPoints,      forKey: .gpsPoints)
        try c.encodeIfPresent(coachNote,      forKey: .coachNote)
    }

    enum CodingKeys: String, CodingKey {
        case date, type, rpe, notes, cadence, calories
        case durationMin     = "duration_min"
        case distanceKm      = "distance_km"
        case avgPace         = "avg_pace"
        case avgHr           = "avg_hr"
        case startTime       = "start_time"
        case endTime         = "end_time"
        case paceAvgSeconds  = "pace_avg_seconds"
        case gpsPoints       = "gps_points"
        case coachNote       = "coach_note"
    }
}

// MARK: - Exercise Log (Seance logging)
struct ExerciseLog: Codable, Identifiable {
    var id = UUID()
    let name: String
    var sets: [SetEntry]

    enum CodingKeys: String, CodingKey {
        case name, sets
    }
}

struct SetEntry: Codable, Identifiable {
    var id = UUID()
    var weight: Double
    var reps: Int

    enum CodingKeys: String, CodingKey {
        case weight, reps
    }
}

// MARK: - Historique
struct HistoriqueSession: Identifiable {
    let id: String
    let date: String
    let entry: SessionEntry
}

// MARK: - Stats Expansion Models

struct WeeklyTonnageEntry: Codable, Identifiable {
    var id: String { weekStart }
    let weekStart: String
    let totalVolume: Double
    let sessionCount: Int

    enum CodingKeys: String, CodingKey {
        case weekStart    = "week_start"
        case totalVolume  = "total_volume"
        case sessionCount = "session_count"
    }
}

struct OneRMPoint: Codable, Identifiable {
    var id: String { date }
    let date: String
    let oneRM: Double

    enum CodingKeys: String, CodingKey {
        case date
        case oneRM = "one_rm"
    }
}

struct HIITCompletionEntry: Codable, Identifiable {
    var id: String { date + (sessionType ?? "") }
    let date: String
    let sessionType: String?
    let roundsPlanned: Int
    let roundsCompleted: Int
    let rate: Double
    let rpe: Double?

    enum CodingKeys: String, CodingKey {
        case date, rate, rpe
        case sessionType     = "session_type"
        case roundsPlanned   = "rounds_planned"
        case roundsCompleted = "rounds_completed"
    }
}

/// Checklist state is independent of performed workout evidence.
enum WorkoutCompletion {
    static func tracks(_ tracking: String?) -> Bool { tracking != "mobility" }

    static func trackedNames(_ names: [String], tracking: [String: String]) -> [String] {
        names.filter { tracks(tracking[$0]) }
    }

    static func performed(_ results: [String: ExerciseLogResult], tracking: [String: String] = [:]) -> [String: ExerciseLogResult] {
        results.filter { tracks($0.value.trackingType) && tracks(tracking[$0.value.name]) }
    }

    static func missing(_ names: [String], results: [String: ExerciseLogResult], tracking: [String: String]) -> [String] {
        trackedNames(names, tracking: tracking).filter { results[$0] == nil }
    }
}

// MARK: - Mésocycle (lot 4) — GET /api/mesocycle, horloge unique serveur

/// État du mésocycle calculé par le serveur (utils._resolve_cycle_start) : semaine et
/// phase, décharge active / planifiée, suggestion de décharge sur les signaux existants.
/// L'app n'a plus d'horloge propre.
struct MesocycleState: Codable, Equatable {
    struct Cycle: Codable, Equatable {
        let start: String
        let week: Int
        let phase: String
        let phaseLabel: String
        let rpeTarget: String?
        let note: String?
        let isDeloadToday: Bool

        enum CodingKeys: String, CodingKey {
            case start, week, phase, note
            case phaseLabel = "phase_label", rpeTarget = "rpe_target", isDeloadToday = "is_deload_today"
        }
    }

    struct Window: Codable, Equatable {
        let start: String
        let end: String
    }

    struct Deload: Codable, Equatable {
        let active: Window?
        let planned: Window?
    }

    struct Signal: Codable, Equatable, Identifiable {
        let key: String
        let label: String
        let value: Double?
        let threshold: String?
        let active: Bool
        let detail: [String]?
        var id: String { key }
    }

    struct Suggestion: Codable, Equatable {
        let suggested: Bool
        let signals: [Signal]
    }

    let today: String
    /// nil = pas de mésocycle (aucune date de début : rien d'inventé).
    let cycle: Cycle?
    let deload: Deload
    let suggestion: Suggestion

    /// « 7 déc. » depuis une date ISO, pour « Décharge planifiée du … au … ».
    static func shortDate(_ iso: String) -> String {
        guard let date = DateFormatter.isoDate.date(from: iso) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.timeZone = DateFormatter.isoDate.timeZone
        f.dateFormat = "d MMM"
        return f.string(from: date)
    }
}
