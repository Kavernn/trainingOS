import SwiftUI
import Combine
import UIKit
import UserNotifications
import os.log

private let exerciseLogger = Logger(subsystem: "TrainingOS", category: "exercise_viewmodel")

extension Notification.Name {
    static let sessionCompleted = Notification.Name("trainingos.sessionCompleted")
}

// MARK: - Shared models (ex-private types in ExerciseCard)

struct SetInput: Identifiable {
    let id = UUID()
    var weight: String = ""
    var reps: String = ""
    var duration: Int = 30   // seconds, used when isTimeBased
    var durationLeft: Int? = nil    // seconds, left side (unilateral)
    var durationRight: Int? = nil   // seconds, right side (unilateral)
    var distance: String = "" // meters, used when tracking_type == "carry"
    var intensity: String = "" // hauteur (cm) ou distance (m), used when tracking_type == "plyo"
    var rir: Int? = nil      // Reps In Reserve — nil tant que non saisi (jamais de valeur inventée)
    var rpe: Double? = nil   // Per-set RPE (optionnel)
    // ponytail: tracking_type == "protocol" — bouton Fait binaire. Un log protocol = fait par
    // définition ; annuler = supprimer la ligne (chantier delete transverse, hors ici).
    var protocolCompleted: Bool = false
    /// Série validée (« Série terminée »), état EXPLICITE persisté (4.3) — plus déduit des valeurs.
    var done: Bool = false
    /// Équipement (weight_type) figé quand l'équipement de la carte change après cette série validée.
    /// nil = équipement courant de la carte ; "" = inconnu (série d'un ancien log relue telle quelle).
    var equipment: String? = nil
}

enum LogStatus { case success(String), loading, error(String) }

struct ExerciseLogResult {
    var occurrenceKey: String? = nil
    var storageKey: String { occurrenceKey ?? name }
    let name: String
    let weight: Double
    let reps: String
    var rpe: Double? = nil
    var sets: [[String: Any]] = []
    var isSecond: Bool = false
    var isBonus: Bool = false
    var equipmentType: String = ""
    var painZone: String = ""
    var notes: String = ""
    // Local draft metadata only; never added to the API payload (sauf barWeight d'une trap bar).
    var trackingType: String? = nil
    var barWeight: Double? = nil
    var scheme: String? = nil
    var isUnilateral: Bool? = nil
    /// Carte entière (lot 1 équipement) : le serveur peut retirer les autres variantes de la carte.
    /// Faux dès qu'une partie vient d'une reprise serveur (`mergingRestoredSets`).
    var cardComplete: Bool = false
    /// Variantes (weight_type des séries, "" = ligne sans équipement) que la carte a chargées : le serveur
    /// ne retire que celles-là. Une carte rouverte sans ses autres variantes ne les supprime donc jamais.
    var cardVariants: [String] = []
}

// Récap de séance (lot 3.3) : séries regroupées par équipement, jamais de moyenne entre équipements.
extension ExerciseLogResult {
    struct EquipmentGroup: Equatable {
        let equipment: String      // weight_type ; "" = inconnu
        let sets: [RecapSet]       // charge totale, lbs
        var tracking = "reps"
        /// « Haltères · 50 × 10 · 10 »
        var text: String { "\(EquipmentLabel.text(equipment)) · \(RecapFormat.sets(sets, tracking: tracking))" }
        var averageWeight: Double { sets.map(\.weight).reduce(0, +) / Double(max(1, sets.count)) }
    }

    /// Un groupe par équipement, dans l'ordre des séries. Vide = séries sans détail de charge.
    var equipmentGroups: [EquipmentGroup] {
        let tracking = trackingType ?? "reps"
        guard ["reps", "time"].contains(tracking) else { return [] }
        var order: [String] = [], grouped: [String: [RecapSet]] = [:]
        for set in sets {
            guard let weight = (set["weight"] as? NSNumber)?.doubleValue,
                  let reps = set.repsString().flatMap({ Int($0) }) else { continue }
            let eq = set["weight_type"] as? String ?? equipmentType
            if grouped[eq] == nil { order.append(eq) }
            grouped[eq, default: []].append(RecapSet(weight: weight, reps: reps, rir: set["rir"] as? Int))
        }
        return order.map { EquipmentGroup(equipment: $0, sets: grouped[$0] ?? [], tracking: tracking) }
    }

    var isMixedEquipment: Bool { equipmentGroups.count > 1 }

    /// Σ charge × reps, série par série : le poids moyen de l'exercice fausse le volume dès que l'équipement
    /// ou la charge change. Séries sans détail lisible → charge × reps du résumé, comme avant.
    var volume: Double {
        let groupedSets = equipmentGroups.flatMap(\.sets)
        if !groupedSets.isEmpty, groupedSets.count == sets.count {
            return groupedSets.reduce(0) { $0 + $1.weight * Double($1.reps) }
        }
        let s = reps.trimmingCharacters(in: .whitespaces).lowercased()
        let total: Double
        if s.contains(",") {
            total = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.reduce(0, +)
        } else if let rx = s.range(of: "x"),
                  let count = Double(s[s.startIndex..<rx.lowerBound]),
                  let rep = Double(s[rx.upperBound...]) {
            total = count * rep
        } else {
            total = Double(s) ?? 0
        }
        return weight * total
    }
}

/// Provenance supplied by the caller, separate from effective UI defaults.
struct ExerciseReconstructionMetadata {
    let scheme: String?
    let trackingType: String?
    let isUnilateral: Bool?
}

/// Read-only conversion of a validated recovery, never a new draft or log.
/// Other tracking modes remain visible as summaries until their forms can
/// represent every optional field without supplying defaults.
struct ExerciseRecoveryHydration {
    let sets: [SetInput]
    let note: String
    let painZone: String
    var barWeight: Double? = nil

    static func make(_ log: ExerciseLogResult, equipment: String,
                     tracking: String, unilateral: Bool,
                     displayWeight: (Double) -> Double) -> Self? {
        if tracking == "mobility" {
            guard log.trackingType == tracking, log.equipmentType == equipment,
                  log.weight == 0, log.reps == "1", log.rpe == nil,
                  log.sets.count == 1, log.sets[0].count == 1,
                  (log.sets[0]["weight"] as? NSNumber)?.doubleValue == 0 else { return nil }
            return Self(sets: [SetInput(duration: 0, protocolCompleted: true)],
                        note: log.notes, painZone: log.painZone)
        }
        // Au temps, deux côtés ensemble (Deadhang) : une durée par série. Gauche/droite (Copenhagen Plank) :
        // non relu (le serveur ne renvoie pas les deux durées) → la carte bloque l'envoi.
        if tracking == "time" {
            guard !unilateral, log.trackingType == nil || log.trackingType == tracking, !log.sets.isEmpty else { return nil }
            var inputs: [SetInput] = []
            for raw in log.sets {
                guard Set(raw.keys).isSubset(of: ["weight", "reps", "weight_type"]),
                      (raw["weight"] as? NSNumber)?.doubleValue ?? 0 == 0,
                      let secs = raw.repsString().flatMap({ Int($0) }), secs > 0 else { return nil }
                inputs.append(SetInput(duration: secs))
            }
            guard inputs.map({ String($0.duration) }).joined(separator: ",") == log.reps else { return nil }
            return Self(sets: inputs, note: log.notes, painZone: log.painZone)
        }
        // Unilatéral en reps = séries ordinaires (side = both) : relu comme les autres.
        guard tracking == "reps",
              log.trackingType == nil || log.trackingType == tracking,
              log.equipmentType == equipment,
              // Tous les équipements de ExerciseCalculator (formule de perSideInput pour chacun).
              ["machine", "bodyweight", "barbell", "trap_bar", "smith", "plate_machine", "landmine", "dumbbell",
               "dumbbell_single", "cable_double", "cable_single", "ez_bar", "press", "fixed_weight"].contains(equipment),
              !log.sets.isEmpty else { return nil }
        var inputs: [SetInput] = []
        for raw in log.sets {
            guard Set(raw.keys).isSubset(of: ["weight", "reps", "rir", "rpe", "weight_type"]),
                  let weight = raw["weight"] as? Double, weight.isFinite, weight >= 0,
                  let reps = raw.repsString(), let count = Int(reps), count > 0 else { return nil }
            // Effort optionnel (jamais inventé) : clé absente = OK ; clé présente = valeur valide exigée.
            let rir = raw["rir"] as? Int
            let rpe = raw["rpe"] as? Double
            if raw["rir"] != nil {
                guard let rir, (0...4).contains(rir) else { return nil }
            }
            if raw["rpe"] != nil {
                guard let rpe, rpe.isFinite else { return nil }
            }
            // Série relue avec son équipement (reprise serveur, "" = ligne sans équipement) : convertie
            // avec SA formule et gardée dans SA variante, jamais reconvertie avec celle de la carte.
            let own = raw["weight_type"] as? String
            let eq = own ?? equipment
            let input: Double
            switch eq {
            case "trap_bar":
                guard let bar = log.barWeight, bar.isFinite, bar > 0, weight >= bar else { return nil }
                input = ExerciseCalculator.perSideInput(fromTotal: weight, equipmentType: eq, barWeight: bar)
            case "barbell":
                guard weight >= 45 else { return nil }
                input = ExerciseCalculator.perSideInput(fromTotal: weight, equipmentType: eq)
            default: input = ExerciseCalculator.perSideInput(fromTotal: weight, equipmentType: eq)
            }
            let displayed = displayWeight(input)
            guard displayed.isFinite else { return nil }
            // duration/protocol are inapplicable to this explicitly resolved reps form.
            var set = SetInput(weight: String(displayed), reps: reps, duration: 0, rir: rir, rpe: rpe)
            if own != nil && own != equipment { set.equipment = own }
            inputs.append(set)
        }
        guard inputs.map(\.reps).joined(separator: ",") == log.reps else { return nil }
        return Self(sets: inputs, note: log.notes, painZone: log.painZone, barWeight: log.barWeight)
    }
}

struct DraftSet: Codable {
    var weight: String
    var reps: String
    var rir: Int?            // ancien brouillon avec rir → relu tel quel ; absent → nil
    var duration: Int
    var rpe: Double? = nil
    var distance: String? = nil
    var intensity: String? = nil
    var durationLeft: Int? = nil
    var durationRight: Int? = nil
    var protocolCompleted: Bool? = nil
    var done: Bool? = nil        // encodé seulement si true (octets inchangés pour une série non faite)
    var equipment: String? = nil // SetInput.equipment ; absent = équipement de la carte
}

// MARK: - ExerciseDraftPersistence

struct ExerciseCardDraft: Codable {
    var mobilityChecked: Bool? = nil
    var sets: [DraftSet]
    var sessionNote: String? = nil
    var equipmentType: String? = nil
    var barWeight: Double? = nil
    /// 1 = `done` par série fait foi (4.3). nil = ancien brouillon : index déduit des valeurs, une fois.
    var setStateVersion: Int? = nil
}

// Draft par carte d'exercice. Scopé par (date, session_type, name) pour éviter
// qu'un draft matin fuite en soir (crime Volet C — l'app se positionnait au 3e set
// avec les valeurs matin déjà "loggées" sans geste utilisateur).
enum LocalPersistenceResult: Equatable {
    case accepted, rejectedContext, failed
    /// 4.3 : écriture d'une instance retirée, ignorée. Ni erreur, ni bandeau, ni verrou Day Composer.
    case skippedRetired
}

/// VM-local evidence only: private child editors and source readiness are not certified.
struct ExerciseLocalFlushReceipt {
    fileprivate enum DraftState: Equatable { case absent, present(Data), unreadable }
    fileprivate let owner: UUID
    let editGeneration: UInt64
    fileprivate let epoch: Int
    fileprivate let editor: Data
    fileprivate let expected: DraftState
    fileprivate let painZone: String
}

enum ExerciseLocalFlushOutcome {
    enum UnrepresentedField { case painZone }
    case stable(ExerciseLocalFlushReceipt)
    case rejectedContext, failed
    case nonRepresentableState(UnrepresentedField)
}

struct ExerciseDraftPersistence {
    let date: String
    let sessionType: String
    let exerciseName: String
    var authorization: DayComposerProvenanceStore.Authorization? = nil

    static let keyPrefix = "exo_draft_"
    private var key: String { "\(Self.keyPrefix)\(date)_\(sessionType)_\(exerciseName)" }

    enum Presence: Equatable { case absent, presentDecodable, presentUnreadable }

    /// Raw existence matters: an unreadable payload must never become "no draft".
    func presence() -> Presence {
        guard UserDefaults.standard.object(forKey: key) != nil else { return .absent }
        return loadCard() == nil ? .presentUnreadable : .presentDecodable
    }

    @discardableResult
    func save(_ drafts: [DraftSet], sessionNote: String? = nil) -> Bool {
        saveResult(drafts, sessionNote: sessionNote) == .accepted
    }

    var authorizationIsValid: Bool {
        guard let authorization else { return true }
        guard authorization.context.date == date, authorization.source.rawValue == sessionType,
              case .validated(let id, _) = DayComposerProvenanceStore.shared.admission(
                context: authorization.context, source: authorization.source) else { return false }
        return id == authorization.executionID
    }

    func saveResult(_ drafts: [DraftSet], sessionNote: String? = nil, equipmentType: String? = nil, barWeight: Double? = nil,
                    setStateVersion: Int? = nil) -> LocalPersistenceResult {
        guard authorizationIsValid else { return .rejectedContext }
        guard let data = try? APIService.encoder.encode(ExerciseCardDraft(mobilityChecked: loadCard()?.mobilityChecked, sets: drafts, sessionNote: sessionNote, equipmentType: equipmentType, barWeight: barWeight, setStateVersion: setStateVersion)) else { return .failed }
        // An unchanged restoration/debounce is a no-op, not a classic edit.
        if let previous = UserDefaults.standard.data(forKey: key),
           let oldJSON = try? JSONSerialization.jsonObject(with: previous),
           let newJSON = try? JSONSerialization.jsonObject(with: data),
           let oldCanonical = try? JSONSerialization.data(withJSONObject: oldJSON, options: .sortedKeys),
           let newCanonical = try? JSONSerialization.data(withJSONObject: newJSON, options: .sortedKeys),
           oldCanonical == newCanonical { return .accepted }
        let saved = DayComposerProvenanceStore.shared.mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return saved && UserDefaults.standard.data(forKey: key) == data ? .accepted : .failed
    }

    func load() -> [DraftSet]? {
        loadCard()?.sets
    }

