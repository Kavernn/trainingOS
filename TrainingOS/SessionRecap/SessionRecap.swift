import Foundation
import os

private let recapLogger = Logger(subsystem: "TrainingOS", category: "session_recap")

// MARK: - Lot 2 — modèle de récap unique (fonctions pures, aucune valeur inventée)
//
// Entrées : logs du jour (local, fiable hors ligne) + historique data.weights[nom].history
// (+ méta des séances passées du dashboard pour durée / RPE). Charges en lbs, charge TOTALE
// (SetEntry.weight / payload `weight` = setTotal). Réutilisable tel quel par l'onglet Séance.
// Une donnée absente = champ nil = élément masqué par la vue.

struct RecapSet: Equatable {
    let weight: Double   // lbs, charge totale
    let reps: Int        // reps, ou secondes pour un chronométré bilatéral ; 0 si sans objet
    let rir: Int?
    var left: Int? = nil      // chronométré unilatéral : secondes côté gauche
    var right: Int? = nil     // … côté droit
    var distance: Int? = nil  // porté : mètres
    var volume: Double { weight * Double(reps) }
}

struct RecapHistoryEntry: Equatable {
    let date: String     // yyyy-MM-dd
    let sets: [RecapSet] // vide = séries inconnues (volume inconnu)
}

struct RecapExerciseInput: Equatable {
    let name: String
    let tracking: String          // "reps" seul compte en charge × reps
    let isBonus: Bool
    let todaySets: [RecapSet]     // séries du jour (tous trackings ; reps = secondes hors "reps")
    let history: [RecapHistoryEntry]
    let primaryMuscle: String?    // libellé du muscle principal, nil = pas de mapping
    /// Séries du log non lisibles (todaySets vide) : nombre d'entrées brutes, pour la case Séries.
    var rawSetCount: Int = 0
    /// Zone de silhouette du muscle principal (MuscleMapper.primaryZone), nil = muscle sans zone.
    var zone: MuscleZone? = nil

    /// Séries faites : lues, sinon entrées brutes du log (exercice fait mais format illisible).
    var doneSetCount: Int { todaySets.isEmpty ? rawSetCount : todaySets.count }
}

struct RecapSessionMeta: Equatable {
    let durationMin: Double?
    let rpe: Double?
}

struct SessionRecapInput {
    let sessionName: String
    let date: String              // yyyy-MM-dd du jour
    let programExercises: [String] // exercices du programme de ce nom (regroupement historique)
    let exercises: [RecapExerciseInput]
    let durationMin: Double?      // durée réelle gelée (Lot 0), nil = inconnue
    let sessionRPE: Double?
    let pastSessionMeta: [String: RecapSessionMeta] // par date (dashboard.sessions), peut être vide
}

enum RecapTrend: Equatable { case up, stable, down }

/// Texte du badge (charge, puis reps). Sa COULEUR vient du 1RM estimé : voir `badgeTrend`.
enum RecapBadge: Equatable {
    case heavier(Double), lighter(Double), moreReps(Int), fewerReps(Int), same, new
}

enum RecapEffort: Equatable {
    case rir(Double)   // RIR moyen, toutes séries renseignées
    case rpe(Double)   // RPE de séance
}

struct RecapRecord: Equatable {
    enum Kind: Equatable { case weight, reps }
    let kind: Kind
    let exercise: String
    let weight: Double
    let reps: Int
    let gainLbs: Double?        // record de charge : + sur le meilleur
    let previousWeight: Double
    let previousReps: Int
    let previousDate: String
}

struct RecapExerciseLine: Equatable {
    let name: String
    let tracking: String
    let isBonus: Bool
    let todaySets: [RecapSet]
    let lastTimeSets: [RecapSet]?   // firstPriorHistoryEntry, nil = jamais fait
    let badge: RecapBadge?          // nil = exercice non chargé (temps, protocole…)
    let badgeTrend: RecapTrend?     // couleur, même métrique que la courbe (1RM estimé)
    let sparkline: [Double]         // 1RM estimé de la meilleure série, chronologique, aujourd'hui en dernier
}

struct RecapMuscleLine: Equatable {
    let muscle: String
    let sets: Int
}

struct RecapComparisonRow: Equatable {
    enum Kind: Equatable { case volume, sets, duration, effort }
    let kind: Kind
    let previous: Double
    let today: Double
    let effortIsRIR: Bool  // .effort uniquement
}

struct RecapComparison: Equatable {
    let previousDate: String
    let rows: [RecapComparisonRow]
    let volumeOnCommonExercises: Bool   // la ligne Volume ne porte que sur les exercices communs
    let setsOnCommonExercises: Bool     // idem pour la ligne Séries
}

enum RecapVerdict: Equatable {
    case best, bestSince(weeks: Int), inLine, lighter, first

