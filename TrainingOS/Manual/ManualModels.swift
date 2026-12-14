import Foundation

// Manuel de Vince (M3) : le serveur calcule et rédige tous les textes ; l'app les affiche tels quels.
// Contrat : api/manual.py (manual_payload, statement_detail, life_events_payload, event_display).

struct ManualPayload: Codable, Equatable {
    let updatedAt: String?
    let subtitle: String
    let sections: [ManualSection]

    enum CodingKeys: String, CodingKey {
        case updatedAt = "updated_at"
        case subtitle, sections
    }
}

struct ManualSection: Codable, Equatable, Identifiable {
    let cls: String          // established | to_confirm | no_effect | waiting
    let title: String
    let count: Int
    let items: [ManualStatement]
    var id: String { cls }

    enum CodingKeys: String, CodingKey {
        case cls = "class"
        case title, count, items
    }
}

struct ManualStatement: Codable, Equatable, Identifiable, Hashable {
    let key: String
    let title: String
    let body: String
    let cls: String
    let meta: String
    let progress: Double?    // en attente seulement : n / n_required
    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case cls = "class"
        case key, title, body, meta, progress
    }
}

struct ManualDetail: Codable, Equatable {
    let key: String
    let title: String
    let body: String
    let cls: String
    let classTitle: String
    let method: String?
    let comparison: ManualComparison?
    let statsLine: String?
    let historyLines: [ManualHistoryLine]
    let retireNote: String
    let events: [LifeEvent]
    let eventsEmpty: String

    enum CodingKeys: String, CodingKey {
        case cls = "class"
        case classTitle = "class_title"
        case statsLine = "stats_line"
        case historyLines = "history_lines"
        case retireNote = "retire_note"
        case eventsEmpty = "events_empty"
        case key, title, body, method, comparison, events
    }
}

struct ManualComparison: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        let label: String
        let value: String
        let fraction: Double
        var id: String { label }
    }
    let title: String
    let rows: [Row]
}

struct ManualHistoryLine: Codable, Equatable, Identifiable {
    let date: String
    let text: String
    var id: String { date + text }
}

struct LifeEvent: Codable, Equatable, Identifiable {
    struct Display: Codable, Equatable {
        let title: String
        let dates: String
        let source: String
        let excluded: String?
        let month: String
    }
    let id: String
    let source: String       // user | auto
    let display: Display
    // Ligne brute (life_events) : pré-remplit la modification.
    let type: String
    let note: String?
    let startDate: String
    let endDate: String?
    let excludeFromManual: Bool

    var isUser: Bool { source == "user" }

    enum CodingKeys: String, CodingKey {
        case id, source, display, type, note
        case startDate = "start_date", endDate = "end_date", excludeFromManual = "exclude_from_manual"
    }
}

struct LifeEventsPayload: Codable, Equatable {
    let events: [LifeEvent]
}

/// Saisie « Noter un événement » : types que Vince peut noter (les autres sont détectés par le serveur).
struct LifeEventDraft: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case injury, illness, travel, stress, other
        var id: String { rawValue }
        var label: String {
            switch self {
            case .injury: "Blessure"
            case .illness: "Maladie"
            case .travel: "Voyage"
            case .stress: "Stress"
            case .other: "Autre"
            }
        }
        /// Case « exclure » cochée d'office pour blessure et maladie (même règle que db_manual.EXCLUDED_BY_DEFAULT).
        var excludedByDefault: Bool { self == .injury || self == .illness }
    }

    var note = ""
    var kind: Kind = .injury { didSet { exclude = kind.excludedByDefault } }
    var start: Date
    var end: Date? = nil     // nil = en cours
    var exclude = Kind.injury.excludedByDefault

    /// Événement modifié (nil = nouvel événement). Détecté : seules la note et l'exclusion sont envoyées.
    private(set) var editingId: String? = nil
    private(set) var isDetected = false

    init(start: Date) { self.start = start }

    /// Modification d'un événement existant (didSet de kind non appelé dans l'init : exclusion conservée).
    init(event: LifeEvent) {
        let day = { (s: String) in DateFormatter.isoDate.date(from: String(s.prefix(10))) }
        start = day(event.startDate) ?? DisplayClock.now
        end = event.endDate.flatMap(day)
        note = event.note ?? ""
        kind = Kind(rawValue: event.type) ?? .other
        exclude = event.excludeFromManual
        editingId = event.id
        isDetected = !event.isUser
    }

    var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSave: Bool { !trimmedNote.isEmpty && (end.map { $0 >= start.startOfDayMTL } ?? true) }

    /// Corps de PATCH /api/life_events/<id>. Détecté : note + exclusion seulement — type, dates, source et
    /// auto_key restent ceux du serveur (les dates d'un événement détecté sont recalculées à chaque passage).
    var patchPayload: [String: Any] {
        isDetected ? ["note": trimmedNote, "exclude_from_manual": exclude] : payload
    }

    /// Corps de POST /api/life_events (dates du calendrier de Montréal).
    var payload: [String: Any] {
        var p: [String: Any] = ["note": trimmedNote, "type": kind.rawValue,
                                "start_date": DateFormatter.isoDate.string(from: start),
                                "exclude_from_manual": exclude]
        p["end_date"] = end.map { DateFormatter.isoDate.string(from: $0) } ?? NSNull()
        return p
    }
}

private extension Date {
    var startOfDayMTL: Date { Calendar.mtl.startOfDay(for: self) }
}