    func loadCard() -> ExerciseCardDraft? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        if let draft = try? APIService.decoder.decode(ExerciseCardDraft.self, from: data) { return draft }
        // Existing drafts stored only the set array under this same key.
        guard let sets = try? APIService.decoder.decode([DraftSet].self, from: data) else { return nil }
        return ExerciseCardDraft(sets: sets)
    }

    /// Uses the existing card draft, without manufacturing a set or a log.
    @discardableResult
    func saveMobilityChecked(_ checked: Bool) -> Bool {
        guard authorizationIsValid, presence() != .presentUnreadable else { return false }
        var card = loadCard() ?? ExerciseCardDraft(sets: [])
        card.mobilityChecked = checked
        guard let data = try? APIService.encoder.encode(card) else { return false }
        let saved = DayComposerProvenanceStore.shared.mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return saved && loadCard()?.mobilityChecked == checked
    }

    /// Contenu brut de la clé (nil = absente) : copie exacte pour l'annulation d'une modification.
    func rawData() -> Data? { UserDefaults.standard.data(forKey: key) }

    /// Remet la clé EXACTEMENT dans l'état copié (octets identiques, ou supprimée si elle était absente),
    /// par le même chemin autorisé que save/clear (provenance Day Composer).
    @discardableResult
    func restoreRaw(_ data: Data?) -> LocalPersistenceResult {
        guard authorizationIsValid else { return .rejectedContext }
        let done = DayComposerProvenanceStore.shared.mutate(date: date, sessionType: sessionType, authorization: authorization) {
            if let data { UserDefaults.standard.set(data, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        return done && UserDefaults.standard.data(forKey: key) == data ? .accepted : .failed
    }

    @discardableResult
    func clear() -> LocalPersistenceResult {
        guard authorizationIsValid else { return .rejectedContext }
        let cleared = DayComposerProvenanceStore.shared.mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        return cleared && UserDefaults.standard.object(forKey: key) == nil ? .accepted : .failed
    }

    /// Purge : (a) tous les drafts au ancien format "exo_draft_<name>" (orphelins
    /// par le changement de clé), (b) les drafts nouveau format dont la date < currentDate.
    /// Appelée au démarrage app à côté de SeanceSplitStore.purgeOldEntries.
    static func purgeOldExerciseDrafts(currentDate: String) {
        let defaults = UserDefaults.standard
        for k in defaults.dictionaryRepresentation().keys where k.hasPrefix(keyPrefix) {
            let suffix = String(k.dropFirst(keyPrefix.count))
            // Nouveau format : "<date>_<sessionType>_<name>" — 1er segment = date ISO 10 char.
            let firstUnderscore = suffix.firstIndex(of: "_")
            let firstSegment = firstUnderscore.map { String(suffix[suffix.startIndex..<$0]) } ?? suffix
            let isNewFormat = firstSegment.count == 10 && firstSegment.split(separator: "-").count == 3
            if isNewFormat {
                if firstSegment < currentDate {
                    let remainder = String(suffix.dropFirst(firstSegment.count + 1))
                    if let source = ["morning", "evening"].first(where: { remainder.hasPrefix($0 + "_") }) {
                        DayComposerProvenanceStore.shared.mutate(date: firstSegment, sessionType: source) {
                            defaults.removeObject(forKey: k)
                        }
                    } else {
                        defaults.removeObject(forKey: k)
                    }
                }
            } else {
                // Ancien format sans date → orphelin, purge inconditionnelle
                defaults.removeObject(forKey: k)
            }
        }
    }
}

// MARK: - ExerciseCalculator

enum ExerciseCalculator {

    /// Minutes nettes d'une séance : arrondi au supérieur, minimum 1 min.
    /// Règle unique : chronomètre de la Séance normale et durée réelle de Ma journée.
    static func netDurationMinutes(seconds: Double) -> Int {
        max(1, Int(ceil(seconds / 60.0)))
    }

    /// Séries effectivement proposées en séance : mobilité = 1 (checklist), sinon setsCount.
    /// Source unique pour l'exécution et la durée estimée de Ma journée.
    static func effectiveSetsCount(scheme: String, prescription: ExercisePrescription?, tracking: String) -> Int? {
        tracking == "mobility" ? 1 : setsCount(scheme: scheme, prescription: prescription)
    }

    /// Séries = prescription de la séance (serveur), sinon nombre avant « x » du schéma.
    /// nil = schéma absent ou illisible : l'appelant affiche l'erreur, jamais de 3 inventé.
    static func setsCount(scheme: String, prescription: ExercisePrescription?) -> Int? {
        if let p = prescription { return max(1, min(p.sets, 12)) }
        let s = scheme.lowercased()
        guard let x = s.firstIndex(of: "x"),
              let n = Int(s[s.startIndex..<x].trimmingCharacters(in: .whitespaces)) else { return nil }
        return max(1, min(n, 12))
    }

    /// Fourchette de reps du jour (source unique : « cible » Focus, reps proposées) :
    /// prescription, sinon partie reps du schéma (« 4x5-8 » → 5...8, « 3x10 » → 10...10). Nil si non numérique.
    static func repRange(scheme: String, prescription: ExercisePrescription?) -> ClosedRange<Int>? {
        if let p = prescription { return min(p.repMin, p.repMax)...max(p.repMin, p.repMax) }
        let parts = scheme.lowercased().split(separator: "x", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let bounds = parts[1].split(separator: "-").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let lo = bounds.first ?? nil else { return nil }
        let hi = bounds.count > 1 ? (bounds[1] ?? lo) : lo
        return min(lo, hi)...max(lo, hi)
    }

    // "4x40m" → 40. Nil sinon. Placeholder du champ Distance (carry).
    static func distanceTarget(scheme: String) -> Int? {
        let s = scheme.lowercased()
        guard let x = s.firstIndex(of: "x") else { return nil }
        let after = s[s.index(after: x)...]
        let digits = after.prefix { $0.isNumber }
        guard let n = Int(digits), n > 0,
              after.dropFirst(digits.count).hasPrefix("m") else { return nil }
        return n
    }

    /// RPE de l'exercice = moyenne des RIR SAISIS ; nil si aucun (pas de 7 inventé).
    static func exerciseRPE(sets: [SetInput]) -> Double? {
        let rirs = sets.compactMap(\.rir)
        guard !rirs.isEmpty else { return nil }
        let avgRIR = Int((Double(rirs.reduce(0, +)) / Double(rirs.count)).rounded())
        return RPEHelper.rirToRPE(min(avgRIR, 4))
    }

    /// Équipements saisis par côté (ou par bras) et comptés ×2.
    static let doubledEquipment: Set<String> = ["barbell", "trap_bar", "smith", "plate_machine", "dumbbell", "cable_double"]

    /// FORMULE UNIQUE saisie → total (lot 1 équipement, 2026-12-17) ; exercise_logs.weight = ce total.
    /// barbell ×2 + 45 · trap_bar ×2 + barre du catalogue · smith, plate_machine (sans barre ni
    /// chariot), dumbbell, cable_double ×2 · tel quel : landmine (plaques seules), ez_bar,
    /// cable_single, machine, dumbbell_single (un seul haltère), press, fixed_weight, bodyweight.
    static func totalWeight(for input: Double, equipmentType: String, barWeight: Double = 45) -> Double {
        switch equipmentType {
        case "barbell":  return input * 2 + 45
        case "trap_bar": return input * 2 + barWeight
        case let e where doubledEquipment.contains(e): return input * 2
        default:         return input
        }
    }

    /// Inverse exact de `totalWeight` (saisie par côté depuis un total), plancher 0.
    static func perSideInput(fromTotal w: Double, equipmentType: String, barWeight: Double = 45) -> Double {
        switch equipmentType {
        case "barbell":  return max(0, (w - 45) / 2)
        case "trap_bar": return max(0, (w - barWeight) / 2)
        case let e where doubledEquipment.contains(e): return w / 2
        default:         return w
        }
    }

    static func inputHint(currentWeight: Double, equipmentType: String, barWeight: Double = 45) -> Double {
        guard currentWeight > 0 else { return 0 }
        if equipmentType == "bodyweight" { return 0 }
        return perSideInput(fromTotal: currentWeight, equipmentType: equipmentType, barWeight: barWeight)
    }

    static func warmupSets(currentWeight: Double) -> [(pct: Int, weight: Double)] {
        guard currentWeight > 0 else { return [] }
        let ud = UserDefaults.standard
        let p1 = ud.object(forKey: "warmup_pct_1") as? Int ?? 40
        let p2 = ud.object(forKey: "warmup_pct_2") as? Int ?? 60
        let p3 = ud.object(forKey: "warmup_pct_3") as? Int ?? 80
        let round2_5: (Double) -> Double = { round($0 / 2.5) * 2.5 }
        return [(p1, round2_5(currentWeight * Double(p1) / 100)),
                (p2, round2_5(currentWeight * Double(p2) / 100)),
                (p3, round2_5(currentWeight * Double(p3) / 100))]
    }

    /// Valeur exacte par côté extraite des sets bruts de la dernière séance.
    /// Renvoie nil UNIQUEMENT si les sets bruts sont absents (pas de données historiques
    /// disponibles pour ce set). "0.0" est une valeur exacte légitime — ex : barbell à la
    /// barre seule (45 lbs total → 0 par côté), bodyweight sans charge additionnelle.
    /// Sert la restitution stricte (fillFromLastSession) ET le hint indicatif (perSetHint).
    static func perSideExact(for index: Int, weightData: WeightData?, equipmentType: String, barWeight: Double = 45) -> String? {
        guard let lastSets = weightData?.history?.first?.sets,
              index < lastSets.count else { return nil }
        let perSide = ExerciseCalculator.perSideInput(fromTotal: lastSets[index].weight,
                                                      equipmentType: equipmentType, barWeight: barWeight)
        return UnitSettings.shared.inputStr(perSide)
    }

    static func perSetHint(for index: Int, weightData: WeightData?, equipmentType: String, barWeight: Double = 45) -> String {
        // Comportement strictement inchangé vs pré-refactor :
        // - sets absents → tombe sur hint (moyenne / currentWeight).
        // - sets présents + bodyweight → "0.0" (usage attendu par les suggestions).
        // - sets présents + perSide = 0 (barre seule) → hint fallback (perSide 0 n'est pas
        //   une SUGGESTION utile ; la restitution stricte utilise perSideExact directement).
        if let exact = perSideExact(for: index, weightData: weightData, equipmentType: equipmentType, barWeight: barWeight),
           equipmentType == "bodyweight" || (Double(exact) ?? 0) > 0 {
            return exact
        }
        let units = UnitSettings.shared
        let hint = inputHint(currentWeight: weightData?.currentWeight ?? 0, equipmentType: equipmentType, barWeight: barWeight)
        return hint > 0 ? units.inputStr(hint) : "0.0"
    }

    static func formatDuration(_ secs: Int) -> String {
        guard secs >= 60 else { return "\(secs)s" }
        let m = secs / 60; let s = secs % 60
        return s > 0 ? "\(m)m\(s)s" : "\(m)m"
    }

    // ponytail: liste plyo horizontale — 2 entrées. Migrer vers colonne
    // catalogue si >~10 exos ou classification dynamique côté Vince.
    private static let plyoHorizontal: Set<String> = ["Broad Jump", "Lateral Bound"]
    static func plyoUnitLabel(for name: String) -> String {
        plyoHorizontal.contains(name) ? "m" : "cm"   // default cm (vertical)
    }
    static func plyoMetricLabel(for name: String) -> String {
        plyoHorizontal.contains(name) ? "Distance (m)" : "Hauteur (cm)"
    }

    static func repsStr(sets: [SetInput], trackingType: String = "reps", isUnilateral: Bool = false) -> String {
        // Switch exhaustif — une branche par tracking_type (7 valeurs CHECK DB 087a).
        // Default = fatal (assert dev + logger prod) : un type inconnu n'est jamais silencieux.
        switch trackingType {
        case "reps", "plyo":
            // plyo (sauts par set) = même sémantique CSV que reps.
            return sets.compactMap { $0.reps.isEmpty ? nil : $0.reps }.joined(separator: ",")
        case "time":
            return sets.map { s in
                isUnilateral
                    ? String((s.durationLeft ?? 0) + (s.durationRight ?? 0))
                    : String(s.duration)
            }.joined(separator: ",")
        case "carry":
            return sets.compactMap { $0.distance.isEmpty ? nil : $0.distance }.joined(separator: ",")
        case "protocol", "mobility", "interval", "cardio":
            // Placeholder canLog + backend reps_str NOT NULL (workout_logging.py:83).
            // Vraie donnée = duration/intensity/distance (colonnes top-level 087a).
            return "1"
        default:
            assertionFailure("repsStr: trackingType inconnu \(trackingType)")
            exerciseLogger.error("repsStr: trackingType inconnu \(trackingType, privacy: .public)")
            return "1"
        }
    }
}

// MARK: - ExerciseViewModel

@MainActor
final class ExerciseViewModel: ObservableObject {

    #if DEBUG
    /// Seam de test (étape 4.1) : instances vivantes par exercice — prouve qu'une bascule
    /// liste ↔ Focus n'ouvre jamais deux evm sur le même exercice. Absent des builds Release.
    nonisolated(unsafe) static var debugLiveCount: [String: Int] = [:]
    deinit { Self.debugLiveCount[name, default: 1] -= 1 }
    /// Seam de test (4.3) : accès aux instances vivantes, références faibles.
    /// Références faibles en Swift pur (NSHashTable.add autorelease l'objet et retarde sa libération).
    struct DebugWeakRef { weak var vm: ExerciseViewModel? }
    nonisolated(unsafe) static var debugLiveRefs: [DebugWeakRef] = []
    static var debugLive: [ExerciseViewModel] { debugLiveRefs.compactMap(\.vm) }
    #endif

    // Config (immutable after init)
    let occurrenceKey: String?
    let name: String
    let scheme: String
    let weightData: WeightData?
    /// Barre droite : 45 fixe. Trap bar : poids du catalogue (ou du brouillon) ; inconnu → log bloqué
    /// (`logBlockedReason`), la valeur 45 ne sert alors qu'à l'affichage.
    var barWeight: Double { restoredBarWeight ?? weightData?.barWeight ?? 45 }
    /// Poids de trap bar connu, seulement si la carte ou une de ses séries est à la trap bar.
    var trapBarWeight: Double? {
        guard equipmentType == "trap_bar" || sets.contains(where: { $0.equipment == "trap_bar" }) else { return nil }
        return restoredBarWeight ?? weightData?.barWeight
    }
    private var restoredBarWeight: Double?
    @Published var equipmentType: String
    let trackingType: String
    let isUnilateral: Bool
    let bodyWeight: Double
    let isSecondSession: Bool
    let isBonusSession: Bool
    let restSeconds: Int?
    let prescription: ExercisePrescription?
    let suggestion: ProgressionSuggestion?
    let sessionDate: String
    let reconstructionMetadata: ExerciseReconstructionMetadata?
    private let draftAuthorization: DayComposerProvenanceStore.Authorization?
    private let validateLocalPersistence: (() -> LocalPersistenceResult)?

    // Published state (was @State in ExerciseCard)
    @Published var sets: [SetInput] = [] {
        didSet {
            if !isHydratingRecovery && !isInitializingSets &&
                canonical(ExerciseCardDraft(sets: draftSets(oldValue))) != canonical(ExerciseCardDraft(sets: draftSets(sets))) {
                localEditGeneration += 1
            }
        }
    }
    @Published var showHistory = false
    @Published var logStatus: LogStatus? = nil
    // Auto-calculé depuis le RIR moyen des sets (ne plus modifier manuellement)
    var exerciseRPE: Double? { ExerciseCalculator.exerciseRPE(sets: sets) }
    @Published var painZone: String = "" {
        didSet {
            if !isHydratingRecovery && painZone != oldValue { localEditGeneration += 1 }
        }
    }
    @Published var setBySetMode: Bool = false
    @Published var currentSetIndex: Int = 0
    @Published var showWarmup: Bool = false
    @Published var isLogged = false
    @Published var isEditing = false {
        didSet { if !isEditing { editSnapshot = nil } }   // mise à jour acceptée ou annulée : plus rien à restaurer
    }

    /// État copié au début d'une modification (Focus « Modifier » / « + Ajouter une série », crayon de la Liste).
    private struct EditSnapshot { let sets: [SetInput]; let index: Int; let setBySetMode: Bool; let draft: Data? }
    private var editSnapshot: EditSnapshot?
    var canCancelEdit: Bool { isEditing && editSnapshot != nil }

    /// Début d'une modification d'un exercice loggé — mécanisme UNIQUE (Focus et Liste).
    func beginEdit() {
        editSnapshot = EditSnapshot(sets: sets, index: currentSetIndex, setBySetMode: setBySetMode,
                                    draft: draftStore.rawData())
        isEditing = true
    }

    /// Annulation : aucune écriture en attente, séries restaurées sans réarmer d'écriture, clé du brouillon
    /// remise à l'identique (ou supprimée). Aucun envoi. Refus d'écriture → modification conservée, issue signalée.
    @discardableResult
    func cancelEdit() -> LocalPersistenceResult {
        guard isEditing, let snapshot = editSnapshot else { return .accepted }
        guard !isRetired else { return ignoredRetiredWrite("cancelEdit") }
        let permission = writePermission()
        guard permission == .accepted else { recordPersistenceResult(permission); return permission }
        cancelSetsDraftDebounce()
        defer { installSetsDraftDebounce() }
        isHydratingRecovery = true
        sets = snapshot.sets
        currentSetIndex = snapshot.index
        setBySetMode = snapshot.setBySetMode
        isHydratingRecovery = false
        let result = draftStore.restoreRaw(snapshot.draft)
        recordPersistenceResult(result)
        establishHydratedBaseline()                   // référence d'égalité = état restauré (pas une saisie)
        isEditing = false
        return result
    }
    @Published var isSkipped = false

    /// Existing in-memory skip state; never creates a log or touches entered sets.
    @discardableResult
    func setSkipped(_ value: Bool, alreadyLoggedViaBinding: Bool = false) -> Bool {
        guard !isLogged, !alreadyLoggedViaBinding, writePermission() == .accepted else { return false }
        isSkipped = value
        return true
    }

    @Published var sessionNote: String = "" {
        didSet {
            if !isClearingDraft && !isHydratingRecovery {
                if !isInitializingSets && sessionNote != oldValue { localEditGeneration += 1 }
                saveDraft()
            }
        }
    }
    private var isClearingDraft = false
    private var isHydratingRecovery = false
    private var isInitializingSets = false
    private var didHydrateRecovery = false
    private var draftEpoch = 0
    @Published private(set) var localPersistenceIssue: LocalPersistenceResult?
    @Published private(set) var cleanupPending = false

    func recordPersistenceResult(_ result: LocalPersistenceResult) {
        guard result != .skippedRetired else { return }
        localPersistenceIssue = result == .accepted ? nil : result
    }

    @Published private(set) var draftSavedAt: Date? = nil
    // W-B2 — expose network log errors so ExerciseCard can display a banner
    @Published var logError: String? = nil
    private var setsDraftDebounceCancellable: AnyCancellable?
    private(set) var hasPendingSetsPersistence = false
    /// Incrémenté uniquement par une vraie saisie (jamais à l'hydratation ni à l'initialisation des séries) :
    /// c'est le signal qui arme la première écriture du brouillon (cebfa2e2). Lot 0 : démarre aussi la séance.
    private(set) var localEditGeneration: UInt64 = 0 {
        didSet { onLocalEdit?() }
    }
    var onLocalEdit: (() -> Void)?
    private let flushIdentity = UUID()
    private var baselineEditor: Data?
    private var baselineDraft: ExerciseLocalFlushReceipt.DraftState = .absent
    private var baselinePainZone = ""

    init(name: String, scheme: String, weightData: WeightData?, equipmentType: String = "machine",
         trackingType: String = "reps", isUnilateral: Bool = false, bodyWeight: Double = 0,
         isSecondSession: Bool = false, isBonusSession: Bool = false,
         restSeconds: Int? = nil, prescription: ExercisePrescription? = nil,
         suggestion: ProgressionSuggestion? = nil,
         sessionDate: String = "", reconstructionMetadata: ExerciseReconstructionMetadata? = nil,
         draftAuthorization: DayComposerProvenanceStore.Authorization? = nil,
         validateLocalPersistence: (() -> LocalPersistenceResult)? = nil, occurrenceKey: String? = nil) {
        #if DEBUG
        Self.debugLiveCount[name, default: 0] += 1
        #endif
        self.occurrenceKey = occurrenceKey
        self.draftAuthorization = draftAuthorization
        self.validateLocalPersistence = validateLocalPersistence
        self.reconstructionMetadata = reconstructionMetadata
        self.name            = name
        self.scheme          = scheme
        self.weightData      = weightData
        self.equipmentType   = equipmentType
        self.trackingType    = trackingType
        self.isUnilateral    = isUnilateral
        self.bodyWeight      = bodyWeight
        self.isSecondSession = isSecondSession
        self.isBonusSession  = isBonusSession
        self.restSeconds     = restSeconds
        self.prescription    = prescription
        self.suggestion      = suggestion
        self.sessionDate     = sessionDate

        baselineEditor = canonical(currentDraft)
        installSetsDraftDebounce()
        #if DEBUG
        Self.debugLiveRefs.removeAll { $0.vm == nil }
        Self.debugLiveRefs.append(DebugWeakRef(vm: self))
        #endif
    }

    private func installSetsDraftDebounce() {
        setsDraftDebounceCancellable = $sets
            .dropFirst()
            .filter { [weak self] _ in self?.isHydratingRecovery != true }
            .handleEvents(receiveOutput: { [weak self] _ in self?.hasPendingSetsPersistence = true })
            .map { [weak self] _ in self?.draftEpoch }
            .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
            .sink { [weak self] epoch in
                guard let self, self.draftAuthorization == nil || epoch == self.draftEpoch else { return }
                self.hasPendingSetsPersistence = false
                self.saveDraft()
            }
    }

    /// 4.3 : carte démontée (bascule liste ↔ Focus, onglet, navigation). SwiftUI peut garder
    /// l'ancienne instance 1 à 3 s : une fois retirée, elle n'écrit plus jamais le brouillon.
    private(set) var isRetired = false

    /// Écrit tout de suite une saisie dont l'écriture différée (0,5 s) est encore armée.
    func flushPendingDraft() {
        if hasPendingSetsPersistence { saveDraft() }
    }

    /// Flush, puis plus aucune écriture. Pas d'incrément de draftEpoch : les reçus Day Composer restent valides.
    func retire() {
        flushPendingDraft()
        setsDraftDebounceCancellable?.cancel()
        setsDraftDebounceCancellable = nil
        hasPendingSetsPersistence = false
        isRetired = true
    }

    /// Même instance réaffichée (retour d'onglet, pop de navigation).
    func reactivate() {
        guard isRetired else { return }
        isRetired = false
        installSetsDraftDebounce()
    }

    private func ignoredRetiredWrite(_ operation: String) -> LocalPersistenceResult {
        #if DEBUG
        print("[ExerciseViewModel] écriture ignorée (\(operation)) : instance retirée — \(name)")
        #endif
        return .skippedRetired
    }

    private func cancelSetsDraftDebounce() {
        setsDraftDebounceCancellable?.cancel()
        setsDraftDebounceCancellable = nil
        draftEpoch += 1
        hasPendingSetsPersistence = false
    }

    // MARK: - Computed

    var isTimeBased: Bool { trackingType == "time" }
    /// Données de l'équipement actuel de la carte, telles que calculées par le serveur ; nil = rien à proposer.
    var equipmentData: WeightData? { weightData?.byEquipment?[equipmentType] }
    var currentWeight: Double { equipmentData?.currentWeight ?? 0 }
    var lastReps: String { equipmentData?.lastReps ?? "—" }
    var isFirstTime: Bool { weightData?.history?.isEmpty ?? true }

    /// Schéma absent ou illisible → aucune série proposée ; la carte affiche l'erreur (schemeUnreadable).
    var setsCount: Int { ExerciseCalculator.effectiveSetsCount(scheme: scheme, prescription: prescription, tracking: trackingType) ?? 0 }
    var schemeUnreadable: Bool { ExerciseCalculator.effectiveSetsCount(scheme: scheme, prescription: prescription, tracking: trackingType) == nil }

    var avgWeight: Double? {
        var sum = 0.0; var count = 0
        for s in sets {
            if let v = Double(s.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), v > 0 || (equipmentType == "trap_bar" && v == 0) {
                sum += v; count += 1
            }
        }
        return count > 0 ? sum / Double(count) : nil
    }

    var canLog: Bool { logBlockedReason() == nil }

    var repsStr: String { ExerciseCalculator.repsStr(sets: sets, trackingType: trackingType, isUnilateral: isUnilateral) }

    var lastRepsParts: [String] { lastReps.split(separator: ",").map(String.init) }

    var warmupSets: [(pct: Int, weight: Double)] { ExerciseCalculator.warmupSets(currentWeight: currentWeight) }

    var inputHint: Double { ExerciseCalculator.inputHint(currentWeight: currentWeight, equipmentType: equipmentType, barWeight: barWeight) }

    // MARK: - Progressive Overload (comparaison live vs dernière séance)

    /// Baseline de progression = dernière séance d'un jour ANTÉRIEUR (date < sessionDate).
    /// La séance 2 ne se compare jamais au matin même (volume complémentaire ≠ compétition
    /// intra-jour). Décision Vince 2026-07-13.
    /// Dégradation douce si sessionDate indisponible ("") → history.first (comportement pré-fix).
    private func firstPriorHistoryEntry() -> WeightHistoryEntry? {
        guard let history = equipmentData?.history else { return nil }
        guard !sessionDate.isEmpty else { return history.first }
        return history.first(where: { ($0.date ?? "") < sessionDate })
    }

    /// 4.7 : même série la dernière fois — même base que la surcharge (firstPriorHistoryEntry, jour antérieur).
    /// Charge = SetEntry.weight, déjà TOTALE (payload iOS `setTotal`, serveur total_weight = weight). Nil si la
    /// série n'existait pas ou si ses reps ne sont pas lisibles.
    func lastTimeSet(at index: Int) -> (totalLbs: Double, reps: Int)? {
        guard let sets = firstPriorHistoryEntry()?.sets, sets.indices.contains(index),
              let reps = Int(sets[index].reps.trimmingCharacters(in: .whitespaces)) else { return nil }
        return (sets[index].weight, reps)
    }

    /// Feature désactivée pour tracking par temps uniquement.
    /// Bodyweight pur : target volume nil (v=0), overload reste actif sur les reps.
    /// Bodyweight lesté : target volume et reps disponibles via sets_json historiques.
    /// Nouvel exo (aucun historique) : les deux targets sont nil → overload caché.
    var overloadEnabled: Bool {
        guard !isTimeBased else { return false }
        return overloadTargetReps != nil || overloadTargetVolumeLbs != nil
    }

    /// Σ reps de tous les sets de la dernière occurrence ANTÉRIEURE de cet exo. nil si history vide.
    var overloadTargetReps: Int? {
        guard let last = firstPriorHistoryEntry()?.sets, !last.isEmpty else { return nil }
        var total = 0
        for s in last {
            if let r = Int(s.reps.trimmingCharacters(in: .whitespaces)) { total += r }
        }
        return total > 0 ? total : nil
    }

    /// Volume total (LBS storage) de la dernière occurrence ANTÉRIEURE, calculé à la lecture backend.
    var overloadTargetVolumeLbs: Double? {
        guard let v = firstPriorHistoryEntry()?.exerciseVolume, v > 0 else { return nil }
        return v
    }

    /// Σ reps saisies dans les sets en cours. Entrées vides ou invalides ignorées.
    var overloadCurrentReps: Int {
        var total = 0
        for s in sets {
            if let r = Int(s.reps.trimmingCharacters(in: .whitespaces)), r > 0 { total += r }
        }
        return total
    }

    /// Volume live en LBS storage. Miroir strict de la formule logExercise :
    /// input display → UnitSettings.toStorage(LBS) → totalWeight(equipmentType) × reps.
    /// C'est cette formule qui doit être utilisée pour rester comparable au
    /// exerciseVolume calculé côté backend.
    var overloadCurrentVolumeLbs: Double {
        let units = UnitSettings.shared
        var total = 0.0
        for s in sets {
            let wStr = s.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            let eq = equipment(of: s)
            guard let wDisplay = Double(wStr), wDisplay > 0 || (eq == "trap_bar" && wDisplay == 0) else { continue }
            guard let reps = Int(s.reps.trimmingCharacters(in: .whitespaces)), reps > 0 else { continue }
            let setTotal = ExerciseCalculator.totalWeight(for: units.toStorage(wDisplay), equipmentType: eq, barWeight: barWeight)
            total += setTotal * Double(reps)
        }
        return total
    }

    /// Vrai dès qu'une des deux cibles est STRICTEMENT dépassée.
    /// Égaler la dernière séance ne compte pas.
    var overloadReached: Bool {
        if let t = overloadTargetReps,      overloadCurrentReps      > t { return true }
        if let t = overloadTargetVolumeLbs, overloadCurrentVolumeLbs > t { return true }
        return false
    }

    // MARK: - Draft persistence

    private var sessionTypeForDraft: String {
        if isBonusSession { return "bonus" }
        if isSecondSession { return "evening" }
        return "morning"
    }
    private var draftStore: ExerciseDraftPersistence {
        ExerciseDraftPersistence(date: sessionDate, sessionType: sessionTypeForDraft, exerciseName: occurrenceKey ?? name,
                                 authorization: draftAuthorization)
    }

    private func writePermission() -> LocalPersistenceResult {
        guard draftStore.authorizationIsValid else { return .rejectedContext }
        return validateLocalPersistence?() ?? .accepted
    }

    private func draftSets(_ inputs: [SetInput]) -> [DraftSet] {
        inputs.map {
            DraftSet(weight: $0.weight, reps: $0.reps, rir: $0.rir, duration: $0.duration, rpe: $0.rpe,
                     distance: $0.distance.isEmpty ? nil : $0.distance,
                     intensity: $0.intensity.isEmpty ? nil : $0.intensity,
                     durationLeft: $0.durationLeft, durationRight: $0.durationRight,
                     protocolCompleted: $0.protocolCompleted ? true : nil,
                     done: $0.done ? true : nil, equipment: $0.equipment)
        }
    }

    /// Saisie pas encore écrite : enregistrement différé armé, ou écart avec le dernier
    /// brouillon enregistré. Faux ⇒ aucune écriture ne peut partir sans nouvelle saisie.
    var hasUnpersistedEdits: Bool {
        hasPendingSetsPersistence || canonical(currentDraft) != baselineEditor
    }

    private var currentDraft: ExerciseCardDraft {
        ExerciseCardDraft(sets: draftSets(sets), sessionNote: sessionNote,
            // Équipement de la journée (changement en séance) : survit à un redémarrage de l'app.
            equipmentType: equipmentType,
            barWeight: trapBarWeight,
            setStateVersion: Self.setStateVersion)
    }

    private func canonical(_ draft: ExerciseCardDraft) -> Data? {
        guard let bytes = try? APIService.encoder.encode(draft),
              let json = try? JSONSerialization.jsonObject(with: bytes) else { return nil }
        return try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
    }

    private func persistedDraftState() -> ExerciseLocalFlushReceipt.DraftState {
        switch draftStore.presence() {
        case .absent: return .absent
        case .presentUnreadable: return .unreadable
        case .presentDecodable:
            guard let draft = draftStore.loadCard(), let data = canonical(draft) else { return .unreadable }
            return .present(data)
        }
    }

    private func establishHydratedBaseline() {
        baselineEditor = canonical(currentDraft)
        baselineDraft = persistedDraftState()
        baselinePainZone = painZone
    }

    /// Cancels the old deadline even on refusal. Rearming never replays its current value.
    /// This does not log, clear recovery, or certify private ExerciseCard child state.
    func flushPendingLocalPersistence() -> ExerciseLocalFlushOutcome {
        let permission = writePermission() // Authorization precedes every equality/no-op path.
        cancelSetsDraftDebounce()
        defer { installSetsDraftDebounce() }
        guard permission == .accepted else {
            recordPersistenceResult(permission)
            return permission == .rejectedContext ? .rejectedContext : .failed
        }
        guard !cleanupPending, !isHydratingRecovery, !isInitializingSets,
              let editor = canonical(currentDraft) else {
            recordPersistenceResult(.failed)
            return .failed
        }
        guard painZone == baselinePainZone else { return .nonRepresentableState(.painZone) }
        let generation = localEditGeneration
        let epoch = draftEpoch
        if editor != baselineEditor {
            let result = saveDraft()
            guard result == .accepted else {
                recordPersistenceResult(result)
                return result == .rejectedContext ? .rejectedContext : .failed
            }
        }
        let finalPermission = writePermission()
        guard finalPermission == .accepted else {
            recordPersistenceResult(finalPermission)
            return finalPermission == .rejectedContext ? .rejectedContext : .failed
        }
        guard baselineDraft != .unreadable, persistedDraftState() == baselineDraft,
              canonical(currentDraft) == editor, painZone == baselinePainZone,
              localEditGeneration == generation, draftEpoch == epoch else {
            recordPersistenceResult(.failed)
            return .failed
        }
        recordPersistenceResult(.accepted)
        return .stable(.init(owner: flushIdentity, editGeneration: localEditGeneration,
                             epoch: draftEpoch, editor: editor, expected: baselineDraft, painZone: painZone))
    }

    /// Readback only. The optional parent validator may update its own context-lock state.
    func verifyLocalPersistence(_ receipt: ExerciseLocalFlushReceipt) -> Bool {
        receipt.owner == flushIdentity && receipt.editGeneration == localEditGeneration &&
        receipt.epoch == draftEpoch && !hasPendingSetsPersistence && !cleanupPending &&
        !isHydratingRecovery && !isInitializingSets && writePermission() == .accepted &&
        canonical(currentDraft) == receipt.editor && receipt.painZone == painZone &&
        painZone == baselinePainZone && receipt.expected != .unreadable &&
        persistedDraftState() == receipt.expected
    }

    @discardableResult
    func saveDraft() -> LocalPersistenceResult {
        guard !isRetired else { return ignoredRetiredWrite("saveDraft") }
        let permission = writePermission()
        guard permission == .accepted else {
            recordPersistenceResult(permission)
            return permission
        }
        let projection = currentDraft
        let result = draftStore.saveResult(projection.sets, sessionNote: projection.sessionNote,
            equipmentType: projection.equipmentType, barWeight: projection.barWeight,
            setStateVersion: projection.setStateVersion)
        if draftAuthorization != nil { recordPersistenceResult(result) }
        if result == .accepted {
            baselineEditor = canonical(projection)
            baselineDraft = baselineEditor.map { .present($0) } ?? .unreadable
            draftSavedAt = Date()
        }
        return result
    }

    @discardableResult
    func clearDraft() -> LocalPersistenceResult {
        guard !isRetired else { return ignoredRetiredWrite("clearDraft") }
        let permission = writePermission()
        guard permission == .accepted else {
            recordPersistenceResult(permission)
            return permission
        }
        isClearingDraft = true
        defer { isClearingDraft = false }
        let result = draftStore.clear()
        if draftAuthorization != nil {
            recordPersistenceResult(result)
            guard result == .accepted else { return result }
        }
        // Écriture différée armée avant l'effacement (saisie < 0,5 s avant le log, remplissage Focus) : annulée
        // pour TOUTES les séances, sinon elle réécrit un brouillon après le log (diagnostic 2026-11-29).
        if result == .accepted {
            cancelSetsDraftDebounce()
            installSetsDraftDebounce()
        }
        sessionNote = ""
        if result == .accepted {
            baselineEditor = canonical(currentDraft)
            baselineDraft = .absent
        }
        return result
    }

    // MARK: - Methods

    func totalWeight(for input: Double) -> Double { ExerciseCalculator.totalWeight(for: input, equipmentType: equipmentType, barWeight: barWeight) }

    /// Équipement d'une série : figé si elle a été validée avant un changement, sinon celui de la carte.
    func equipment(of set: SetInput) -> String { set.equipment ?? equipmentType }
    /// Carte à plusieurs équipements : chaque série affiche alors le sien.
    var hasMixedEquipment: Bool { Set(sets.map(equipment(of:))).count > 1 }

    /// Changement d'équipement en séance : vaut pour les séries suivantes et pour la journée (brouillon).
    /// Les séries déjà validées gardent leur équipement, donc leur total. Programme et catalogue intacts.
    func switchEquipment(to value: String) {
        guard value != equipmentType else { return }
        for i in sets.indices where sets[i].done && sets[i].equipment == nil {
            sets[i].equipment = equipmentType
        }
        equipmentType = value
    }
    func perSetHint(for index: Int) -> String { ExerciseCalculator.perSetHint(for: index, weightData: equipmentData, equipmentType: equipmentType, barWeight: barWeight) }

    /// Reps proposées — règle UNIQUE (E point 3 / point A), placeholder de la liste et Focus :
    /// même série la dernière fois, sinon BAS de la fourchette du jour, sinon dernière valeur connue. Nil si rien.
    func proposedReps(for index: Int) -> Int? {
        let last = lastRepsParts.map { Double($0.trimmingCharacters(in: .whitespaces)).map { Int($0) } }
        if last.indices.contains(index), let v = last[index] { return v }
        if let range = ExerciseCalculator.repRange(scheme: scheme, prescription: prescription) { return range.lowerBound }
        return last.last ?? nil
    }

    /// Charge proposée (saisie telle que tapée, par côté si l'équipement l'exige) : même source que
    /// le placeholder de la liste (perSetHint). Nil si aucune charge connue (hors poids du corps).
    func proposedWeightInput(for index: Int) -> String? {
        let hint = perSetHint(for: index)
        if equipmentType == "bodyweight" { return nil }        // lest facultatif : jamais proposé
        return (Double(hint.replacingOccurrences(of: ",", with: ".")) ?? 0) > 0 ? hint : nil
    }

    /// Focus (4.4a, décision (a)) : complète la série `index` avec les valeurs AFFICHÉES (saisies, sinon
    /// proposées). Renvoie les valeurs d'avant pour annuler si l'avancée n'a pas lieu ; nil si une valeur
    /// requise manque (rien n'est écrit).
    func fillDisplayedValues(at index: Int) -> (weight: String, reps: String)? {
        guard sets.indices.contains(index) else { return nil }
        let before = (weight: sets[index].weight, reps: sets[index].reps)
        let weight = before.weight.isEmpty ? proposedWeightInput(for: index) : before.weight
        let reps = before.reps.isEmpty ? proposedReps(for: index).map(String.init) : before.reps
        guard let reps, weight != nil || equipmentType == "bodyweight" else { return nil }
        if before.weight.isEmpty, let weight { sets[index].weight = weight }
        if before.reps.isEmpty { sets[index].reps = reps }
        return before
    }
    func formatDuration(_ secs: Int) -> String { ExerciseCalculator.formatDuration(secs) }

    func initializeRecovery(_ recovery: ExerciseRecoveryHydration) {
        guard !didHydrateRecovery, sets.isEmpty else { return }
        didHydrateRecovery = true
        isHydratingRecovery = true
        defer { establishHydratedBaseline(); isHydratingRecovery = false }
        // A real edit saved after recovery takes precedence on a later recreation.
        if let draft = draftStore.loadCard(), !draft.sets.isEmpty {
            // Équipement de la journée (changement en séance) ; poids de trap bar du brouillon.
            // Un ancien brouillon « landmine » portait sa barre : landmine = plaques seules désormais.
            if let eq = draft.equipmentType, !eq.isEmpty {
                equipmentType = eq
                if eq == "trap_bar", let bar = draft.barWeight, bar.isFinite, bar > 0 { restoredBarWeight = bar }
            }
            sets = draft.sets.map {
                SetInput(weight: $0.weight, reps: $0.reps, duration: $0.duration,
                         durationLeft: $0.durationLeft, durationRight: $0.durationRight,
                         distance: $0.distance ?? "", intensity: $0.intensity ?? "",
                         rir: $0.rir, rpe: $0.rpe, protocolCompleted: $0.protocolCompleted ?? false,
                         done: $0.done ?? false, equipment: $0.equipment)
            }
            sessionNote = draft.sessionNote ?? recovery.note
        } else {
            restoredBarWeight = recovery.barWeight
            sets = recovery.sets
            sessionNote = recovery.note
        }
        painZone = recovery.painZone
    }

    func initializeSets() {
        guard sets.isEmpty else { return }
        isInitializingSets = true
        let draft = draftStore.loadCard()
        // Sans brouillon, l'affichage d'une carte n'écrit rien : seule une saisie crée la clé
        // (sinon un brouillon vide verrouille Ma journée sans action — 2026-11-18, Deadlift).
        isHydratingRecovery = draftAuthorization != nil || draft == nil
        defer {
            establishHydratedBaseline()
            isHydratingRecovery = false
            isInitializingSets = false
        }
        if let draft, !draft.sets.isEmpty {
            // Équipement de la journée (changement en séance) ; poids de trap bar du brouillon.
            // Un ancien brouillon « landmine » portait sa barre : landmine = plaques seules désormais.
            if let eq = draft.equipmentType, !eq.isEmpty {
                equipmentType = eq
                if eq == "trap_bar", let bar = draft.barWeight, bar.isFinite, bar > 0 { restoredBarWeight = bar }
            }
            sets = draft.sets.map {
                SetInput(weight: $0.weight, reps: $0.reps, duration: $0.duration,
                         durationLeft: $0.durationLeft, durationRight: $0.durationRight,
                         distance: $0.distance ?? "", intensity: $0.intensity ?? "",
                         rir: $0.rir, rpe: $0.rpe, protocolCompleted: $0.protocolCompleted ?? false,
                         done: $0.done ?? false, equipment: $0.equipment)
            }
        } else {
            sets = Array(repeating: SetInput(duration: trackingType == "mobility" ? 0 : 30), count: setsCount)
        }
        // Index et done AVANT sessionNote : son didSet réécrit le brouillon (séance classique) ;
        // la déduction unique d'un ancien brouillon doit donc déjà être en mémoire à ce moment-là.
        if !isTimeBased && !sets.isEmpty {
            setBySetMode = true
            if draft?.setStateVersion == Self.setStateVersion {
                // 4.3 : état explicite — 1re série non validée (undo et reps pré-remplies inclus).
                currentSetIndex = sets.firstIndex(where: { !$0.done }) ?? max(0, sets.count - 1)
            } else {
                // Ancien brouillon (ou aucun) : déduction par les valeurs, UNE fois ; les séries
                // avant l'index deviennent done (persisté à la prochaine écriture, version 1).
                let index = firstIncompleteSetIndex() ?? max(0, sets.count - 1)
                for i in sets.indices where i < index { sets[i].done = true }
                currentSetIndex = index
            }
        }
        sessionNote = draft?.sessionNote ?? ""
    }

    static let setStateVersion = 1

    /// Valide / dévalide une série (avancée 4.3, undo 4.2) avec écriture IMMÉDIATE du brouillon.
    /// Refus (contexte Day Composer, échec local) → état rétabli, refus enregistré : jamais un
    /// état non persisté qu'un remontage effacerait. Le debounce relit l'état courant (pas de copie).
    @discardableResult
    func markSet(_ index: Int, done: Bool) -> LocalPersistenceResult {
        guard sets.indices.contains(index) else { return .failed }
        let previous = sets[index].done
        sets[index].done = done
        let result = saveDraft()
        if result != .accepted {
            sets[index].done = previous
            recordPersistenceResult(result)
        }
        return result
    }

    func syncSetsCount() {
        guard !didHydrateRecovery else { return }
        if sets.count < setsCount {
            sets.append(contentsOf: Array(repeating: SetInput(), count: setsCount - sets.count))
        } else if sets.count > setsCount {
            sets = Array(sets.prefix(setsCount))
        }
    }

    func fillFromLastSession() {
        let parts = lastRepsParts
        let targetCount = max(1, parts.count)
        if sets.count < targetCount {
            sets.append(contentsOf: Array(repeating: SetInput(), count: targetCount - sets.count))
        } else if sets.count > targetCount {
            sets = Array(sets.prefix(targetCount))
        }
        for i in sets.indices {
            // Restitution stricte : lit sets bruts par set. Fallback CHAMP VIDE, jamais
            // la moyenne. Restituer une moyenne (currentWeight agrégé) comme "ce que tu as
            // fait" est un mensonge (crime prouvé : Bench 71,7 lbs uniformes sur 3 sets).
            // "0.0" reste une restitution valide (barre seule, bodyweight).
            sets[i].weight = ExerciseCalculator.perSideExact(for: i, weightData: equipmentData, equipmentType: equipmentType, barWeight: barWeight) ?? ""
            sets[i].reps = parts.indices.contains(i) ? parts[i] : (parts.first ?? "")
        }
    }

    func resetAfterClear() {
        if draftAuthorization != nil {
            guard clearDraft() == .accepted else { return }
        }
        isLogged  = false
        logStatus = nil
        isEditing = false
        if draftAuthorization == nil { clearDraft() }
    }

    /// Vrai si le set est jugé "complet" selon equipmentType. USAGE INTERNE
    /// setBySetMode uniquement (via firstIncompleteSetIndex → initializeSets).
    /// HORS chemin du log : la validation au log passe par logBlockedReason().
    private func isSetComplete(_ s: SetInput) -> Bool {
        if isTimeBased {
            return isUnilateral
                ? ((s.durationLeft ?? 0) > 0 && (s.durationRight ?? 0) > 0)
                : (s.duration > 0)
        }
        let weightStr = s.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let repsTrimmed = s.reps.trimmingCharacters(in: .whitespaces)
        switch equipmentType {
        case "bodyweight":
            return !repsTrimmed.isEmpty
        case "trap_bar":
            return (Double(weightStr) ?? -1) >= 0 && !repsTrimmed.isEmpty
        case "fixed_weight":
            return (Double(weightStr) ?? 0) > 0
        default:
            return (Double(weightStr) ?? 0) > 0 && !repsTrimmed.isEmpty
        }
    }

    /// Index du premier set incomplet. Sert à reprendre au bon endroit après crash.
    private func firstIncompleteSetIndex() -> Int? {
        sets.firstIndex(where: { !isSetComplete($0) })
    }

    /// Source unique de vérité "cet exo est-il loggable dans son état actuel ?"
    /// Retourne nil si loggable, sinon message d'erreur à afficher.
    /// UNE branche par tracking_type (7 valeurs CHECK DB 087a), exhaustive.
    /// Default = fatal (assert dev + logger prod + message visible) : un nouveau
    /// type non géré casse en dev, jamais silencieux en prod. Le CHECK DB est
    /// la ceinture, ce switch est la bretelle.
    /// Carte dont un log repris existe mais ne peut pas être réaffiché : un envoi l'écraserait.
    var restoredLogUnreadable = false

    func logBlockedReason() -> String? {
        if restoredLogUnreadable {
            return "Séries déjà enregistrées non réaffichables ici : modifie-les depuis l'historique"
        }
        // Trap bar sans poids de barre connu : aucun total inventé.
        if trapBarWeight == nil, sets.contains(where: {
            equipment(of: $0) == "trap_bar" && !($0.weight.isEmpty && $0.reps.isEmpty) }) {
            return "Trap bar : poids de la barre inconnu (à renseigner au catalogue)"
        }
        switch trackingType {
        case "reps":
            return firstIncompleteRepsSet()
        case "time":
            if isUnilateral {
                // Option B : un set entamé doit avoir ses 2 côtés. Bloquer au 1er demi-set.
                let halfIdx = sets.firstIndex {
                    let l = ($0.durationLeft ?? 0) > 0
                    let r = ($0.durationRight ?? 0) > 0
                    return l != r
                }
                if let i = halfIdx {
                    let missing = (sets[i].durationLeft ?? 0) == 0 ? "gauche" : "droite"
                    return "Set \(i + 1) : côté \(missing) manquant"
                }
                let anyComplete = sets.contains {
                    ($0.durationLeft ?? 0) > 0 && ($0.durationRight ?? 0) > 0
                }
                return anyComplete ? nil : "Durée requise (gauche et droite)"
            }
            return sets.contains { $0.duration > 0 } ? nil : "Durée requise"
        case "carry":
            return sets.contains { (Int($0.distance) ?? 0) > 0 } ? nil : "Distance requise"
        case "plyo":
            // plyo = sauts par set (reps int) + hauteur/distance (intensity double,
            // unité résolue par l'exo côté vue). Les deux dimensions requises.
            let repsOK = sets.contains { (Int($0.reps) ?? 0) > 0 }
            let intOK  = sets.contains { (Double($0.intensity.replacingOccurrences(of: ",", with: ".")) ?? 0) > 0 }
            if !repsOK { return "Nombre de sauts requis" }
            if !intOK  { return "Hauteur/distance requise" }
            return nil
        case "cardio":
            return (sets.first?.duration ?? 0) > 0 ? nil : "Durée requise"
        case "interval":
            return sets.first?.protocolCompleted == true ? nil : "Marquer comme fait"
        case "mobility":
            guard sets.count <= 1, sets.allSatisfy({
                $0.weight.isEmpty && $0.reps.isEmpty && $0.duration == 0 &&
                $0.durationLeft == nil && $0.durationRight == nil &&
                $0.distance.isEmpty && $0.intensity.isEmpty && $0.rir == nil && $0.rpe == nil
            }) else { return "Brouillon incompatible avec une validation simple de mobilité" }
            return sets.first?.protocolCompleted == true ? nil : "Marquer comme fait"
        case "protocol":
            return sets.first?.protocolCompleted == true ? nil : "Marquer comme fait"
        default:
            assertionFailure("logBlockedReason: trackingType inconnu \(trackingType)")
            exerciseLogger.error("logBlockedReason: trackingType inconnu \(self.trackingType, privacy: .public)")
            return "Type non pris en charge : \(trackingType)"
        }
    }

    /// Reps standard : itère les sets, retourne "Set N : …" au premier partiellement
    /// rempli selon equipmentType. Un set ENTIÈREMENT vide (weight="" ET reps="") est
    /// SKIPPÉ — permet une séance écourtée (3/4 sets faits, 4e non tenté). Aligné
    /// avec le compactMap de logExercise :~600 qui drop déjà silencieusement les sets
    /// vides du payload. Si aucun set n'est commencé, retourne un hint générique.
    private func firstIncompleteRepsSet() -> String? {
        var anyStarted = false
        for (i, s) in sets.enumerated() {
            let weightStr = s.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            let repsTrimmed = s.reps.trimmingCharacters(in: .whitespaces)
            let n = i + 1
            // 4.4a : une série validée n'est jamais envoyée vide (elle serait perdue en silence).
            if s.done && repsTrimmed.isEmpty && equipmentType != "fixed_weight" {
                return "Série \(n) validée sans reps : saisis-les avant de logger"
            }
            if weightStr.isEmpty && repsTrimmed.isEmpty { continue }
            anyStarted = true
            switch equipmentType {
            case "bodyweight":
                if repsTrimmed.isEmpty { return "Set \(n) : reps requises" }
            case "trap_bar":
                if (Double(weightStr) ?? -1) < 0 { return "Set \(n) : charge requise" }
                if repsTrimmed.isEmpty { return "Set \(n) : reps requises" }
            case "fixed_weight":
                if (Double(weightStr) ?? 0) <= 0 { return "Set \(n) : poids requis" }
            default:
                if (Double(weightStr) ?? 0) <= 0 { return "Set \(n) : poids requis" }
                if repsTrimmed.isEmpty { return "Set \(n) : reps requises" }
            }
        }
        return anyStarted ? nil : "Entre poids et reps pour logger"
    }

    // Returns ExerciseLogResult to assign to the binding, or nil if can't log.
    // Caller is responsible for: setting logResult binding, calling onLogged, triggering haptic.
    private func withReconstructionMetadata(_ log: ExerciseLogResult) -> ExerciseLogResult {
        var result = log
        result.occurrenceKey = occurrenceKey
        result.barWeight = trapBarWeight
        // Certify only values matching the configuration actually used by this VM.
        if let metadata = reconstructionMetadata {
            result.scheme = metadata.scheme == scheme ? metadata.scheme : nil
            result.isUnilateral = metadata.isUnilateral == isUnilateral ? metadata.isUnilateral : nil
            if metadata.trackingType == trackingType { result.trackingType = metadata.trackingType }
        }
        // These branches cannot be entered through the default UI "reps" fallback.
        if ["time", "plyo", "carry", "protocol", "mobility"].contains(trackingType) {
            result.trackingType = trackingType
        }
        return result
    }

    @discardableResult
    func logExercise(alreadyLoggedViaBinding: Bool) -> ExerciseLogResult? {
        guard let result = buildLogCandidate(alreadyLoggedViaBinding: alreadyLoggedViaBinding) else { return nil }
        markLogAccepted(result)
        clearDraft()
        return result
    }

    /// Computes the existing payload without claiming success or deleting recovery.
    func buildLogCandidate(alreadyLoggedViaBinding: Bool) -> ExerciseLogResult? {
        let alreadyLogged = isLogged || alreadyLoggedViaBinding || isSkipped
        guard !alreadyLogged || isEditing else { return nil }

        if let reason = logBlockedReason() {
            logError = reason
            return nil
        }

        let noteForResult = sessionNote

        if trackingType == "protocol" || trackingType == "mobility" {
            // ponytail: log protocol = fait par définition. reps="1" placeholder canLog + NOT NULL,
            // PAS 1 rep. _skip_tonnage backend ignore le volume. Source vérité = colonne top-level
            // protocol_completed (dérivée backend via P9 sur base du tracking_type). setsPayload
            // volontairement minimal — pas de protocol_completed dans sets_json (jamais lu).
            // Mobility reuses this technical sentinel: the accepted row means done,
            // with no measured reps, duration, load or inherited effort.
            let setsPayload: [[String: Any]] = [["weight": 0]]
            let result = ExerciseLogResult(name: name, weight: 0, reps: "1", rpe: trackingType == "mobility" ? nil : exerciseRPE,
                sets: setsPayload, isSecond: isSecondSession, isBonus: isBonusSession,
                equipmentType: equipmentType, painZone: painZone, notes: noteForResult, trackingType: trackingType)
            return withReconstructionMetadata(result)
        }

        if trackingType == "carry" {
            // ponytail: repsStr = distances jointes en CSV pour satisfaire canLog/repsOk.
            // Ce ne SONT PAS des reps — _skip_tonnage backend skip le volume. Source vérité
            // distance = sets_json.distance_m + colonne exercise_logs.distance_m (top-level).
            let units = UnitSettings.shared
            let setsPayload: [[String: Any]] = sets.compactMap { s -> [String: Any]? in
                guard let d = Int(s.distance), d > 0 else { return nil }
                let sw = Double(s.weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                let setTotal = totalWeight(for: units.toStorage(sw))
                return ["weight": setTotal, "distance_m": d]
            }
            let repsCSV = sets.map(\.distance).filter { !$0.isEmpty }.joined(separator: ",")
            // Aligné backend workout_logging.py:111-115 (1re série non-nulle).
            let firstW = setsPayload.compactMap { $0["weight"] as? Double }.first(where: { $0 > 0 }) ?? 0
            let result = ExerciseLogResult(name: name, weight: firstW, reps: repsCSV, rpe: exerciseRPE,
                sets: setsPayload, isSecond: isSecondSession, isBonus: isBonusSession,
                equipmentType: equipmentType, painZone: painZone, notes: noteForResult, trackingType: trackingType)
            return withReconstructionMetadata(result)
        }

        if trackingType == "plyo" {
            // ponytail: sauts + hauteur/distance. repsStr = vrais reps CSV (case
            // "reps","plyo" groupé L207). intensity per-set dans sets_json —
            // unité native de l'exo (cm/m), pas de conversion. Pas d'agrégation
            // top-level (v1 b') ; colonne exercise_logs.intensity reste NULL
            // jusqu'à ce qu'une analytics la peuple depuis sets_json.
            let units = UnitSettings.shared
            let setsPayload: [[String: Any]] = sets.compactMap { s -> [String: Any]? in
                guard (Int(s.reps) ?? 0) > 0 else { return nil }
                let intVal = Double(s.intensity.replacingOccurrences(of: ",", with: ".")) ?? 0
                guard intVal > 0 else { return nil }
                let sw = Double(s.weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                let setTotal = totalWeight(for: units.toStorage(sw))
                return ["weight": setTotal, "reps": s.reps, "intensity": intVal]
            }
            let firstW = setsPayload.compactMap { $0["weight"] as? Double }.first(where: { $0 > 0 }) ?? 0
            let result = ExerciseLogResult(name: name, weight: firstW, reps: repsStr, rpe: exerciseRPE,
                sets: setsPayload, isSecond: isSecondSession, isBonus: isBonusSession,
                equipmentType: equipmentType, painZone: painZone, notes: noteForResult)
            return withReconstructionMetadata(result)
        }

        if isTimeBased {
            let setsPayload: [[String: Any]] = sets.map { s -> [String: Any] in
                if isUnilateral {
                    let l = s.durationLeft ?? 0
                    let r = s.durationRight ?? 0
                    return ["weight": 0, "reps": String(l + r),
                            "left": ["time": l], "right": ["time": r]]
                } else {
                    return ["weight": 0, "reps": String(s.duration)]
                }
            }
            let result = ExerciseLogResult(name: name, weight: 0, reps: repsStr, rpe: exerciseRPE,
                sets: setsPayload, isSecond: isSecondSession, isBonus: isBonusSession,
                equipmentType: equipmentType, painZone: painZone, notes: noteForResult)
            return withReconstructionMetadata(result)
        }

        let units = UnitSettings.shared
        let avg   = avgWeight ?? (equipmentType == "bodyweight" ? 0.0 : nil)
        guard let avg = avg else { return nil }
        let w     = units.toStorage(avg)
        let total = totalWeight(for: w)
        let isFixedWeight = equipmentType == "fixed_weight"
        let setsPayload: [[String: Any]] = sets.compactMap { s -> [String: Any]? in
            let reps = s.reps.isEmpty ? (isFixedWeight ? "0" : nil) : s.reps
            guard let reps = reps else { return nil }
            // Effort : clés présentes seulement si saisies (jamais de RIR 3 / RPE 7 inventés).
            var effort: [String: Any] = [:]
            if let rir = s.rir { effort["rir"] = rir }
            if let rpe = s.rpe ?? s.rir.map(RPEHelper.rirToRPE) { effort["rpe"] = rpe }
            // Équipement de CETTE série (changement en cours de séance) : son total et sa variante.
            let eq = equipment(of: s)
            effort["weight_type"] = eq
            if eq == "bodyweight" {
                let lest = Double(s.weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                return ["weight": units.toStorage(lest), "reps": reps].merging(effort) { $1 }
            }
            guard let sw = Double(s.weight.replacingOccurrences(of: ",", with: ".")), sw > 0 || (eq == "trap_bar" && sw == 0) else { return nil }
            let setTotal = ExerciseCalculator.totalWeight(for: units.toStorage(sw), equipmentType: eq, barWeight: barWeight)
            return ["weight": setTotal, "reps": reps].merging(effort) { $1 }
        }
        let repsForResult = repsStr.isEmpty && isFixedWeight ? "0" : repsStr
        var result = ExerciseLogResult(name: name, weight: total, reps: repsForResult, rpe: exerciseRPE,
            sets: setsPayload, isSecond: isSecondSession, isBonus: isBonusSession,
            equipmentType: equipmentType, painZone: painZone, notes: noteForResult)
        result.cardComplete = !setsPayload.isEmpty
        result.cardVariants = acceptedVariants.union(setsPayload.compactMap { $0["weight_type"] as? String }).sorted()
        return withReconstructionMetadata(result)
    }

    /// Variantes de cette carte déjà acceptées (envois précédents) : retirer une série de câble de la carte
    /// retire alors la ligne câble ; une variante jamais chargée par la carte n'est jamais retirée.
    private var acceptedVariants: Set<String> = []

    private func markLogAccepted(_ result: ExerciseLogResult) {
        acceptedVariants.formUnion(result.sets.compactMap { $0["weight_type"] as? String })
        baselinePainZone = result.painZone
        isLogged = true
        isEditing = false
        logError = nil
        logStatus = .success(result.isMixedEquipment
            ? result.equipmentGroups.map(\.text).joined(separator: " + ") : UnitSettings.shared.format(result.weight))
    }

    /// No UI side effect is allowed unless BOTH the owner and cleanup accepted.
    @discardableResult
    func submitLog(alreadyLoggedViaBinding: Bool,
                   submit: (ExerciseLogResult?) -> LocalPersistenceResult) -> LocalPersistenceResult {
        let permission = writePermission()
        guard permission == .accepted else {
            recordPersistenceResult(permission)
            return permission
        }
        guard let candidate = buildLogCandidate(alreadyLoggedViaBinding: alreadyLoggedViaBinding && !cleanupPending) else { return .failed }
        let accepted = submit(candidate)
        recordPersistenceResult(accepted)
        guard accepted == .accepted else { return accepted }
        cleanupPending = true
        let cleanup = clearDraft()
        recordPersistenceResult(cleanup)
        guard cleanup == .accepted else { return cleanup }
        cleanupPending = false
        markLogAccepted(candidate)
        return .accepted
    }

    @discardableResult
    func removeAcceptedLog(submit: (ExerciseLogResult?) -> LocalPersistenceResult) -> LocalPersistenceResult {
        let permission = writePermission()
        guard permission == .accepted else {
            recordPersistenceResult(permission)
            return permission
        }
        let result = submit(nil)
        recordPersistenceResult(result)
        guard result == .accepted else { return result }
        cleanupPending = true
        let cleanup = clearDraft()
        recordPersistenceResult(cleanup)
        guard cleanup == .accepted else { return cleanup }
        cleanupPending = false
        isLogged = false
        isEditing = false
        logStatus = nil
        return .accepted
    }

    func undoLog() {
        if draftAuthorization != nil {
            guard clearDraft() == .accepted else { return }
        }
        isLogged = false
        isEditing = false
        logStatus = nil
        if draftAuthorization == nil { clearDraft() }
    }
}

// MARK: - WorkoutChronoViewModel

final class WorkoutChronoViewModel: ObservableObject {
    @Published var elapsedSeconds: Int = 0
    @Published var isPaused: Bool = false

    private var timer: Timer?
    private var startTime: Date?
    private var pausedAt: Date?
    private var totalPausedDuration: TimeInterval = 0
    private var persistDate: String?
    private var persistSessionType: String?
    var hasTimingContext: Bool { startTime != nil }
    /// « 12:05 » ; « — » si l'heure de début est inconnue (SessionTimerView, afficheur Lecteur).
    var formattedElapsed: String {
        guard hasTimingContext else { return "—" }
        return String(format: "%d:%02d", elapsedSeconds / 60, elapsedSeconds % 60)
    }
    /// Dernier arrêt (stop) : heure de fin et durée NETTE (pauses retirées, pause en cours comprise).
    /// Source de la durée HealthKit ; nil = jamais arrêté depuis le départ ou la restauration.
    private(set) var lastStop: (end: Date, netSeconds: TimeInterval)?
    /// Source unique de l'heure de début (Séance normale, soir, supplémentaire), persistée en session_started_at_*.
    var startedAt: Date? { startTime }

    func start(date: String, sessionType: String) {
        persistDate = date
        persistSessionType = sessionType
        let now = Date()
        startTime = now
        lastStop = nil
        totalPausedDuration = 0
        isPaused = false
        elapsedSeconds = 0
        SessionDraftStore.saveStartedAt(date: date, sessionType: sessionType, startedAt: now)
        SessionDraftStore.saveChronoPausedDuration(date: date, sessionType: sessionType, duration: 0)
        SessionDraftStore.saveChronoIsPaused(date: date, sessionType: sessionType, isPaused: false)
        SessionDraftStore.saveChronoPausedAt(date: date, sessionType: sessionType, pausedAt: nil)
        resumeTimer()
    }

    func restore(date: String, sessionType: String) {
        guard let saved = SessionDraftStore.loadStartedAt(date: date, sessionType: sessionType) else { return }
        persistDate = date
        persistSessionType = sessionType
        startTime = saved
        lastStop = nil
        totalPausedDuration = SessionDraftStore.loadChronoPausedDuration(date: date, sessionType: sessionType)
        let savedIsPaused = SessionDraftStore.loadChronoIsPaused(date: date, sessionType: sessionType)

        if savedIsPaused, let pa = SessionDraftStore.loadChronoPausedAt(date: date, sessionType: sessionType) {
            pausedAt = pa
            elapsedSeconds = Int(max(0, pa.timeIntervalSince(saved) - totalPausedDuration))
            isPaused = true
        } else {
            elapsedSeconds = Int(max(0, Date().timeIntervalSince(saved) - totalPausedDuration))
            isPaused = false
            resumeTimer()
        }
    }

    func togglePause() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if isPaused {
            if let pa = pausedAt {
                totalPausedDuration += Date().timeIntervalSince(pa)
                if let d = persistDate, let st = persistSessionType {
                    SessionDraftStore.saveChronoPausedDuration(date: d, sessionType: st, duration: totalPausedDuration)
                    SessionDraftStore.saveChronoPausedAt(date: d, sessionType: st, pausedAt: nil)
                }
            }
            pausedAt = nil
            isPaused = false
            if let d = persistDate, let st = persistSessionType {
                SessionDraftStore.saveChronoIsPaused(date: d, sessionType: st, isPaused: false)
            }
            resumeTimer()
        } else {
            let now = Date()
            pausedAt = now
            isPaused = true
            timer?.invalidate()
            timer = nil
            if let d = persistDate, let st = persistSessionType {
                SessionDraftStore.saveChronoIsPaused(date: d, sessionType: st, isPaused: true)
                SessionDraftStore.saveChronoPausedAt(date: d, sessionType: st, pausedAt: now)
            }
        }
    }

    var netDurationMinutes: Int {
        ExerciseCalculator.netDurationMinutes(seconds: Double(elapsedSeconds))
    }

    /// nil = heure de début inconnue : aucune durée n'est inventée.
    var knownElapsedMinutes: Double? { hasTimingContext ? Double(elapsedSeconds) / 60 : nil }

    @discardableResult
    func stop() -> Int? {
        timer?.invalidate()
        timer = nil
        let activeEnd = isPaused ? pausedAt : nil   // pause en cours : l'actif s'arrête à son début
        isPaused = false
        guard let start = startTime else {
            exerciseLogger.warning("chrono.stop : heure de début inconnue (\(self.persistSessionType ?? "?", privacy: .public)) → duration_min nil")
            return nil
        }
        let end = Date()
        lastStop = (end, max(0, (activeEnd ?? end).timeIntervalSince(start) - totalPausedDuration))
        return netDurationMinutes
    }

    /// Après un arrêt non suivi d'une clôture : pause à l'heure d'arrêt, persistée (relance comprise).
    func freezeAtStop() {
        guard let end = lastStop?.end, startTime != nil, !isPaused else { return }
        pausedAt = end
        isPaused = true
        if let d = persistDate, let st = persistSessionType {
            SessionDraftStore.saveChronoIsPaused(date: d, sessionType: st, isPaused: true)
            SessionDraftStore.saveChronoPausedAt(date: d, sessionType: st, pausedAt: end)
        }
    }

    private func resumeTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, let start = self.startTime else { return }
            let elapsed = Int(max(0, Date().timeIntervalSince(start) - self.totalPausedDuration))
            DispatchQueue.main.async { self.elapsedSeconds = elapsed }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

// MARK: - SeanceViewModel

@MainActor
class SeanceViewModel: ObservableObject {
    enum RecoveryAdmission: Equatable {
        // Caller attestation only; this does NOT prove program/fingerprint provenance.
        case allowCurrentScopedRecovery, deny
    }
    enum PreparationError: Error {
        case invalidContext, ownerNotFresh, alreadyPrepared, contextChanged, finalizationDisabled
    }
    private struct LocalExecutionContext: Equatable {
        let token: String
        let date: String
        let source: String
        let session: String
    }
    private var localExecutionContext: LocalExecutionContext?
    private var localRecoveryAdmitted = false
    private var preparingLocalExecution = false
    private var provenanceAuthorization: DayComposerProvenanceStore.Authorization?
    var isDayComposerLocal: Bool { localExecutionContext != nil }

    /// e2b calls this AFTER both passive owners succeed and explicit provenance
    /// creation/admission. Binding is read-only, never an attribution write.
    func bindProvenanceAuthorization(_ authorization: DayComposerProvenanceStore.Authorization) throws {
        guard let local = localExecutionContext, localRecoveryAdmitted,
              local.date == authorization.context.date, local.source == authorization.source.rawValue,
              local.token == authorization.context.sourceFingerprint,
              local.session == (authorization.source == .morning ? authorization.context.morningSession : authorization.context.eveningSession),
              case .validated(let id, _) = DayComposerProvenanceStore.shared.admission(context: authorization.context, source: authorization.source),
              id == authorization.executionID else { throw PreparationError.invalidContext }
        provenanceAuthorization = authorization
    }

    /// No fetch, server synthesis, timing, cleanup or persistence during preparation.
    /// Admission must be supplied by a caller that has independently validated provenance.
    /// Even an identical second preparation is rejected without changing the owner.
    func prepareForDayComposer(data: SeanceData, sessionDate: String, source: String,
                               sessionName: String, contextToken: String,
                               recoveryAdmission: RecoveryAdmission) throws {
        guard ["morning", "evening"].contains(source), source == draftSessionType,
              !sessionDate.isEmpty, data.todayDate == sessionDate,
              !sessionName.isEmpty, data.today == sessionName, !contextToken.isEmpty else {
            throw PreparationError.invalidContext
        }
        let context = LocalExecutionContext(token: contextToken, date: sessionDate,
                                            source: source, session: sessionName)
        if let existing = localExecutionContext {
            throw existing == context ? PreparationError.alreadyPrepared : PreparationError.contextChanged
        }
        guard seanceData == nil, logResults.isEmpty, sessionComment.isEmpty,
              !sessionStarted, !chrono.hasTimingContext, !isLoading, !isFinishing, !showSuccess,
              !isResuming, !partialSaveAccepted, retryFinishAction == nil,
              finishExerciseSaves.isEmpty, finishSaveScope == nil, finishSourceDate == nil else {
            throw PreparationError.ownerNotFresh
        }

        localExecutionContext = context
        localRecoveryAdmitted = recoveryAdmission == .allowCurrentScopedRecovery
        preparingLocalExecution = true
        restoringProtectedLogs = true
        defer { preparingLocalExecution = false; restoringProtectedLogs = false }
        seanceData = data // Existing comment restoration is read-only and admission-gated.
        if localRecoveryAdmitted {
            logResults = localRecovery(date: sessionDate)
            isResuming = !logResults.isEmpty
        }
    }

    private func rejectLocalFinalization() -> Bool {
        guard isDayComposerLocal else { return false }
        submitError = "Finalisation indisponible pour cette préparation locale."
        return true
    }

    // @Published assignments re-enter didSet. Rollback must not recursively
    // reject its own write or run persistence for the rejected value.
    private var rollingBackSeanceData = false
    private var rollingBackSessionComment = false
    private var rollingBackLogResults = false
    @Published var seanceData: SeanceData? {
        didSet {
            guard !rollingBackSeanceData else { return }
            if isDayComposerLocal && !preparingLocalExecution {
                rollingBackSeanceData = true
                defer { rollingBackSeanceData = false }
                seanceData = oldValue // The injected DTO/date cannot be replaced by a reload.
                return
            }
            restoreSessionComment()
        }
    }
    private var restoringSessionComment = false
    @Published var sessionComment = "" {
        didSet {
            guard !rollingBackSessionComment else { return }
            if isDayComposerLocal && !localRecoveryAdmitted {
                rollingBackSessionComment = true
                defer { rollingBackSessionComment = false }
                sessionComment = oldValue
                return
            }
            guard !restoringSessionComment, let date = seanceData?.todayDate else { return }
            SessionDraftStore.saveComment(sessionComment, date: date, sessionType: draftSessionType,
                                          authorization: provenanceAuthorization)
        }
    }

    /// Hydration/full-clear refresh is not an edit and must not create recovery metadata.
    func restoreSessionComment() {
        guard !isDayComposerLocal || localRecoveryAdmitted else { return }
        restoringSessionComment = true
        defer { restoringSessionComment = false }
        sessionComment = seanceData.flatMap {
            SessionDraftStore.loadComment(date: $0.todayDate, sessionType: draftSessionType)
        } ?? ""
    }
    @Published var isLoading = false
    @Published var error: String?
    private var restoringProtectedLogs = false
    @Published var logResults: [String: ExerciseLogResult] = [:] {
        didSet {
            guard !rollingBackLogResults else { return }
            if isDayComposerLocal && !localRecoveryAdmitted {
                rollingBackLogResults = true
                defer { rollingBackLogResults = false }
                logResults = oldValue
                return
            }
            persistDraftIfNeeded()
        }
    }
    @Published var showSuccess = false {
        didSet {
            if isDayComposerLocal {
                if showSuccess { showSuccess = false }
                return
            }
            if showSuccess {
                finishExerciseSaves.removeAll()
                retryFinishAction = nil
                failedExerciseNames = []
                NotificationCenter.default.post(name: .sessionCompleted, object: nil)
            }
        }
    }
    @Published var submitError: String?
    @Published var isResuming = false
    /// Séries de cette séance déjà en base mais séance non terminée : clôture échouée (ou remise à plus tard).
    /// Vu du serveur à la reprise, ou constaté quand l'envoi de clôture échoue ; jamais déduit d'un état inconnu.
    @Published var closurePending = false

    /// Séries conservées sur l'appareil ou relues du serveur (une ligne sans détail compte ses reps).
    var keptSetsCount: Int {
        WorkoutCompletion.performed(logResults, tracking: seanceData?.inventoryTracking ?? [:]).values
            .reduce(0) { $0 + max($1.sets.count, $1.reps.split(separator: ",").count) }
    }

    /// Clôture échouée : le chrono reste arrêté à la fin réelle ; une nouvelle tentative plus tard
    /// n'allonge pas la durée.
    func closureFailed() {
        closurePending = true
        chrono.freezeAtStop()
    }
    @Published var commitWarning: String?
    @Published var commitWarningStyle: ToastStyle = .error
    // private(set) retiré : les overrides finish() des sous-classes
    // (SeanceSoirViewModel, BonusSeanceViewModel) doivent pouvoir set le
    // guard de double-submit symétrique au parent.
    @Published var isFinishing = false
    @Published private(set) var failedExerciseNames: [String] = []
    private struct FinishExerciseSave {
        enum State { case accepted, failed }
        let payload: ExerciseLogResult
        let fingerprint: Data
        let state: State
    }
    private var finishExerciseSaves: [String: FinishExerciseSave] = [:]
    private var finishSaveScope: String?
    // Frozen before the first await. Never derive a queued payload's date from the clock.
    private(set) var finishSourceDate: String?
    private var retryFinishAction: ((String) async -> Void)?
    var canRetryFinish: Bool { retryFinishAction != nil }
    private(set) var partialSaveAccepted = false

    func prepareFinishRetry(rpe: Double?, comment: String, durationMin: Double?, energyPre: Int?,
                            sessionName: String?, bonusSession: Bool, closeSession: Bool) {
        guard !rejectLocalFinalization() else { return }
        submitError = nil
        partialSaveAccepted = false
        let retryDate = seanceData?.todayDate
        let requiresSourceDate = draftSessionType == "morning" || draftSessionType == "evening"
        retryFinishAction = { [weak self] currentComment in
            guard !requiresSourceDate || self?.seanceData?.todayDate == retryDate else {
                self?.submitError = "Le contexte de séance a changé. Les données locales sont conservées."
                return
            }
            await self?.finish(rpe: rpe, comment: currentComment, durationMin: durationMin,
                               energyPre: energyPre, sessionName: sessionName,
                               bonusSession: bonusSession, closeSession: closeSession)
        }
    }

    func retryFinish(comment: String) async {
        guard !rejectLocalFinalization() else { return }
        guard !isFinishing else { return }
        await retryFinishAction?(comment)
    }

    func acceptPartialSave() { partialSaveAccepted = true }

    // Overridable network boundary for targeted tests, using the explicit g2a contract.
    func sendExerciseForFinish(_ result: ExerciseLogResult) async throws -> ExerciseSaveOutcome {
        guard !isDayComposerLocal else { throw PreparationError.finalizationDisabled }
        return try await APIService.shared.logExerciseOutcome(
            exercise: result.name, weight: result.weight, reps: result.reps, rpe: result.rpe,
            sets: result.sets, force: true, isSecond: result.isSecond, isBonus: result.isBonus,
            equipmentType: result.equipmentType, painZone: result.painZone, notes: result.notes,
            date: draftSessionType == "bonus" ? nil : finishSourceDate, invalidate: false,
            barWeight: result.barWeight, cardComplete: result.cardComplete, cardVariants: result.cardVariants)
    }

    func sendMorningSession(exos: [String], rpe: Double?, comment: String, date: String,
                            durationMin: Double?, energyPre: Int?, sessionName: String?,
                            exerciseLogs: [[String: Any]]) async throws -> SessionSaveOutcome {
        guard !isDayComposerLocal else { throw PreparationError.finalizationDisabled }
        return try await APIService.shared.logMorningSessionOutcome(exos: exos, rpe: rpe, comment: comment,
            date: date, durationMin: durationMin, energyPre: energyPre, sessionName: sessionName,
            exerciseLogs: exerciseLogs, partStartedAt: chrono.startedAt)
    }

    /// Point 1 (reprise) : la partie est remise (réponse serveur ou file) → son heure de début ne doit plus être
    /// restaurée. Une 2e partie (« Finir la séance », réouverture soir / bonus) part d'un chrono NEUF ; sinon sa
    /// durée inclurait la 1re et la somme serveur la compterait deux fois. Logs et commentaire : non touchés.
    func endPartTiming() {
        guard let date = finishSourceDate ?? seanceData?.todayDate else { return }
        SessionDraftStore.clearTiming(date: date, sessionType: draftSessionType)
    }

    private func finishFingerprint(_ result: ExerciseLogResult) throws -> Data {
        var fields: [String: Any] = ["name": result.name, "weight": result.weight, "reps": result.reps,
            "sets": result.sets, "isSecond": result.isSecond, "isBonus": result.isBonus,
            "equipmentType": result.equipmentType, "painZone": result.painZone, "notes": result.notes]
        if let rpe = result.rpe { fields["rpe"] = rpe }
        return try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    }

    /// No persistent success IDs: after recreation all restored logs can be safely upserted again.
    func saveExercisesForFinish(isSecond: Bool? = nil, isBonus: Bool? = nil) async -> Bool {
        guard !rejectLocalFinalization() else { return false }
        submitError = nil
        finishSourceDate = seanceData?.todayDate
        if draftSessionType != "bonus", finishSourceDate?.isEmpty != false {
            submitError = "Date de séance indisponible. Les données locales sont conservées."
            return false
        }
        let scope = "\(draftSessionType)/\(seanceData?.todayDate ?? "")"
        if finishSaveScope != scope { finishExerciseSaves.removeAll(); finishSaveScope = scope }
        let snapshot = logResults
        finishExerciseSaves = finishExerciseSaves.filter { snapshot[$0.key] != nil }
        var failures: [String] = []
        var invalidations: [CacheInvalidation] = []
        for key in snapshot.keys.sorted() {
            guard var result = snapshot[key] else { continue }
            if let isSecond { result.isSecond = isSecond }
            if let isBonus { result.isBonus = isBonus }
            do {
                let fingerprint = try finishFingerprint(result)
                if let saved = finishExerciseSaves[key], saved.fingerprint == fingerprint,
                   case .accepted = saved.state { continue }
                do {
                    let outcome = try await sendExerciseForFinish(result)
                    switch outcome {
                    case .confirmed:
                        invalidations.append(.exerciseLogged(isSecond: result.isSecond, isBonus: result.isBonus))
                    case .queuedOffline: break
                    }
                    finishExerciseSaves[key] = FinishExerciseSave(payload: result, fingerprint: fingerprint, state: .accepted)
                } catch {
                    finishExerciseSaves[key] = FinishExerciseSave(payload: result, fingerprint: fingerprint, state: .failed)
                    throw error
                }
            } catch { failures.append(result.name) }
        }
        CacheInvalidation.invalidateBatch(invalidations)
        guard draftSessionType == "bonus" || seanceData?.todayDate == finishSourceDate else {
            submitError = "Le contexte de séance a changé. Les données locales sont conservées."
            return false
        }
        // A change made while awaiting the network must be saved before finalization too.
        for key in snapshot.keys where logResults[key] == nil {
            failures.append(snapshot[key]?.name ?? key)
        }
        for (key, current) in logResults {
            var result = current
            if let isSecond { result.isSecond = isSecond }
            if let isBonus { result.isBonus = isBonus }
            if let saved = finishExerciseSaves[key], case .accepted = saved.state,
               let fingerprint = try? finishFingerprint(result), saved.fingerprint == fingerprint { continue }
            failures.append(result.name)
        }
        failedExerciseNames = Array(Set(failures)).sorted()
        guard failedExerciseNames.isEmpty else {
            submitError = "Ta séance reste disponible sur cet appareil. Réessaie pour terminer la sauvegarde.\n\n" + failedExerciseNames.joined(separator: ", ")
            return false
        }
        return true
    }

    /// Lecture de la source unique (chrono). nil = heure de début inconnue, jamais inventée.
    var sessionStart: Date? { chrono.startedAt }
    @Published private(set) var sessionStarted = false
    var draftSessionType: String {
        didSet { if let context = localExecutionContext { draftSessionType = context.source } }
    }
    let chrono = WorkoutChronoViewModel()

    var hasPerformedTrackedWork: Bool {
        !WorkoutCompletion.performed(logResults, tracking: seanceData?.inventoryTracking ?? [:]).isEmpty
    }

    /// Entraînement HealthKit (matin, soir, bonus) : début = chrono, fin = moment de chrono.stop()
    /// (pas l'heure de la vérification réseau), durée = secondes nettes. Sans arrêt connu : rien d'inventé.
    func saveStrengthWorkoutToHealth() async {
        guard let start = sessionStart, let stop = chrono.lastStop else {
            exerciseLogger.warning("HealthKit \(self.draftSessionType, privacy: .public) ignoré : début ou arrêt du chrono inconnu")
            return
        }
        await HealthKitService.shared.saveStrengthWorkout(startDate: start, endDate: stop.end, duration: stop.netSeconds)
    }

    var cacheService: CacheService = .shared
    private var followsActivePlanning = false
    private var planningObserver: NSObjectProtocol?
    private var planningGeneration = 0
    @Published private(set) var plannedProgramID: String?
    struct ContentIdentity: Hashable {
        let program: String?
        let date: String
        let source: String
        let session: String
    }
    var contentIdentity: ContentIdentity? {
        guard let data = seanceData else { return nil }
        return ContentIdentity(program: plannedProgramID, date: data.todayDate,
                               source: draftSessionType, session: data.today)
    }
    var planningNow: () -> Date = { Date() }
    var currentPlanningLoader: (Date, Bool) async throws -> (program: String, data: SeanceData) = { date, _ in
        try await APIService.shared.fetchCurrentPlannedSeance(date: date)
    }
    /// Lecture fraîche de load() (hors suivi du planning actif). Injectable pour les tests.
    var seanceDataFetch: () async throws -> SeanceData = { try await APIService.shared.fetchSeanceData() }

    private func hasPlanningRecovery(date: String) -> Bool {
        SessionDraftStore.loadStartedAt(date: date, sessionType: draftSessionType) != nil ||
        SessionDraftStore.hasDraft(date: date, sessionType: draftSessionType) ||
        !(SessionDraftStore.loadComment(date: date, sessionType: draftSessionType) ?? "").isEmpty ||
        UserDefaults.standard.dictionaryRepresentation().keys.contains { key in
            let prefix = "\(ExerciseDraftPersistence.keyPrefix)\(date)_\(draftSessionType)_"
            guard key.hasPrefix(prefix) else { return false }
            let store = ExerciseDraftPersistence(date: date, sessionType: draftSessionType,
                                                 exerciseName: String(key.dropFirst(prefix.count)))
            // Classic cards persist their blank initial sets on appearance. That is
            // not execution. Protect unreadable recovery and every non-default input;
            // this check never deletes or rewrites a draft.
            guard let draft = store.loadCard() else { return true }
            if draft.mobilityChecked == true || !(draft.sessionNote ?? "").isEmpty { return true }
            let blank = SetInput()
            return draft.sets.contains {
                !$0.weight.isEmpty || !$0.reps.isEmpty || $0.rir != blank.rir ||
                $0.duration != blank.duration || $0.rpe != nil ||
                !($0.distance ?? "").isEmpty || !($0.intensity ?? "").isEmpty ||
                $0.durationLeft != nil || $0.durationRight != nil ||
                ($0.protocolCompleted ?? false)
            }
        }
    }

    var preservesCurrentExecution: Bool {
        guard let data = seanceData else { return false }
        // Mirrored server logs in a completed recap are not a running workout.
        // Unacknowledged local recovery remains protected even after completion.
        return isFinishing || hasPlanningRecovery(date: data.todayDate) ||
            (!data.alreadyLogged && (sessionStarted || chrono.hasTimingContext ||
                                    !logResults.isEmpty || !sessionComment.isEmpty))
    }

    /// Only the root tab opts in. Recheck after awaits: an edit/start made during
    /// the request must win over a new plan. No recovery is deleted here.
    func reloadCurrentPlanning(now: Date = Date()) async {
        guard followsActivePlanning, !isDayComposerLocal, !preservesCurrentExecution else { return }
        planningGeneration += 1
        let generation = planningGeneration
        let day = DateFormatter.isoDate.string(from: now)
        let wallDay = DateFormatter.isoDate.string(from: Date())
        if seanceData == nil { isLoading = true }
        defer { if generation == planningGeneration { isLoading = false } }
        do {
            let loaded = try await currentPlanningLoader(now, hasPlanningRecovery(date: day))
            guard generation == planningGeneration, !Task.isCancelled,
                  !preservesCurrentExecution, loaded.data.todayDate == day,
                  wallDay == DateFormatter.isoDate.string(from: Date()) else { return }
            plannedProgramID = loaded.program
            seanceData = loaded.data
            restoreLogResults(from: loaded.data, serverSessionType: "morning", serverCompleted: loaded.data.alreadyLogged)
            error = nil
        } catch {
            guard generation == planningGeneration, !Task.isCancelled,
                  !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            if seanceData == nil { self.error = error.localizedDescription }
        }
    }

    // Init obligatoire (2026-07-20) : retirer le default "morning" élimine le
    // piège permanent d'un futur écran qui ferait `SeanceViewModel()` en pensant
    // « peu importe le type » depuis un contexte soir. Les sous-classes (bonus,
    // evening) gardent leur propre override avec le bon default — le default
    // parent n'était utilisé qu'en instanciation directe.
    init(draftSessionType: String) {
        self.draftSessionType = draftSessionType
    }

    convenience init(draftSessionType: String, followsActivePlanning: Bool) {
        self.init(draftSessionType: draftSessionType)
        self.followsActivePlanning = followsActivePlanning
        if followsActivePlanning {
            planningObserver = NotificationCenter.default.addObserver(forName: .activeProgrammePlanningDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    await self.reloadCurrentPlanning(now: self.planningNow())
                }
            }
        }
    }

    deinit { if let planningObserver { NotificationCenter.default.removeObserver(planningObserver) } }

    func load() async {
        guard !isDayComposerLocal else { return }
        // Explicit workout actions (move/refusion, finish recap) retain their
        // execution reload semantics. Passive planning events use the guarded
        // reloadCurrentPlanning entry point instead.
        if followsActivePlanning && !preservesCurrentExecution {
            await reloadCurrentPlanning(now: planningNow()); return
        }
        if seanceData == nil,
           let cached = cacheService.load(for: "seance_data"),
           let decoded = try? APIService.decoder.decode(SeanceData.self, from: cached) {
            seanceData = decoded
            restoreLogResults(from: decoded, serverSessionType: "morning", serverCompleted: decoded.alreadyLogged)
            // Étape 3b — reconcile moot : le backend est autoritative sur les overrides.
        }

        if seanceData == nil { isLoading = true }
        error = nil
        do {
            let fresh = try await seanceDataFetch()
            seanceData = fresh
            restoreLogResults(from: fresh, serverSessionType: "morning", serverCompleted: fresh.alreadyLogged)
        } catch {
            if seanceData == nil { self.error = error.localizedDescription }
        }
        isLoading = false
    }

    /// Écriture du planning. Injectable pour les tests.
    var planningPoster: ([String: Any]) async throws -> Void = { try await APIService.shared.postPlanningChange($0) }

    /// Choix de la séance d'aujourd'hui sur le créneau de cet écran (feuille partagée avec Semaine).
    /// « Repos » proposé seulement sans série enregistrée ; le serveur refuse de toute façon (409).
    func sessionChoice(for data: SeanceData) -> SessionChoice {
        let planned = data.today != SessionChoice.rest && data.fullProgram[data.today] != nil
        return SessionChoice(date: data.todayDate, evening: draftSessionType == "evening",
                             current: planned ? data.today : nil, sessions: data.fullProgram.keys.sorted(),
                             week: APIService.shared.dashboardPlan?.programme.effective_week,
                             today: data.todayDate, allowsRest: logResults.isEmpty)
    }

    /// nil = enregistré et séance relue ; sinon message d'échec. Un seul créneau écrit.
    func chooseTodaySession(_ session: String?) async -> String? {
        guard draftSessionType != "bonus" else { return "Une séance bonus n'est pas au planning : rien à changer." }
        guard let date = seanceData?.todayDate else { return "Séance du jour non chargée : rien n'a été modifié." }
        do {
            try await planningPoster(APIService.sessionChange(date: date, evening: draftSessionType == "evening",
                                                              session: session))
        } catch {
            return APIError.userMessage(for: error)
        }
        cacheService.clear(for: "seance_data")
        await load()
        return nil
    }

    /// Completion must describe the source session, not merely the existence of a log.
    /// Unknown completion preserves the draft; callers must supply the source context.
    /// Reprise : séries de la partie 1 relues depuis le serveur, par exercice.
    private(set) var restoredServerSets: [String: [[String: Any]]] = [:]
    /// Exercices dont la carte rouverte affiche ces séries (réhydratation, comme le bonus) : aucune fusion.
    private(set) var hydratedRestoredNames: Set<String> = []

    /// Séries brutes relues {weight, reps, rir?, rpe?} ; une série illisible ou des reps incohérentes → [].
    static func restorableSets(_ entries: [WeightHistoryEntry.SetEntry]?, reps: String) -> [[String: Any]] {
        guard let entries, !entries.isEmpty,
              entries.allSatisfy({ $0.weight.isFinite && $0.weight >= 0 && (Int($0.reps) ?? 0) > 0 }),
              entries.map(\.reps).joined(separator: ",") == reps else { return [] }
        return entries.map { e in
            var set: [String: Any] = ["weight": e.weight, "reps": e.reps]
            if let rir = e.rir { set["rir"] = rir }
            if let rpe = e.rpe { set["rpe"] = rpe }
            return set
        }
    }

    /// Carte rouverte à la reprise : réhydratée avec les séries de la partie 1 (mécanisme du bonus).
    /// nil = format non relisible → la carte part vide et `mergingRestoredSets` garde la partie 1.
    /// Exercices dont un log a été repris (serveur ou local).
    private(set) var restoredLogNames: Set<String> = []

    /// Log repris que la carte ne peut pas réafficher (unilatéral, temps, format illisible…) : envoi bloqué.
    func restoredLogUnreadable(name: String, equipment: String, tracking: String, unilateral: Bool,
                               displayWeight: (Double) -> Double) -> Bool {
        restoredLogNames.contains(name) && restoredHydration(name: name, equipment: equipment, tracking: tracking,
            unilateral: unilateral, displayWeight: displayWeight) == nil
    }

    func restoredHydration(name: String, equipment: String, tracking: String, unilateral: Bool,
                           displayWeight: (Double) -> Double) -> ExerciseRecoveryHydration? {
        guard restoredServerSets[name] != nil, var log = logResults[name] else { return nil }
        log.equipmentType = equipment
        guard let hydration = ExerciseRecoveryHydration.make(log, equipment: equipment, tracking: tracking,
                                                             unilateral: unilateral, displayWeight: displayWeight)
        else { return nil }
        hydratedRestoredNames.insert(name)
        return hydration
    }

    /// Reprise sans réhydratation : la carte ne montre que les nouvelles séries ; le log garde la partie 1
    /// en tête. Idempotent : la partie 1 est relue de `restoredServerSets`, jamais du log déjà fusionné.
    func mergingRestoredSets(_ log: ExerciseLogResult?, name: String) -> ExerciseLogResult? {
        // Reprise serveur : la carte ne connaît qu'UNE ligne (variante) du jour → jamais « complète »,
        // le serveur ne supprime donc aucune autre variante.
        var log = log
        if restoredServerSets[name] != nil { log?.cardComplete = false }
        guard let log, !hydratedRestoredNames.contains(name), let part1 = restoredServerSets[name],
              !log.sets.isEmpty, !Self.startsWith(log.sets, part1) else { return log }
        let all = part1 + log.sets
        return ExerciseLogResult(occurrenceKey: log.occurrenceKey, name: log.name, weight: log.weight,
                                 reps: all.compactMap { $0.repsString() }.joined(separator: ","),
                                 rpe: log.rpe, sets: all, isSecond: log.isSecond, isBonus: log.isBonus,
                                 equipmentType: log.equipmentType, painZone: log.painZone, notes: log.notes,
                                 trackingType: log.trackingType, barWeight: log.barWeight, scheme: log.scheme,
                                 isUnilateral: log.isUnilateral)
    }

    /// Log déjà complet (renvoi, réécriture du binding) : il commence par les séries de la partie 1.
    private static func startsWith(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool {
        a.count >= b.count && zip(a, b).allSatisfy {
            ($0["weight"] as? Double) == ($1["weight"] as? Double) && $0.repsString() == $1.repsString()
        }
    }

    func restoreLogResults(from data: SeanceData, serverSessionType: String, serverCompleted: Bool?) {
        guard !isDayComposerLocal else { return }
        // Restoration is not an edit, including legacy/undecodable recovery state.
        restoringProtectedLogs = SessionDraftStore.protectsRecovery(sessionType: draftSessionType)
        defer { restoringProtectedLogs = false }
        let program = data.fullProgram[data.today] ?? [:]
        var restored: [String: ExerciseLogResult] = [:]
        restoredServerSets = [:]
        restoredLogNames = []
        hydratedRestoredNames = []
        // Restauration depuis l'historique serveur : UNIQUEMENT en session matin.
        // En séance 2 (evening) ou bonus, les exos du matin ne doivent PAS remonter
        // dans logResults — sinon finish() les ré-poste vides sur la nouvelle session
        // (Crime 4 racine : rows placeholder sets_json=[] avec agrégats matin,
        // 16+ dates polluées prouvées au SQL Vince 2026-07-13). Le draft local
        // ci-dessous reste actif pour toutes les sous-classes (scoped par
        // sessionType via Volet C).
        //
        // Contamination inverse (2026-07-20) : le tri backend history est
        // (date DESC, len(sets) DESC) — indistinct matin/soir. Si un exo est
        // loggué matin ET soir le même jour, .first peut être la row soir plus
        // riche. En restore matin, on restituerait alors un log soir sous la clé
        // matin. Le filtre `sessionType == "morning"` bloque ça — les vieux logs
        // sans session_type (backward-compat) matchent aussi car défaut morning.
        if draftSessionType == "morning" {
            for exerciseName in program.keys {
                // Toutes les lignes du jour = toutes les variantes de la carte (Hammer Curl haltères + câble).
                let today = data.weights[exerciseName]?.history?.filter {
                    $0.date == data.todayDate && ($0.sessionType ?? "morning") == "morning"
                } ?? []
                if let first = today.first, let w = first.weight, let r = first.reps {
                    // Reprise : les vraies séries de la partie 1 (reps, non unilatéral : le seul format
                    // relu sans perte), sinon aucune — le serveur garde alors les séries en base.
                    // Chaque série relue porte l'équipement de SA ligne ("" = log sans équipement) :
                    // réenvoyée, elle retourne dans sa variante, jamais dans celle de la carte.
                    // Reps (unilatéral compris : séries ordinaires) et temps à deux côtés ensemble.
                    let tracking = data.inventoryTracking[exerciseName] ?? "reps"
                    let readable = tracking == "reps"
                        || (tracking == "time" && !(data.inventoryUnilateral[exerciseName] ?? false))
                    let sets = readable ? today.flatMap { row in
                        Self.restorableSets(row.sets, reps: row.reps ?? "")
                            .map { $0.merging(["weight_type": row.weightType ?? ""]) { $1 } }
                    } : []
                    let reps = sets.isEmpty ? r : sets.compactMap { $0.repsString() }.joined(separator: ",")
                    restored[exerciseName] = ExerciseLogResult(name: exerciseName, weight: w, reps: reps, sets: sets)
                    if !sets.isEmpty { restoredServerSets[exerciseName] = sets }
                }
            }
        }
        let local = localRecovery(date: data.todayDate)
        restored.merge(local) { _, local in local }
        // Reprise locale : mêmes garanties que la reprise serveur — la carte rouverte est réhydratée avec
        // ses séries enregistrées, sinon elles sont gardées en tête de tout renvoi (jamais écrasées).
        for (key, log) in local where !log.sets.isEmpty { restoredServerSets[key] = log.sets }
        restoredLogNames = Set(restored.keys)
        // Restore sessionStart BEFORE assigning logResults — persistDraftIfNeeded() fires on
        // didSet and would overwrite T0 with Date() if sessionStarted is still false at that point.
        if SessionDraftStore.loadStartedAt(date: data.todayDate, sessionType: draftSessionType) != nil {
            sessionStarted = true
            chrono.restore(date: data.todayDate, sessionType: draftSessionType)
        }
        logResults = restored
        if !sessionStarted && !restored.isEmpty {
            // Logs sans heure de début (ex. restaurés depuis le serveur) : séance démarrée, mais
            // l'heure de début n'est jamais inventée → pas de chrono, durée envoyée nil à la fin.
            sessionStarted = true
        }
        isResuming = !restored.isEmpty
        closurePending = serverCompleted == false && restored.keys.contains { name in
            data.weights[name]?.history?.contains {
                $0.date == data.todayDate && ($0.sessionType ?? "morning") == draftSessionType
            } ?? false
        }
        if serverSessionType == draftSessionType, serverCompleted == true,
           SessionDraftStore.isAutomaticCleanupAllowed(date: data.todayDate, sessionType: draftSessionType) {
            SessionDraftStore.clear(date: data.todayDate, sessionType: draftSessionType)
        }
    }

    /// Preserve all local entries, including names outside the injected plan.
    private func localRecovery(date: String) -> [String: ExerciseLogResult] {
        var restored: [String: ExerciseLogResult] = [:]
        for pending in SessionDraftStore.load(date: date, sessionType: draftSessionType) {
            let restoredSets = pending.sets.map(\.payload)
            restored[pending.occurrenceKey ?? pending.name] = ExerciseLogResult(
                occurrenceKey: pending.occurrenceKey,
                name: pending.name,
                weight: pending.weight,
                reps: pending.reps,
                rpe: pending.rpe,
                sets: restoredSets,
                isSecond: pending.isSecond,
                isBonus: pending.isBonus,
                equipmentType: pending.equipmentType,
                painZone: pending.painZone,
                notes: pending.notes ?? "",
                trackingType: pending.trackingType,
                barWeight: pending.barWeight,
                scheme: pending.scheme,
                isUnilateral: pending.isUnilateral,
                cardComplete: pending.cardComplete ?? false
            )
        }
        return restored
    }

    // Extra overrides the status source, never the common save gate/retry pipeline.
    // Completion describes server status, not acknowledgment of the local generation.
    func verifyFinishCompletion() async -> Bool {
        guard !isDayComposerLocal else { return false }
        guard draftSessionType != "bonus" else { return false }
        // Verif conservative : échec réseau = "non vérifié" (false), le caller
        // affiche `submitError` "Séance non confirmée en base — réessaie" au
        // user. Logger explicite + knownBackgroundSideEffects.
        do {
            return try await APIService.shared.fetchSeanceData().alreadyLogged
        } catch {
            exerciseLogger.error("verifyFinishCompletion: \(error.localizedDescription)")
            return false
        }
    }

    func handleFinishConflict() -> Bool {
        guard !rejectLocalFinalization() else { return false }
        guard draftSessionType != "bonus" else {
            submitError = "La séance existe déjà. Les données locales sont conservées ; leur synchronisation n’est pas confirmée."
            return false
        }
        if let date = seanceData?.todayDate {
            guard SessionDraftStore.isAutomaticCleanupAllowed(date: date, sessionType: draftSessionType) else {
                submitError = "La séance existe déjà. Les données locales sont conservées ; leur synchronisation n’est pas confirmée."
                return false
            }
            SessionDraftStore.clear(date: date, sessionType: draftSessionType)
        }
        commitWarning = "Séance déjà marquée terminée côté serveur."
        commitWarningStyle = .success
        return true
    }

    /// Shared completion branch: server status alone never retires protected recovery.
    func applyCompletedSessionRecoveryPolicy() {
        guard !isDayComposerLocal else { return }
        guard let date = seanceData?.todayDate else { return }
        if SessionDraftStore.isAutomaticCleanupAllowed(date: date, sessionType: draftSessionType) {
            SessionDraftStore.clear(date: date, sessionType: draftSessionType)
        } else {
            commitWarning = "Séance complétée côté serveur. Les données locales sont conservées ; leur synchronisation n’est pas confirmée."
            commitWarningStyle = .success
        }
    }

    // closeSession : knob PM-only honoré par SeanceSoirViewModel.finish
    // (branche "Reprendre plus tard" = persist exos sans écrire completed=True).
    // Ignoré ici : AM/bonus ferment toujours.
    func finish(rpe: Double?, comment: String, durationMin: Double? = nil, energyPre: Int? = nil, sessionName: String? = nil, bonusSession: Bool = false, closeSession: Bool = true) async {
        guard !rejectLocalFinalization() else { return }
        guard !isFinishing else { return }
        isFinishing = true
        prepareFinishRetry(rpe: rpe, comment: comment, durationMin: durationMin, energyPre: energyPre,
                           sessionName: sessionName, bonusSession: bonusSession, closeSession: closeSession)

        // Ask iOS for extra background time so the multi-step save (exercise POSTs + session POST)
        // completes even if the user backgrounds the app immediately after tapping "Terminer".
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(bgTask)
        }
        defer {
            isFinishing = false
            UIApplication.shared.endBackgroundTask(bgTask)
        }

        let (exos, exerciseLogs) = WorkoutPayloadBuilder.summaries(logResults)
        guard await saveExercisesForFinish() else { return }
        let date = finishSourceDate
        let isMorning = draftSessionType == "morning" && !bonusSession

        do {
            if isMorning, let date {
                let outcome = try await sendMorningSession(exos: exos, rpe: rpe, comment: comment,
                    date: date, durationMin: durationMin, energyPre: energyPre,
                    sessionName: sessionName, exerciseLogs: exerciseLogs)
                endPartTiming()
                if case .queuedOffline = outcome {
                    submitError = "Synchronisation en attente. Données conservées sur cet appareil."
                    return
                }
            } else {
                try await APIService.shared.logSession(exos: exos, rpe: rpe, comment: comment,
                                                       durationMin: durationMin, energyPre: energyPre,
                                                       bonusSession: bonusSession, sessionName: sessionName,
                                                       exerciseLogs: exerciseLogs, partStartedAt: chrono.startedAt)
                endPartTiming()
            }
        } catch APIError.serverError(409, _) {
            if isMorning {
                submitError = "La tentative n’est pas confirmée. Les données locales sont conservées."
                closureFailed()
                return
            }
            let confirmed = handleFinishConflict()
            await APIService.shared.fetchDashboard()
            if confirmed { showSuccess = true }
            return
        } catch {
            submitError = "Erreur lors de l'enregistrement : \(error.localizedDescription)"
            closureFailed()
            // Draft conservé intentionnellement : les données restent restaurables au redémarrage.
            // Une completion observée plus tard n'acquitte pas ces données locales.
            await APIService.shared.fetchDashboard()
            return
        }

        // seance_data is today-only. Fail closed across midnight rather than
        // accepting completion of another date; no claim of historical verification.
        let verified: Bool
        if isMorning {
            // Verif conservative : échec = non vérifié → submitError ci-dessous.
            let fresh: SeanceData?
            do {
                fresh = try await APIService.shared.fetchSeanceData()
            } catch {
                exerciseLogger.error("finish: \(error.localizedDescription)")
                fresh = nil
            }
            verified = fresh?.todayDate == date && fresh?.alreadyLogged == true
                && seanceData?.todayDate == date
        } else {
            verified = await verifyFinishCompletion()
        }

        await APIService.shared.fetchDashboard()
        if !verified || (isMorning && seanceData?.todayDate != date) {
            submitError = "Séance non confirmée en base — vérifie ta connexion et réessaie."
            closurePending = true
        } else {
            closurePending = false
            applyCompletedSessionRecoveryPolicy()
            BehaviorTracker.shared.record(.sessionEnd)
            if hasPerformedTrackedWork { await saveStrengthWorkoutToHealth() }
            showSuccess = true
        }
    }

    /// Clôture explicite (séance confirmée terminée côté serveur) : seule remise à « non démarrée ».
    func closeSessionTiming() {
        sessionStarted = false
    }

    /// Point d'entrée UNIQUE du démarrage : bannière, première saisie, premier log. Idempotent — une heure de
    /// début fixée n'est jamais réécrite (seule la restauration la recharge, depuis session_started_at_*).
    func startSession() {
        guard !isDayComposerLocal else { return }
        guard !sessionStarted else { return }
        sessionStarted = true
        if let date = seanceData?.todayDate {
            chrono.start(date: date, sessionType: draftSessionType)
        }
    }

    private func persistDraftIfNeeded() {
        guard !restoringProtectedLogs else { return }
        guard let date = seanceData?.todayDate else { return }
        if logResults.isEmpty {
            // Annuler le seul log (undo, remplacement) est une édition : une séance démarrée le reste,
            // heure de début et chrono conservés (avant : clearLogs + sessionStarted = false → départ
            // réinventé au log suivant). La clôture explicite passe par closeSessionTiming().
            if isDayComposerLocal {
                SessionDraftStore.save(date: date, sessionType: draftSessionType, values: [], authorization: provenanceAuthorization)
            } else {
                SessionDraftStore.clearLogsKeepingTiming(date: date, sessionType: draftSessionType)
            }
            return
        }
        startSession()   // premier log sans saisie préalable : même point d'entrée (no-op si déjà démarrée)
        let values = persistedLogValues()
        SessionDraftStore.save(date: date, sessionType: draftSessionType, values: values, authorization: provenanceAuthorization)
        if !isDayComposerLocal, let start = chrono.startedAt {   // heure de début inconnue : jamais persistée
            SessionDraftStore.saveStartedAt(date: date, sessionType: draftSessionType, startedAt: start)
        }
    }

    private func persistedLogValues() -> [PersistedExerciseLogResult] {
        logResults.values.map { log in
            PersistedExerciseLogResult(
                name: log.name,
                weight: log.weight,
                reps: log.reps,
                rpe: log.rpe,
                isSecond: log.isSecond,
                isBonus: log.isBonus,
                equipmentType: log.equipmentType,
                painZone: log.painZone,
                sets: log.sets.compactMap { s in
                    PersistedSet.preserving(s, trackingType: log.trackingType ?? seanceData?.inventoryTracking[log.name] ?? "reps")
                },
                trackingType: log.trackingType,
                notes: log.notes,
                barWeight: log.barWeight,
                scheme: log.scheme,
                isUnilateral: log.isUnilateral, occurrenceKey: log.occurrenceKey,
                cardComplete: log.cardComplete ? true : nil
            )
        }
    }

    /// Published owner state is not an acknowledgment. Compare the complete,
    /// canonically encoded payload using the same mapping as the writer.
    func persistedLogsMatchCurrentState() -> Bool {
        guard let date = seanceData?.todayDate else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let expected = try? encoder.encode(persistedLogValues().sorted { ($0.occurrenceKey ?? $0.name) < ($1.occurrenceKey ?? $1.name) }),
              let actual = try? encoder.encode(SessionDraftStore.load(date: date, sessionType: draftSessionType)
                .sorted { ($0.occurrenceKey ?? $0.name) < ($1.occurrenceKey ?? $1.name) }) else { return false }
        return expected == actual
    }

    func restoreUnacceptedLocalResults(_ previous: [String: ExerciseLogResult]) {
        guard isDayComposerLocal else { return }
        restoringProtectedLogs = true
        defer { restoringProtectedLogs = false }
        logResults = previous
    }
}