    func title(_ name: String) -> String {
        switch self {
        case .best: return "Ta meilleure \(name)"
        case .bestSince(let w): return "Meilleure \(name) depuis \(w) semaine\(w > 1 ? "s" : "")"
        case .inLine: return "Dans la lignée de ta dernière \(name)"
        case .lighter: return "Séance plus légère que la dernière"
        case .first: return "Première \(name) enregistrée"
        }
    }
}

struct SessionRecap: Equatable {
    let sessionName: String
    let date: String
    let volume: Double?             // nil = aucune série chargée
    let volumeDeltaPct: Double?     // vs dernière séance du même nom, sur les exercices communs
    let volumeDeltaOnCommonExercises: Bool  // le périmètre commun diffère d'une des deux séances
    let durationMin: Double?
    let setCount: Int
    let exerciseCount: Int
    let bonusCount: Int
    let effort: RecapEffort?
    let records: [RecapRecord]
    let exercises: [RecapExerciseLine]
    let muscles: [RecapMuscleLine]  // vide = section masquée
    let zoneSets: [MuscleZone: Int] // silhouette : séries faites par zone du muscle principal ; vide = masquée
    let musclesWithoutZone: [String] // muscles des barres absents de la silhouette (loggés en warning)
    let comparison: RecapComparison?
    let verdict: RecapVerdict?      // nil = aucun volume comparable
    let verdictSubtitle: String

    var verdictTitle: String? { verdict?.title(sessionName) }
}

// MARK: - Calcul

enum SessionRecapBuilder {

    static func build(_ input: SessionRecapInput) -> SessionRecap {
        let loaded = input.exercises.filter { $0.tracking == "reps" }
        let todayVolumes = Self.todayVolumes(loaded)
        // Volume affiché : complet (toutes les séries chargées du jour).
        let todayVolume: Double? = todayVolumes.isEmpty ? nil : todayVolumes.values.reduce(0, +)
        // Séries : UNE définition — toutes les séries faites, chronométrées incluses (case ET comparatif).
        let setCount = input.exercises.reduce(0) { $0 + $1.doneSetCount }

        let past = pastSessions(input)
        let last = past.first
        // Delta et verdict : exercices communs aux deux séances uniquement.
        let lastPair = last.flatMap { Self.commonVolumes(todayVolumes, $0) }
        let deltaPct = Self.deltaPercent(today: lastPair?.today, previous: lastPair?.past)
        let todayEffort = Self.effort(sets: loaded.flatMap(\.todaySets), sessionRPE: input.sessionRPE)
        let records = input.exercises.compactMap { Self.record(for: $0, today: input.date) }
        let verdictValue = Self.verdict(today: todayVolumes, past: past, recordCount: records.count, date: input.date)
        let comparisonValue = last.map {
            Self.comparison(input: input, last: $0, todayVolumes: todayVolumes, effort: todayEffort)
        }

        return SessionRecap(
            sessionName: SessionNameFormat.display(input.sessionName),
            date: input.date,
            volume: todayVolume,
            volumeDeltaPct: deltaPct,
            volumeDeltaOnCommonExercises: lastPair?.partial ?? false,
            durationMin: input.durationMin,
            setCount: setCount,
            exerciseCount: input.exercises.count,
            bonusCount: input.exercises.filter(\.isBonus).count,
            effort: todayEffort,
            records: records,
            exercises: input.exercises.map { line(for: $0, today: input.date) },
            muscles: muscles(input.exercises),
            zoneSets: zoneSets(input.exercises),
            musclesWithoutZone: musclesWithoutZone(input.exercises),
            comparison: comparisonValue,
            verdict: verdictValue,
            verdictSubtitle: subtitle(records: records.count, deltaPct: deltaPct,
                                      onCommonExercises: lastPair?.partial ?? false,
                                      todayDuration: input.durationMin,
                                      lastDuration: last.flatMap { input.pastSessionMeta[$0.date]?.durationMin })
        )
    }

    // MARK: Séances passées du même nom (regroupement par date)

    struct PastSession: Equatable {
        let date: String
        let volumes: [String: Double]   // par exercice chargé
        let setCounts: [String: Int]    // par exercice : toutes les séries faites ce jour-là (chronométrées incluses)
        let sets: [RecapSet]            // séries chargées (effort)
        var volume: Double { volumes.values.reduce(0, +) }
        var setCount: Int { setCounts.values.reduce(0, +) }
    }

    static func todayVolumes(_ loaded: [RecapExerciseInput]) -> [String: Double] {
        var out: [String: Double] = [:]
        for e in loaded where !e.todaySets.isEmpty { out[e.name, default: 0] += e.todaySets.reduce(0) { $0 + $1.volume } }
        return out
    }

