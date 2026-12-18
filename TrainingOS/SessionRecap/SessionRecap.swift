import Foundation
import os

private let recapLogger = Logger(subsystem: "TrainingOS", category: "session_recap")

// MARK: - Récap de séance : données de GET /api/session_recap (api/session_recap.py)
//
// Tout est calculé, jugé et rédigé par le serveur (e1RM, records, titres, verdict, comparatif) ;
// iOS décode et affiche. Seuls les muscles (barres, silhouette) sont associés ici, depuis les
// métadonnées musculaires du dashboard. Une donnée absente = champ nil = élément masqué.

struct RecapSet: Equatable, Decodable {
    let weight: Double   // lbs, charge totale
    let reps: Int        // reps, ou secondes pour un chronométré ; 0 si sans objet
    let rir: Int?
    var distance: Int? = nil  // porté : mètres
    var left: Int? = nil      // chronométré unilatéral : secondes côté gauche (si enregistré)
    var right: Int? = nil     // … côté droit
}

enum RecapTrend: String, Equatable, Decodable { case up, stable, down }

enum RecapEffort: Equatable, Decodable {
    case rir(Double), rpe(Double)
    private enum K: String, CodingKey { case kind, value }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let v = try c.decode(Double.self, forKey: .value)
        self = try c.decode(String.self, forKey: .kind) == "rir" ? .rir(v) : .rpe(v)
    }
}

struct RecapRecord: Equatable, Decodable {
    enum Kind: String, Equatable, Decodable { case weight, reps }
    let kind: Kind
    let exercise: String
    let weight: Double
    let reps: Int
    let gainLbs: Double?
    let previousWeight: Double
    let previousReps: Int
    let previousDate: String
    enum CodingKeys: String, CodingKey {
        case kind, exercise, weight, reps
        case gainLbs = "gain_lbs", previousWeight = "previous_weight"
        case previousReps = "previous_reps", previousDate = "previous_date"
    }
}

/// Séries d'un même équipement ; `equipment` nil = ancien log sans équipement enregistré.
struct RecapEquipmentGroup: Equatable, Decodable {
    let equipment: String?
    let sets: [RecapSet]
}

extension RecapExerciseLine {
    /// Un groupe par équipement ; serveur sans regroupement = toutes les séries, sans étiquette.
    /// Mobilité / protocole : « Fait », sans équipement.
    var displayGroups: [RecapEquipmentGroup] {
        guard !["mobility", "protocol"].contains(tracking), let groups = equipmentGroups, !groups.isEmpty else {
            return [RecapEquipmentGroup(equipment: nil, sets: todaySets)]
        }
        return groups
    }
}

struct RecapExerciseLine: Equatable, Decodable {
    let name: String
    let tracking: String
    let isBonus: Bool
    let todaySets: [RecapSet]
    let setCount: Int
    let lastTimeSets: [RecapSet]?
    let title: String?        // « +20 lb », « −1 rep », « Nouveau » ; nil = exercice non chargé
    let subtitle: String?     // ex. « 12 → 8 reps, bas de ta fourchette : normal après une hausse »
    let trend: RecapTrend?    // rouge (down) seulement sur régression e1RM (serveur)
    let curve: [Double]       // 1RM estimé, chronologique, aujourd'hui en dernier
    /// Séries par équipement (lot 3.3). nil = réponse en cache d'avant : `todaySets` sans équipement.
    let equipmentGroups: [RecapEquipmentGroup]?
    /// Équipement auquel se rapportent titre, « dernière fois » et courbe.
    let comparedEquipment: String?
    var isNew: Bool { title != nil && lastTimeSets == nil }
    enum CodingKeys: String, CodingKey {
        case name, tracking, title, subtitle, trend, curve
        case isBonus = "is_bonus", todaySets = "sets", setCount = "set_count", lastTimeSets = "last_sets"
        case equipmentGroups = "equipment_groups", comparedEquipment = "compared_equipment"
    }
}

struct RecapMuscleLine: Equatable {
    let muscle: String
    let sets: Int
}

struct RecapComparisonRow: Equatable, Decodable {
    enum Kind: String, Equatable, Decodable { case volume, sets, duration, effort }
    let kind: Kind
    let previous: Double
    let today: Double
    let effortIsRIR: Bool
    private enum K: String, CodingKey { case kind, previous, today, effortKind = "effort_kind" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        previous = try c.decode(Double.self, forKey: .previous)
        today = try c.decode(Double.self, forKey: .today)
        effortIsRIR = try c.decodeIfPresent(String.self, forKey: .effortKind) == "rir"
    }
}

struct RecapComparison: Equatable, Decodable {
    let previousDate: String
    let rows: [RecapComparisonRow]
    let volumeOnCommonExercises: Bool
    let setsOnCommonExercises: Bool
    enum CodingKeys: String, CodingKey {
        case rows
        case previousDate = "previous_date", volumeOnCommonExercises = "volume_on_common_exercises"
        case setsOnCommonExercises = "sets_on_common_exercises"
    }
}

struct SessionRecap: Equatable, Decodable {
    let sessionName: String
    let date: String
    let volume: Double?
    let volumeDeltaPct: Double?
    let volumeDeltaOnCommonExercises: Bool
    let durationMin: Double?
    let setCount: Int
    let exerciseCount: Int
    let bonusCount: Int
    let effort: RecapEffort?
    let records: [RecapRecord]
    let exercises: [RecapExerciseLine]
    let comparison: RecapComparison?
    let verdictTitle: String?
    let verdictSubtitle: String
    // Associés côté iOS (métadonnées musculaires) : `withMuscles`. Vide = section masquée.
    var muscles: [RecapMuscleLine] = []
    var zoneSets: [MuscleZone: Int] = [:]
    var musclesWithoutZone: [String] = []
    /// Heure de la réponse mise en cache quand le réseau a échoué ; nil = réponse fraîche.
    var cachedAt: Date? = nil