    /// Volumes du jour et de la séance passée sur les exercices COMMUNS ; nil si aucun.
    /// `partial` = le périmètre commun diffère d'au moins une des deux séances.
    static func commonVolumes(_ today: [String: Double], _ past: PastSession)
        -> (today: Double, past: Double, partial: Bool)? {
        let common = Set(today.keys).intersection(past.volumes.keys)
        guard !common.isEmpty else { return nil }
        let partial = common.count != today.count || common.count != past.volumes.count
        return (common.reduce(0) { $0 + (today[$1] ?? 0) }, common.reduce(0) { $0 + (past.volumes[$1] ?? 0) }, partial)
    }

    /// Dates antérieures où ≥ 50 % des exercices chargés du programme ont été faits (même règle que le fantôme).
    /// Volume = Σ charge × reps des séries ; une date dont une entrée n'a pas de séries est écartée (volume inconnu).
    /// Ordre : plus récente d'abord.
    static func pastSessions(_ input: SessionRecapInput) -> [PastSession] {
        let program = Set(input.programExercises)
        let loaded = input.exercises.filter { $0.tracking == "reps" && program.contains($0.name) }
        guard !loaded.isEmpty else { return [] }
        var byDate: [String: [RecapHistoryEntry]] = [:]
        for exercise in loaded {
            for entry in exercise.history where entry.date < input.date {
                byDate[entry.date, default: []].append(entry)
            }
        }
        let threshold = Double(loaded.count) * 0.5
        return byDate.compactMap { date, entries -> PastSession? in
            guard Double(entries.count) >= threshold else { return nil }
            guard entries.allSatisfy({ !$0.sets.isEmpty }) else {
                recapLogger.info("séance du \(date, privacy: .public) écartée : séries absentes de l'historique")
                return nil
            }
            var volumes: [String: Double] = [:]
            for (exercise, entry) in zip(loaded, loaded.map { e in e.history.first { $0.date == date } }) {
                if let entry { volumes[exercise.name, default: 0] += entry.sets.reduce(0) { $0 + $1.volume } }
            }
            var setCounts: [String: Int] = [:]
            for e in input.exercises {
                let n = e.history.filter { $0.date == date }.reduce(0) { $0 + $1.sets.count }
                if n > 0 { setCounts[e.name] = n }
            }
            return PastSession(date: date, volumes: volumes, setCounts: setCounts, sets: entries.flatMap(\.sets))
        }
        .sorted { $0.date > $1.date }
    }

    static func deltaPercent(today: Double?, previous: Double?) -> Double? {
        guard let today, let previous, previous > 0 else { return nil }
        return (today - previous) / previous * 100
    }

    // MARK: Effort

    /// RIR moyen si TOUTES les séries chargées ont un RIR ; sinon RPE de séance ; sinon nil.
    static func effort(sets: [RecapSet], sessionRPE: Double?) -> RecapEffort? {
        let rirs = sets.compactMap(\.rir)
        if !sets.isEmpty, rirs.count == sets.count {
            return .rir(Double(rirs.reduce(0, +)) / Double(rirs.count))
        }
        return sessionRPE.map { .rpe($0) }
    }

    // MARK: Records (recalculés depuis l'historique enregistré)

    /// Record de charge prioritaire sur le record de reps. Sans historique : pas de record (badge « Nouveau »).
    static func record(for exercise: RecapExerciseInput, today: String) -> RecapRecord? {
        guard exercise.tracking == "reps", !exercise.todaySets.isEmpty else { return nil }
        let pastSets = exercise.history.filter { $0.date < today }
            .flatMap { entry in entry.sets.map { (set: $0, date: entry.date) } }
        guard !pastSets.isEmpty else { return nil }

        let bestToday = exercise.todaySets.max { ($0.weight, $0.reps) < ($1.weight, $1.reps) }!
        // Meilleur historique : charge max, puis reps max, puis le plus ancien atteint.
        let bestPast = pastSets.max { a, b in
            (a.set.weight, a.set.reps, b.date) < (b.set.weight, b.set.reps, a.date)
        }!
        if bestToday.weight > bestPast.set.weight {
            return RecapRecord(kind: .weight, exercise: exercise.name, weight: bestToday.weight, reps: bestToday.reps,
                               gainLbs: bestToday.weight - bestPast.set.weight,
                               previousWeight: bestPast.set.weight, previousReps: bestPast.set.reps,
                               previousDate: bestPast.date)
        }
        // Reps : pour chaque série du jour, meilleur historique à charge ≥ ; on garde le plus gros écart.
        var best: RecapRecord?
        var bestGain = 0
        for set in exercise.todaySets {
            let atLeast = pastSets.filter { $0.set.weight >= set.weight }
            guard let prior = atLeast.max(by: { a, b in (a.set.reps, b.date) < (b.set.reps, a.date) }) else { continue }
            let gain = set.reps - prior.set.reps
            if gain > bestGain {
                bestGain = gain
                best = RecapRecord(kind: .reps, exercise: exercise.name, weight: set.weight, reps: set.reps,
                                   gainLbs: nil, previousWeight: prior.set.weight, previousReps: prior.set.reps,
                                   previousDate: prior.date)
            }
        }
        return best
    }

    // MARK: Par exercice

    /// Même source que Focus 4.7 (firstPriorHistoryEntry) : 1re entrée datée avant aujourd'hui.
    static func lastTime(_ history: [RecapHistoryEntry], today: String) -> RecapHistoryEntry? {
        history.first { $0.date < today }
    }

    /// Charge = charge max des séries ; même charge → différence du total de reps.
    static func badge(today: [RecapSet], last: [RecapSet]?) -> RecapBadge {
        guard let last, !last.isEmpty else { return .new }
        let todayTop = today.map(\.weight).max() ?? 0
        let lastTop = last.map(\.weight).max() ?? 0
        if todayTop > lastTop { return .heavier(todayTop - lastTop) }
        if todayTop < lastTop { return .lighter(lastTop - todayTop) }
        let diff = today.reduce(0) { $0 + $1.reps } - last.reduce(0) { $0 + $1.reps }
        if diff > 0 { return .moreReps(diff) }
        if diff < 0 { return .fewerReps(-diff) }
        return .same
    }

    /// 1RM estimé (Epley) : charge × (1 + reps / 30).
    static func e1rm(_ set: RecapSet) -> Double { set.weight * (1 + Double(set.reps) / 30) }
    static func bestE1RM(_ sets: [RecapSet]) -> Double? { sets.map(e1rm).max() }

    /// Couleur du badge. Neutre UNIQUEMENT si le texte et le 1RM estimé (meilleure série, même métrique
    /// que la courbe) vont en sens opposés. 1RM égal → le sens du texte décide (« +4 reps » à 1RM égal = hausse).
    static func badgeTrend(_ badge: RecapBadge, today: [RecapSet], last: [RecapSet]?) -> RecapTrend {
        let text: RecapTrend
        switch badge {
        case .new: return .up
        case .heavier, .moreReps: text = .up
        case .lighter, .fewerReps: text = .down
        case .same: return .stable   // « = » n'a pas de sens : neutre
        }
        guard let t = bestE1RM(today), let last, let l = bestE1RM(last) else { return text }
        let e1rmTrend: RecapTrend = t > l ? .up : (t < l ? .down : .stable)
        return e1rmTrend == .stable || e1rmTrend == text ? text : .stable
    }

    /// 1RM estimé de la meilleure série des 6 dernières séances, aujourd'hui inclus, ordre chronologique.
    static func sparkline(today: [RecapSet], history: [RecapHistoryEntry], date: String) -> [Double] {
        let prior = history.filter { $0.date < date && !$0.sets.isEmpty }
            .sorted { $0.date > $1.date }.prefix(5)
            .reversed().compactMap { bestE1RM($0.sets) }
        guard let todayBest = bestE1RM(today) else { return Array(prior) }
        return Array(prior) + [todayBest]
    }

    static func line(for exercise: RecapExerciseInput, today: String) -> RecapExerciseLine {
        let last = lastTime(exercise.history, today: today)
        // Séries illisibles (« Fait ») : rien à comparer, ni badge ni courbe.
        let loaded = exercise.tracking == "reps" && !exercise.todaySets.isEmpty
        // Chronométrés : ni badge ni courbe (aucune métrique de durée existante).
        let badgeValue = loaded ? badge(today: exercise.todaySets, last: last?.sets) : nil
        return RecapExerciseLine(
            name: exercise.name,
            tracking: exercise.tracking,
            isBonus: exercise.isBonus,
            todaySets: exercise.todaySets,
            lastTimeSets: last.map(\.sets).flatMap { $0.isEmpty ? nil : $0 },
            badge: badgeValue,
            badgeTrend: badgeValue.map { badgeTrend($0, today: exercise.todaySets, last: last?.sets) },
            sparkline: loaded ? sparkline(today: exercise.todaySets, history: exercise.history, date: today) : []
        )
    }

    /// Chargé : charges consécutives regroupées — « 195 × 8 · 8 · 6 », « 110 × 10 · 120 × 12 · 12 ».
    /// Sans charge : reps seules. Chronométré : « 30 s · 30 s ». Jamais « 0 × ». `weight` formate l'unité.
    static func setsText(_ sets: [RecapSet], tracking: String = "reps", weight: (Double) -> String) -> String {
        setsGroups(sets, tracking: tracking, weight: weight).joined(separator: " · ")
    }