    private struct Verdict: Decodable { let title: String; let subtitle: String }
    private enum K: String, CodingKey {
        case date, volume, effort, records, exercises, comparison, verdict
        case sessionName = "session_name", volumeDeltaPct = "volume_delta_pct"
        case volumeDeltaOnCommon = "volume_delta_on_common_exercises", durationMin = "duration_min"
        case setCount = "set_count", exerciseCount = "exercise_count", bonusCount = "bonus_count"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        sessionName = try c.decode(String.self, forKey: .sessionName)
        date = try c.decode(String.self, forKey: .date)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume)
        volumeDeltaPct = try c.decodeIfPresent(Double.self, forKey: .volumeDeltaPct)
        volumeDeltaOnCommonExercises = try c.decode(Bool.self, forKey: .volumeDeltaOnCommon)
        durationMin = try c.decodeIfPresent(Double.self, forKey: .durationMin)
        setCount = try c.decode(Int.self, forKey: .setCount)
        exerciseCount = try c.decode(Int.self, forKey: .exerciseCount)
        bonusCount = try c.decode(Int.self, forKey: .bonusCount)
        effort = try c.decodeIfPresent(RecapEffort.self, forKey: .effort)
        records = try c.decode([RecapRecord].self, forKey: .records)
        exercises = try c.decode([RecapExerciseLine].self, forKey: .exercises)
        comparison = try c.decodeIfPresent(RecapComparison.self, forKey: .comparison)
        let verdict = try c.decodeIfPresent(Verdict.self, forKey: .verdict)
        verdictTitle = verdict?.title
        verdictSubtitle = verdict?.subtitle ?? ""
    }

    /// Barres et silhouette : séries faites par muscle principal (métadonnées du dashboard).
    func withMuscles(_ metadata: [String: ExerciseMuscleMetadata]) -> SessionRecap {
        var out = self
        var counts: [String: Int] = [:]
        var zones: [MuscleZone: Int] = [:]
        var withoutZone: Set<String> = []
        for e in exercises where e.setCount > 0 {
            guard let muscle = RecapFormat.primaryMuscle(metadata[e.name]) else { continue }
            counts[muscle, default: 0] += e.setCount
            if let zone = MuscleMapper.primaryZone(metadata[e.name]) { zones[zone, default: 0] += e.setCount }
            else { withoutZone.insert(muscle) }
        }
        out.muscles = counts.map { RecapMuscleLine(muscle: $0.key, sets: $0.value) }
            .sorted { ($0.sets, $1.muscle) > ($1.sets, $0.muscle) }
        out.zoneSets = zones
        out.musclesWithoutZone = withoutZone.sorted()
        if !out.musclesWithoutZone.isEmpty {
            recapLogger.warning("silhouette : muscles sans zone \(out.musclesWithoutZone.joined(separator: ", "), privacy: .public) (barres seules)")
        }
        return out
    }
}

// MARK: - Nom de séance canonique (sans jour de semaine ; données stockées inchangées)

/// RÈGLE UNIQUE, identique au serveur (api/session_names.py canonical_session_name) ; cas
/// partagés dans tests/fixtures/session_name_canonical.json (pytest + XCTest).
enum SessionNameFormat {
    private static let weekdays: Set<String> = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]

    /// « Vendredi Pull B » / « Lundi AM — Push A » → « Pull B » / « Push A ».
    /// Un nom réduit au jour (« Lundi », « Lundi AM ») reste tel quel.
    static func display(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.firstMatch(of: #/^(\S+)\s+([\s\S]+)$/#),
              weekdays.contains(String(match.1).lowercased()),
              !["AM", "PM"].contains(String(match.2).uppercased()) else { return trimmed }
        let rest = String(match.2)
            .replacing(#/^(?:(?:AM|PM)\s*[—–-]|[—–-])\s*/#.ignoresCase(), with: "", maxReplacements: 1)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? trimmed : rest
    }
}

// MARK: - Demain (planning effectif)

/// Séance du lendemain = planning effectif (hebdo + changements datés) du programme actif,
/// via `DashboardPlan.morning(on:)` — même résolution serveur que Séance et le dashboard.
/// Calculé depuis `todayDate` du payload (pas l'heure de l'appareil).
struct TomorrowPlan: Equatable {
    enum Kind: Equatable { case session(name: String, exerciseCount: Int), rest }
    let kind: Kind
    let weekday: String   // « MAR »
    let day: Int          // 1

    /// nil = planning inconnu (pas de planning actif chargé, date illisible) → carte masquée.
    static func resolve(todayDate: String, plan: DashboardPlan?) -> TomorrowPlan? {
        guard let plan, plan.programme.isActive, let today = DateFormatter.isoDate.date(from: todayDate),
              let tomorrow = Calendar.mtl.date(byAdding: .day, value: 1, to: today) else { return nil }
        let weekday = TrainingDoctrine.dayName(on: tomorrow).uppercased()
        let day = Calendar.mtl.component(.day, from: tomorrow)
        let name = plan.morning(on: tomorrow)
        guard name != "Repos", let exercises = plan.programme.full_program[name] else {
            return TomorrowPlan(kind: .rest, weekday: weekday, day: day)
        }
        return TomorrowPlan(kind: .session(name: name, exerciseCount: exercises.count), weekday: weekday, day: day)
    }
}