    /// Groupes insécables du format : un par charge consécutive (« 110 × 10 », « 120 × 12 · 12 »).
    /// Un seul groupe hors charges variables. La vue ne coupe qu'ENTRE deux groupes.
    static func setsGroups(_ sets: [RecapSet], tracking: String = "reps", weight: (Double) -> String) -> [String] {
        // Exercice fait mais séries illisibles (ou protocole / mobilité) : « Fait », jamais d'omission.
        guard !sets.isEmpty else { return ["Fait"] }
        switch tracking {
        case "time":
            return [sets.map { set in
                if let l = set.left, let r = set.right { return "G \(l) s · D \(r) s" }
                return "\(set.reps) s"
            }.joined(separator: " · ")]
        case "carry":
            return [sets.map { "\($0.distance ?? 0) m" }.joined(separator: " · ")]
        case "protocol", "mobility": return ["Fait"]
        default: break
        }
        if sets.allSatisfy({ $0.weight <= 0 }) { return [sets.map { String($0.reps) }.joined(separator: " · ")] }
        var groups: [[String]] = []
        var previous: Double?
        for set in sets {
            if set.weight == previous { groups[groups.count - 1].append(String(set.reps)) }
            else { groups.append(["\(weight(set.weight)) × \(set.reps)"]) }
            previous = set.weight
        }
        return groups.map { $0.joined(separator: " · ") }
    }

    // MARK: Muscles du jour (muscle principal, séries faites)

    static func muscles(_ exercises: [RecapExerciseInput]) -> [RecapMuscleLine] {
        var counts: [String: Int] = [:]
        for exercise in exercises where exercise.doneSetCount > 0 {
            guard let muscle = exercise.primaryMuscle else { continue }
            counts[muscle, default: 0] += exercise.doneSetCount
        }
        return counts.map { RecapMuscleLine(muscle: $0.key, sets: $0.value) }
            .sorted { ($0.sets, $1.muscle) > ($1.sets, $0.muscle) }
    }

    /// Même périmètre que `muscles` (muscle principal, séries faites), agrégé par zone de silhouette.
    static func zoneSets(_ exercises: [RecapExerciseInput]) -> [MuscleZone: Int] {
        var out: [MuscleZone: Int] = [:]
        for exercise in exercises where exercise.doneSetCount > 0 {
            guard let zone = exercise.zone else { continue }
            out[zone, default: 0] += exercise.doneSetCount
        }
        return out
    }

    /// Muscles présents dans les barres mais sans zone sur la silhouette (ex. avant-bras : l'image n'a
    /// pas de zone avant-bras). Jamais silencieux : log explicite.
    static func musclesWithoutZone(_ exercises: [RecapExerciseInput]) -> [String] {
        let names = Set(exercises.filter { $0.doneSetCount > 0 && $0.zone == nil }.compactMap(\.primaryMuscle))
        let out = names.sorted()
        if !out.isEmpty {
            recapLogger.warning("silhouette : muscles sans zone \(out.joined(separator: ", "), privacy: .public) (barres seules)")
        }
        return out
    }

    // MARK: Comparatif

    static func comparison(input: SessionRecapInput, last: PastSession, todayVolumes: [String: Double],
                           effort today: RecapEffort?) -> RecapComparison {
        var rows: [RecapComparisonRow] = []
        let pair = commonVolumes(todayVolumes, last)
        if let pair {
            rows.append(.init(kind: .volume, previous: pair.past, today: pair.today, effortIsRIR: false))
        }
        // Séries : même règle que le Volume — exercices communs aux deux séances.
        var todaySetCounts: [String: Int] = [:]
        for e in input.exercises where e.doneSetCount > 0 { todaySetCounts[e.name, default: 0] += e.doneSetCount }
        let commonSets = Set(todaySetCounts.keys).intersection(last.setCounts.keys)
        let setsPartial = commonSets.count != todaySetCounts.count || commonSets.count != last.setCounts.count
        if !commonSets.isEmpty {
            rows.append(.init(kind: .sets,
                              previous: Double(commonSets.reduce(0) { $0 + (last.setCounts[$1] ?? 0) }),
                              today: Double(commonSets.reduce(0) { $0 + (todaySetCounts[$1] ?? 0) }),
                              effortIsRIR: false))
        }
        let meta = input.pastSessionMeta[last.date]
        if let previous = meta?.durationMin, let now = input.durationMin {
            rows.append(.init(kind: .duration, previous: previous, today: now, effortIsRIR: false))
        }
        let previousEffort = Self.effort(sets: last.sets, sessionRPE: meta?.rpe)
        switch (previousEffort, today) {
        case let (.rir(p)?, .rir(t)?): rows.append(.init(kind: .effort, previous: p, today: t, effortIsRIR: true))
        case let (.rpe(p)?, .rpe(t)?): rows.append(.init(kind: .effort, previous: p, today: t, effortIsRIR: false))
        default: break   // nature différente ou absente : ligne masquée
        }
        return RecapComparison(previousDate: last.date, rows: rows, volumeOnCommonExercises: pair?.partial ?? false,
                               setsOnCommonExercises: !commonSets.isEmpty && setsPartial)
    }

    // MARK: Verdict (règles déterministes, dans l'ordre)

    /// Chaque comparaison porte sur les exercices communs au jour et à la séance comparée.
    static func verdict(today: [String: Double], past: [PastSession], recordCount: Int, date: String) -> RecapVerdict? {
        guard !today.isEmpty else { return nil }
        let pairs = past.compactMap { p in commonVolumes(today, p).map { (session: p, today: $0.today, past: $0.past) } }
        guard let last = pairs.first else { return .first }
        if pairs.allSatisfy({ $0.today > $0.past }) { return .best }
        if last.today > last.past, recordCount >= 1,
           let older = pairs.first(where: { $0.past >= $0.today }),
           let days = daysBetween(older.session.date, date), days / 7 >= 1 {
            return .bestSince(weeks: days / 7)
        }
        if last.today >= last.past * 0.98 { return .inLine }
        return .lighter
    }

    static func subtitle(records: Int, deltaPct: Double?, onCommonExercises: Bool = false,
                         todayDuration: Double?, lastDuration: Double?) -> String {
        var parts = [records == 0 ? "Aucun record" : "\(records) record\(records > 1 ? "s" : "")"]
        if let deltaPct {
            let rounded = Int(deltaPct.rounded())
            let scope = onCommonExercises ? " à exercices égaux" : ""
            parts.append((rounded == 0 ? "volume identique" : "volume \(rounded > 0 ? "+" : "−")\(abs(rounded)) %") + scope)
        }
        if let todayDuration, let lastDuration {
            parts.append("\(Int(todayDuration)) min vs \(Int(lastDuration)) min")
        }
        return parts.joined(separator: " · ")
    }

    static func daysBetween(_ from: String, _ to: String) -> Int? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Montreal")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: from), let b = f.date(from: to) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day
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

// MARK: - Adaptateurs depuis les modèles existants

extension SessionRecapBuilder {
    /// Séries d'un log du jour (payload `sets`), selon le suivi : unilatéral chronométré (left/right.time),
    /// porté (distance_m), sinon reps (ou secondes). Une série illisible est ignorée.
    static func sets(from log: ExerciseLogResult, tracking: String? = nil) -> [RecapSet] {
        let kind = tracking ?? log.trackingType ?? "reps"
        return log.sets.compactMap { raw in
            if kind == "time", let l = sideSeconds(raw["left"]), let r = sideSeconds(raw["right"]) {
                return RecapSet(weight: 0, reps: 0, rir: nil, left: l, right: r)
            }
            if kind == "carry" {
                guard let d = positiveInt(raw["distance_m"]) else { return nil }
                return RecapSet(weight: number(raw["weight"]) ?? 0, reps: 0, rir: nil, distance: d)
            }
            guard let repsText = raw.repsString(),
                  let reps = Int(repsText.trimmingCharacters(in: .whitespaces)), reps > 0 else { return nil }
            let weight = (raw["weight"] as? Double) ?? (raw["weight"] as? Int).map(Double.init)
                ?? (raw["weight"] as? String).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } ?? 0
            let rir = (raw["rir"] as? Int) ?? (raw["rir"] as? Double).map { Int($0) }
            return RecapSet(weight: weight, reps: reps, rir: rir)
        }
    }

    private static func number(_ v: Any?) -> Double? {
        (v as? Double) ?? (v as? Int).map(Double.init) ?? (v as? String).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
    }
    private static func positiveInt(_ v: Any?) -> Int? {
        guard let n = number(v), n > 0 else { return nil }
        return Int(n)
    }
    private static func sideSeconds(_ v: Any?) -> Int? {
        positiveInt((v as? [String: Any])?["time"] ?? (v as? [String: Int])?["time"])
    }

    /// Entrée du récap pour un exercice loggé : JAMAIS omis. Séries illisibles → « Fait » + log explicite.
    static func exerciseInput(name: String, log: ExerciseLogResult, tracking: String,
                              history: [RecapHistoryEntry], muscle: String?,
                              zone: MuscleZone? = nil) -> RecapExerciseInput {
        let parsed = sets(from: log, tracking: tracking)
        let silent: Set<String> = ["protocol", "mobility"]   // « fait » par définition, pas une anomalie
        if parsed.isEmpty && !silent.contains(tracking) {
            recapLogger.warning("récap : séries illisibles pour \(name, privacy: .public) (\(tracking, privacy: .public), \(log.sets.count) entrée(s)) → « Fait »")
        }
        return RecapExerciseInput(name: name, tracking: tracking, isBonus: log.isBonus, todaySets: parsed,
                                  history: history, primaryMuscle: muscle, rawSetCount: log.sets.count, zone: zone)
    }

    static func history(from data: WeightData?) -> [RecapHistoryEntry] {
        (data?.history ?? []).compactMap { entry in
            guard let date = entry.date else { return nil }
            let sets = (entry.sets ?? []).compactMap { s -> RecapSet? in
                guard let reps = Int(s.reps.trimmingCharacters(in: .whitespaces)), reps > 0 else { return nil }
                return RecapSet(weight: s.weight, reps: reps, rir: s.rir)
            }
            return RecapHistoryEntry(date: date, sets: sets)
        }
    }

    static func primaryMuscle(_ metadata: ExerciseMuscleMetadata?) -> String? {
        guard let raw = metadata?.muscleSpecific ?? metadata?.muscleGroup,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CatalogueTaxonomy.muscle(raw)
    }

    /// Récap post-fin depuis l'instantané figé et le payload de séance.
    /// Reprise (« Finir la séance ») : les exercices déjà ENREGISTRÉS aujourd'hui dans ce créneau
    /// (`sessionType`) et absents de l'instantané sont ajoutés — récap de toute la séance, pas du reste seul.
    static func build(snapshot: SessionRecapSnapshot, data: SeanceData,
                      tracking: [String: String],
                      muscles: [String: ExerciseMuscleMetadata],
                      sessions: [String: SessionEntry],
                      sessionType: String = "morning") -> SessionRecap {
        let names = snapshot.exercises.filter { snapshot.logResults[$0] != nil }
            + snapshot.logResults.keys.filter { !snapshot.exercises.contains($0) }.sorted()
        let fromSnapshot = names.compactMap { name -> RecapExerciseInput? in
            guard let log = snapshot.logResults[name] else { return nil }
            return exerciseInput(name: name, log: log, tracking: tracking[name] ?? log.trackingType ?? "reps",
                                 history: history(from: data.weights[name]), muscle: primaryMuscle(muscles[name]),
                                 zone: MuscleMapper.primaryZone(muscles[name]))
        }
        let earlier = savedInputs(data: data, tracking: tracking, muscles: muscles, sessionType: sessionType,
                                  extraNames: [], excluding: Set(names))
        return build(SessionRecapInput(
            sessionName: snapshot.sessionName, date: data.todayDate,
            programExercises: Array((data.fullProgram[data.today] ?? [:]).keys),
            exercises: earlier + fromSnapshot, durationMin: snapshot.durationMin, sessionRPE: snapshot.rpe,
            pastSessionMeta: sessions.mapValues { RecapSessionMeta(durationMin: $0.durationMin, rpe: $0.rpe) }))
    }

    // MARK: Récap reconstruit depuis les données ENREGISTRÉES seules (onglet Séance, relance, hors ligne)

    /// Toute la journée (tous créneaux) : historique du jour (`data.weights`) + séance serveur du jour
    /// (`session` = dashboard.sessions[todayDate]). Aucun instantané. nil = aucun exercice enregistré.
    /// Masqué faute de donnée enregistrée : gauche/droite des unilatéraux (une valeur par série en base) ;
    /// RPE en multi-créneaux (le serveur n'expose que celui du créneau principal).
    static func build(saved data: SeanceData, session: SessionEntry?,
                      muscles: [String: ExerciseMuscleMetadata],
                      sessions: [String: SessionEntry]) -> SessionRecap? {
        let exercises = savedInputs(data: data, tracking: data.inventoryTracking, muscles: muscles,
                                    sessionType: nil, extraNames: session?.exos ?? [], excluding: [])
        guard !exercises.isEmpty else { return nil }
        let multiSlot = (session?.slots?.count ?? 0) > 1
        return build(SessionRecapInput(
            sessionName: data.today, date: data.todayDate,
            programExercises: Array((data.fullProgram[data.today] ?? [:]).keys),
            exercises: exercises,
            durationMin: session?.durationMin.flatMap { $0 > 0 ? $0 : nil },
            sessionRPE: multiSlot ? nil : session?.rpe,
            pastSessionMeta: sessions.mapValues { RecapSessionMeta(durationMin: $0.durationMin, rpe: $0.rpe) }))
    }

    /// Entrées du récap pour les exercices enregistrés aujourd'hui (ordre du programme, puis alphabétique).
    /// `sessionType` nil = tous créneaux. `extraNames` : exercices que le serveur dit faits sans entrée
    /// d'historique (→ « Fait »). Une entrée sans `session_type` (cache ancien) compte comme « morning ».
    static func savedInputs(data: SeanceData, tracking: [String: String],
                            muscles: [String: ExerciseMuscleMetadata], sessionType: String?,
                            extraNames: [String], excluding: Set<String>) -> [RecapExerciseInput] {
        var entries: [String: [WeightHistoryEntry]] = [:]
        for (name, weight) in data.weights where !excluding.contains(name) {
            let today = (weight.history ?? []).filter {
                $0.date == data.todayDate && (sessionType == nil || ($0.sessionType ?? "morning") == sessionType)
            }
            if !today.isEmpty { entries[name] = today }
        }
        let names = Set(entries.keys).union(extraNames.filter { !excluding.contains($0) })
        let order = data.exerciseOrder[data.today] ?? []
        let ordered = order.filter(names.contains) + names.subtracting(order).sorted()
        return ordered.map { name in
            let kind = tracking[name] ?? "reps"
            let pieces = (entries[name] ?? []).map { savedSets($0, tracking: kind) }
            let sets = pieces.flatMap(\.sets)
            if sets.isEmpty && !["protocol", "mobility"].contains(kind) {
                recapLogger.warning("récap enregistré : séries illisibles pour \(name, privacy: .public) (\(kind, privacy: .public)) → « Fait »")
            }
            return RecapExerciseInput(name: name, tracking: kind,
                                      isBonus: (entries[name] ?? []).contains { $0.sessionType == "bonus" },
                                      todaySets: sets, history: history(from: data.weights[name]),
                                      primaryMuscle: primaryMuscle(muscles[name]),
                                      rawSetCount: pieces.reduce(0) { $0 + $1.raw },
                                      zone: MuscleMapper.primaryZone(muscles[name]))
        }
    }

    /// Séries d'une entrée d'historique enregistrée. Porté : distances = `reps` CSV (sets_json ne garde pas
    /// la distance côté app). Sinon `sets` (reps, ou secondes), à défaut `reps` CSV × charge moyenne.
    /// `raw` = nombre d'entrées brutes, pour compter un exercice fait au format illisible.
    static func savedSets(_ entry: WeightHistoryEntry, tracking: String) -> (sets: [RecapSet], raw: Int) {
        let csv = (entry.reps ?? "").split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 > 0 }
        let stored = entry.sets ?? []
        if tracking == "carry" {
            let sets = csv.map { RecapSet(weight: entry.weight ?? 0, reps: 0, rir: nil, distance: $0) }
            return (sets, max(stored.count, csv.count))
        }
        if !stored.isEmpty {
            let sets = stored.compactMap { s -> RecapSet? in
                guard let reps = Int(s.reps.trimmingCharacters(in: .whitespaces)), reps > 0 else { return nil }
                return RecapSet(weight: s.weight, reps: reps, rir: s.rir)
            }
            return (sets, stored.count)
        }
        return (csv.map { RecapSet(weight: entry.weight ?? 0, reps: $0, rir: nil) }, csv.count)
    }
}

// MARK: - Mémo du récap enregistré (onglet Séance) : un calcul par changement des données sources

/// Garde le dernier récap et la clé de ses sources. Même clé ⇒ aucun recalcul (donc un seul
/// avertissement « muscles sans zone » par calcul). Classe tenue en @State : la muter ne redessine pas.
final class SessionRecapMemo {
    private(set) var buildCount = 0
    private var key: Int?
    private var value: SessionRecap?

    func recap(key: Int, build: () -> SessionRecap?) -> SessionRecap? {
        if key == self.key { return value }
        buildCount += 1
        self.key = key
        value = build()
        return value
    }
}

extension SessionRecapBuilder {
    /// Empreinte de TOUT ce que lit `build(saved:)` : séance du jour, programme, suivi, historique
    /// (dont les entrées du jour), séance serveur, métadonnées musculaires, méta des séances passées.
    /// Parcours léger (aucun calcul de récap) ; stable dans un même processus (Hasher).
    static func savedSourceKey(data: SeanceData, session: SessionEntry?,
                               muscles: [String: ExerciseMuscleMetadata],
                               sessions: [String: SessionEntry]) -> Int {
        var h = Hasher()
        func combine(_ m: ExerciseMuscleMetadata?) {
            h.combine(m?.muscleGroup); h.combine(m?.muscleSpecific)
            h.combine(m?.secondaryMuscles); h.combine(m?.legacyMuscles)
        }
        h.combine(data.today); h.combine(data.todayDate)
        h.combine(data.exerciseOrder[data.today] ?? [])
        h.combine((data.fullProgram[data.today] ?? [:]).keys.sorted())
        for name in data.weights.keys.sorted() {
            h.combine(name)
            h.combine(data.inventoryTracking[name])
            combine(muscles[name])
            for entry in data.weights[name]?.history ?? [] {
                h.combine(entry.date); h.combine(entry.weight); h.combine(entry.reps); h.combine(entry.sessionType)
                for s in entry.sets ?? [] { h.combine(s.weight); h.combine(s.reps); h.combine(s.rir) }
            }
        }
        for name in (session?.exos ?? []) {
            h.combine(name); h.combine(data.inventoryTracking[name]); combine(muscles[name])
        }
        h.combine(session?.durationMin); h.combine(session?.rpe); h.combine(session?.slots?.count)
        for date in sessions.keys.sorted() {
            h.combine(date); h.combine(sessions[date]?.durationMin); h.combine(sessions[date]?.rpe)
        }
        return h.finalize()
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
