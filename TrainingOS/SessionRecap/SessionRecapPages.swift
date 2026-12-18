import SwiftUI
import Combine

// MARK: - Lot 3 — écran de récap : page 1 (Verdict) → page 2 (Ce que tu as fait)
// Présentation seule : toutes les valeurs viennent de SessionRecap (GET /api/session_recap).
// Une valeur nil = élément absent, jamais de valeur de secours.

struct SessionRecapSheet: View {
    let recap: SessionRecap
    /// false à la réouverture depuis l'onglet Séance : la vibration record ne vaut que juste après la séance.
    var haptics: Bool = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RecapVerdictPage(recap: recap, close: { dismiss() }, haptics: haptics)
        }
    }
}

/// Charge le récap depuis le serveur. Aucun récap de secours : échec = message explicite + « Réessayer ».
@MainActor
final class SessionRecapLoader: ObservableObject {
    enum State: Equatable { case loading, loaded(SessionRecap), unavailable }
    @Published private(set) var state: State = .loading
    var fetch: (String, String?) async throws -> SessionRecap = { try await APIService.shared.fetchSessionRecap(date: $0, sessionType: $1) }

    func load(date: String, sessionType: String?, muscles: [String: ExerciseMuscleMetadata]) async {
        state = .loading
        do { state = .loaded(try await fetch(date, sessionType).withMuscles(muscles)) }
        catch is CancellationError { return }
        catch { state = .unavailable }
    }

    var recap: SessionRecap? { if case .loaded(let r) = state { return r }; return nil }
}

struct SessionRecapRemoteSheet: View {
    let date: String
    let sessionType: String?
    var haptics: Bool = true
    @StateObject private var loader = SessionRecapLoader()
    @Environment(\.dismiss) private var dismiss

    private func load() async {
        await loader.load(date: date, sessionType: sessionType,
                          muscles: APIService.shared.dashboard?.exerciseMuscleMetadata ?? [:])
    }

    var body: some View {
        Group {
            switch loader.state {
            case .loaded(let recap): SessionRecapSheet(recap: recap, haptics: haptics)
            case .loading: ProgressView("Chargement du récap…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable: RecapUnavailableView(retry: { Task { await load() } }, close: { dismiss() })
            }
        }
        .background(Color.appBg.ignoresSafeArea())
        .task { await load() }
    }
}

struct RecapUnavailableView: View {
    let retry: () -> Void
    var close: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 16) {
            Text("Récap indisponible")
                .font(.appTitle).foregroundColor(.appTextPrimary)
            Text("La séance n'est pas encore enregistrée sur le serveur (hors ligne ?).")
                .font(.appLabel).foregroundColor(.appTextSecondary).multilineTextAlignment(.center)
            PrimaryButton(title: "Réessayer", action: retry)
            if let close { Button("Fermer", action: close).font(.appLabel) }
        }
        .padding(.appPagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Formatage (aucun calcul) — partagé avec l'onglet Séance terminée

enum RecapFormat {
    static var units: UnitSettings { UnitSettings.shared }

    static func dayLabel(_ iso: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "America/Montreal")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: iso) else { return iso }
        let out = DateFormatter()
        out.locale = Locale(identifier: "fr_CA")
        out.timeZone = TimeZone(identifier: "America/Montreal")
        out.dateFormat = "EEE d MMM"
        return out.string(from: date)
    }

    static func sets(_ sets: [RecapSet], tracking: String) -> String {
        setsText(sets, tracking: tracking) { units.inputStr($0) }
    }

    static func groups(_ sets: [RecapSet], tracking: String) -> [String] {
        setsGroups(sets, tracking: tracking) { units.inputStr($0) }
    }

    /// Chargé : charges consécutives regroupées — « 195 × 8 · 8 · 6 », « 110 × 10 · 120 × 12 · 12 ».
    /// Sans charge : reps seules. Chronométré : « 30 s · 30 s ». Jamais « 0 × ». `weight` formate l'unité.
    static func setsText(_ sets: [RecapSet], tracking: String = "reps", weight: (Double) -> String) -> String {
        setsGroups(sets, tracking: tracking, weight: weight).joined(separator: " · ")
    }

    /// Groupes insécables : un par charge consécutive. La vue ne coupe qu'ENTRE deux groupes.
    static func setsGroups(_ sets: [RecapSet], tracking: String = "reps", weight: (Double) -> String) -> [String] {
        // Exercice fait mais séries illisibles (ou protocole / mobilité) : « Fait », jamais d'omission.
        guard !sets.isEmpty else { return ["Fait"] }
        switch tracking {
        case "time":
            return [sets.map { set in
                if let l = set.left, let r = set.right { return "G \(l) s · D \(r) s" }
                return "\(set.reps) s"
            }.joined(separator: " · ")]
        case "carry": return [sets.map { "\($0.distance ?? 0) m" }.joined(separator: " · ")]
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

    static func primaryMuscle(_ metadata: ExerciseMuscleMetadata?) -> String? {
        guard let raw = metadata?.muscleSpecific ?? metadata?.muscleGroup,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CatalogueTaxonomy.muscle(raw)
    }

    static func effort(_ effort: RecapEffort) -> String {
        switch effort {
        case .rir(let v): return "RIR " + decimal(v)
        case .rpe(let v): return "RPE " + RPEHelper.display(v)
        }
    }

    private static let hour: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.timeZone = Calendar.mtl.timeZone
        f.dateFormat = "H' h 'mm"
        return f
    }()

    /// Récap venu du cache (réseau en échec) : jamais présenté comme frais (même règle que Santé).
    static func freshness(_ cachedAt: Date?, now: Date = DisplayClock.now) -> String? {
        guard let cachedAt else { return nil }
        return OfflineDayLabel.text(savedAt: cachedAt, now: now) ?? "Mis à jour à \(hour.string(from: cachedAt)) · hors ligne"
    }

    static func decimal(_ v: Double) -> String {
        String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    static func comparison(_ row: RecapComparisonRow, _ value: Double) -> String {
        switch row.kind {
        case .volume: return units.formatTonnage(value)
        case .sets: return "\(Int(value))"
        case .duration: return "\(Int(value)) min"
        case .effort: return row.effortIsRIR ? "RIR " + decimal(value) : "RPE " + RPEHelper.display(value)
        }
    }

    static func comparisonLabel(_ kind: RecapComparisonRow.Kind, _ c: RecapComparison) -> String {
        switch kind {
        case .volume: return c.volumeOnCommonExercises ? "Volume (exercices communs)" : "Volume"
        case .sets: return c.setsOnCommonExercises ? "Séries (exercices communs)" : "Séries"
        case .duration: return "Durée"
        case .effort: return "Effort"
        }
    }
}

// MARK: - Boutons ronds (≥ 44 pt)

private struct RoundIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.appHeadline)
                .foregroundColor(.appTextPrimary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.appCard))
                .overlay(Circle().stroke(Color.appSeparator, lineWidth: .appHairline))
        }
        .buttonStyle(SpringButtonStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - Page 1 — Le verdict

struct RecapVerdictPage: View {
    let recap: SessionRecap
    let close: () -> Void
    /// false dans les #Preview : aucune vibration.
    var haptics: Bool = true
    /// Vibration succès une seule fois par ouverture (l'état survit au push/pop de la page 2).
    @State private var recordsShown = false
    /// Confettis (tableau final) : une fois par ouverture.
    @State private var confetti = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tableau final (ThemeIdentity.recapStyle .finalScoreboard, Altitude). nil = récap standard.
    private var finalBoard: ThemeScoreboard? {
        AppTheme.shared.identity.recapStyle == .finalScoreboard ? AppTheme.shared.identity.scoreboard : nil
    }

    private struct KPI: Identifiable {
        let id: String
        let label: String
        let value: String
        let detail: String?
        let detailIsAccent: Bool
    }

    private var kpis: [KPI] {
        var out: [KPI] = []
        if let volume = recap.volume {
            let delta = recap.volumeDeltaPct.map { d -> String in
                let r = Int(d.rounded())
                let scope = recap.volumeDeltaOnCommonExercises ? " · à exercices égaux" : ""
                return (r == 0 ? "= dernière fois" : "\(r > 0 ? "+" : "−")\(abs(r)) % vs dernière fois") + scope
            }
            out.append(KPI(id: "volume", label: "VOLUME TOTAL", value: RecapFormat.units.formatTonnage(volume),
                           detail: delta, detailIsAccent: true))
        }
        if let duration = recap.durationMin {
            out.append(KPI(id: "duration", label: "DURÉE", value: "\(Int(duration)) min", detail: nil, detailIsAccent: false))
        }
        if recap.setCount > 0 {
            var detail = "\(recap.exerciseCount) exercice\(recap.exerciseCount > 1 ? "s" : "")"
            if recap.bonusCount > 0 { detail += " · \(recap.bonusCount) bonus" }
            out.append(KPI(id: "sets", label: "SÉRIES", value: "\(recap.setCount)", detail: detail, detailIsAccent: false))
        }
        if let effort = recap.effort {
            out.append(KPI(id: "effort", label: "EFFORT", value: RecapFormat.effort(effort), detail: nil, detailIsAccent: false))
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appSectionSpacing) {
                header
                if let board = finalBoard {
                    RecapFinalBoard(recap: recap, board: board)
                    verdict
                    if let best = recap.records.first {
                        RecapPlayerCard(record: best, board: board)
                            .onAppear { if haptics { recordsShown = true } }
                            .sensoryFeedback(.success, trigger: recordsShown) { _, shown in shown }
                    }
                    ForEach(Array(recap.records.dropFirst().enumerated()), id: \.offset) { _, record in
                        RecapRecordCard(record: record, featured: false)
                    }
                } else {
                    verdict
                    kpiGrid
                    records
                }
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.appBg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { detailButton }
        .overlay {
            if confetti, let board = finalBoard {
                ConfettiView(colors: [board.digits, board.line]).allowsHitTesting(false).accessibilityHidden(true).ignoresSafeArea()
            }
        }
        .onAppear { if finalBoard != nil, !reduceMotion, !DisplayClock.isFrozen { confetti = true } }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("\(recap.sessionName) · \(RecapFormat.dayLabel(recap.date))")
                .font(.appCaption.weight(.semibold))
                .textCase(.uppercase)
                .tracking(1.5)
                .foregroundColor(.appTextSecondary)
            Spacer()
            RoundIconButton(systemName: "xmark", label: "Fermer le récap", action: close)
        }
    }

    @ViewBuilder
    private var verdict: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = recap.verdictTitle {
                Text("VERDICT")
                    .font(.appMicro.weight(.bold))
                    .tracking(2)
                    .foregroundColor(.forge)
                Text(title.uppercased())
                    .font(finalBoard == nil ? .appHero : ScoreboardSessionView.labelFont(40, .heavy))
                    .fontWidth(.condensed)
                    .foregroundColor(.appTextPrimary)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text(recap.sessionName.uppercased())
                    .font(.appHero)
                    .fontWidth(.condensed)
                    .foregroundColor(.appTextPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(recap.verdictSubtitle)
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let freshness = RecapFormat.freshness(recap.cachedAt) {
                Text(freshness).font(.appCaption).foregroundColor(.appTextSecondary)
            }
        }
        .modifier(RecapLCDIfReadout())
        .accessibilityElement(children: .combine)
    }

    private var kpiGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: .appCardSpacing),
                            GridItem(.flexible(), spacing: .appCardSpacing)],
                  spacing: .appCardSpacing) {
            ForEach(kpis) { kpi in
                if RecapLCDIfReadout.isLCD {
                    VStack(alignment: .leading, spacing: 6) {
                        StatsReadout(value: kpi.value, label: kpi.label, size: 28) { EmptyView() }
                        if let detail = kpi.detail {
                            Text(detail)
                                .font(.appCaption.weight(kpi.detailIsAccent ? .semibold : .regular))
                                .foregroundColor(kpi.detailIsAccent ? .forge : .appTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .accessibilityElement(children: .combine)
                } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(kpi.label)
                        .font(.appMicro.weight(.bold))
                        .tracking(1.5)
                        .foregroundColor(.appTextSecondary)
                    Text(kpi.value)
                        .font(.appCardMetric)
                        .foregroundColor(.appTextPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let detail = kpi.detail {
                        Text(detail)
                            .font(.appCaption.weight(kpi.detailIsAccent ? .semibold : .regular))
                            .foregroundColor(kpi.detailIsAccent ? .forge : .appTextSecondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .padding(.appCardInsetH)
                .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
                .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private var records: some View {
        if !recap.records.isEmpty {
            VStack(alignment: .leading, spacing: .appCardSpacing) {
                Text("RECORDS DU JOUR")
                    .font(.appMicro.weight(.bold))
                    .tracking(2)
                    .foregroundColor(.appTextSecondary)
                ForEach(Array(recap.records.enumerated()), id: \.offset) { index, record in
                    RecapRecordCard(record: record, featured: index == 0)
                }
            }
            .onAppear { if haptics { recordsShown = true } }
            .sensoryFeedback(.success, trigger: recordsShown) { _, shown in shown }
        }
    }

    private var detailButton: some View {
        NavigationLink {
            RecapDetailPage(recap: recap)
        } label: {
            Text("Voir ce que j'ai fait →")
                .font(.appHeadline)
                .foregroundColor(.appBg)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appTextPrimary))
        }
        .buttonStyle(SpringButtonStyle())
        .padding(.horizontal, .appPagePadding)
        .padding(.bottom, 8)
        .background(Color.appBg)
    }
}

/// Tableau « FINAL » (Altitude) : volume du jour, puis durée · exercices · effort (champs présents seulement).
/// Le récap ne reçoit aucune normale de volume : TOI seul, sans pointage ni bandeau de victoire.
private struct RecapFinalBoard: View {
    let recap: SessionRecap
    let board: ThemeScoreboard

    private var line: String {
        var parts: [String] = []
        if let duration = recap.durationMin { parts.append("\(Int(duration)) min") }
        if recap.exerciseCount > 0 { parts.append("\(recap.exerciseCount) exercice\(recap.exerciseCount > 1 ? "s" : "")") }
        if recap.setCount > 0 { parts.append("\(recap.setCount) série\(recap.setCount > 1 ? "s" : "")") }
        if let effort = recap.effort { parts.append(RecapFormat.effort(effort)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 8) {
            Text("FINAL")
                .font(ScoreboardSessionView.labelFont(22, .heavy))
                .tracking(3)
                .foregroundColor(.appTextPrimary)
            if let volume = recap.volume {
                HStack(spacing: 8) {
                    ThemeTeamMark(size: 36)
                    Text("TOI")
                        .font(ScoreboardSessionView.labelFont(14, .bold))
                        .foregroundColor(.appTextSecondary)
                }
                Text(RecapFormat.units.formatTonnage(volume))
                    .font(.themeNumber(44))
                    .foregroundColor(board.digits)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel("Volume total \(RecapFormat.units.formatTonnage(volume))")
            }
            if !line.isEmpty {
                Text(line)
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .modifier(ScoreboardPanel(border: board.digits, borderWidth: 3))
        .accessibilityElement(children: .combine)
    }
}

/// « Joueur du match » (Altitude) : premier record signalé par le récap, son meilleur set. Aucun record → pas de carte
/// (le récap ne calcule pas de meilleur set à l'échelle de la séance).
private struct RecapPlayerCard: View {
    let record: RecapRecord
    let board: ThemeScoreboard

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.exercise)
                .font(.appHeadline)
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(RecapFormat.units.inputStr(record.weight)) × \(record.reps)")
                .font(.themeNumber(30))
                .foregroundColor(.appTextPrimary)
            Text("TOUCHÉ ! \(RecapRecordCard.kindLabel(record))")
                .font(ScoreboardSessionView.labelFont(16, .heavy))
                .foregroundColor(board.digitsInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(board.digits)
                .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
            Text(RecapRecordCard.previous(record))
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.appCardInsetH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(windowTitle: "Joueur du match")
        .accessibilityElement(children: .combine)
    }
}

private struct RecapRecordCard: View {
    let record: RecapRecord
    let featured: Bool

    static func kindLabel(_ record: RecapRecord) -> String { record.kind == .weight ? "RECORD DE CHARGE" : "RECORD DE REPS" }
    private var main: String {
        "\(record.exercise) · \(RecapFormat.units.inputStr(record.weight)) × \(record.reps)"
    }
    static func previous(_ record: RecapRecord) -> String {
        let old = "\(RecapFormat.units.inputStr(record.previousWeight)) × \(record.previousReps) · \(RecapFormat.dayLabel(record.previousDate))"
        if let gain = record.gainLbs { return "+\(RecapFormat.units.format(gain)) sur ton meilleur (\(old))" }
        return "Ancien record \(old)"
    }

    var body: some View {
        let fg: Color = featured ? .onAccent : .appTextPrimary
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "trophy.fill")
                .font(.appTitle)
                .foregroundColor(featured ? .onAccent : .forge)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.kindLabel(record))
                    .font(.appMicro.weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(fg.opacity(0.8))
                Text(main)
                    .font(.appHeadline)
                    .foregroundColor(fg)
                Text(Self.previous(record))
                    .font(.appCaption)
                    .foregroundColor(fg.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.appCardInsetH)
        .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(featured ? Color.forge : Color.appCard))
        .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(featured ? Color.clear : Color.forge, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Page 2 — Ce que tu as fait

struct RecapDetailPage: View {
    let recap: SessionRecap
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appSectionSpacing) {
                HStack(spacing: 12) {
                    RoundIconButton(systemName: "arrow.left", label: "Retour au verdict") { dismiss() }
                    Text("CE QUE TU AS FAIT")
                        .font(.appTitle)
                        .foregroundColor(.appTextPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                muscles
                exercises
                comparison
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(Color.appBg.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private func sectionTitle(_ text: String) -> some View {
        if !AppTheme.shared.identity.hasWindowBar {
            Text(text)
                .font(.appMicro.weight(.bold))
                .tracking(2)
                .foregroundColor(.appTextSecondary)
        }
    }

    @ViewBuilder
    private var muscles: some View {
        if let top = recap.muscles.first?.sets, top > 0 {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("MUSCLES DU JOUR")
                if let zoneTop = recap.zoneSets.values.max(), zoneTop > 0 {
                    // Plus de séries = accent plus plein. Plancher 0,3 : une zone travaillée reste visible.
                    MuscleMapView(zones: Set(recap.zoneSets.keys), tint: .forge, displayMode: .both,
                                  intensity: recap.zoneSets.mapValues { 0.3 + 0.7 * Double($0) / Double(zoneTop) })
                        .frame(maxWidth: .infinity)
                        .frame(height: 150)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(recap.muscles, id: \.muscle) { line in
                        RecapMuscleBar(line: line, fraction: Double(line.sets) / Double(top))
                    }
                }
                Text(recap.zoneSets.isEmpty ? "Plus la barre est longue, plus tu as fait de séries."
                     : "Plus la zone est pleine et la barre longue, plus tu as fait de séries.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
            }
            .padding(.appCardInsetH)
            .recapCard(windowTitle: "Muscles du jour")
        }
    }

    @ViewBuilder
    private var exercises: some View {
        if !recap.exercises.isEmpty {
            VStack(alignment: .leading, spacing: .appCardSpacing) {
                sectionTitle("EXERCICE PAR EXERCICE")
                if AppTheme.shared.identity.listStyle.isPlaylist {
                    // Playlist : une fenêtre, pistes numérotées sans carte propre, mêmes contenus.
                    VStack(spacing: 0) {
                        ForEach(Array(recap.exercises.enumerated()), id: \.element.name) { i, line in
                            if i > 0 { Divider() }
                            RecapExerciseCard(line: line, trackNumber: i + 1)
                        }
                    }
                    .recapCard(windowTitle: "Exercice par exercice")
                } else {
                    ForEach(recap.exercises, id: \.name) { RecapExerciseCard(line: $0) }
                }
                Text("La courbe montre ta meilleure série sur tes 6 dernières séances ; le point coloré, c'est aujourd'hui.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var comparison: some View {
        if let c = recap.comparison, !c.rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("TOI VS TA DERNIÈRE \(recap.sessionName.uppercased())")
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("")
                        Text(RecapFormat.dayLabel(c.previousDate)).font(.appCaption).foregroundColor(.appTextSecondary)
                        Text("Aujourd'hui").font(.appCaption).foregroundColor(.appTextSecondary)
                    }
                    ForEach(c.rows, id: \.kind) { row in
                        GridRow {
                            Text(RecapFormat.comparisonLabel(row.kind, c))
                                .font(.appLabel).foregroundColor(.appTextSecondary)
                            Text(RecapFormat.comparison(row, row.previous))
                                .font(.appLabel).foregroundColor(.appTextPrimary)
                            Text(RecapFormat.comparison(row, row.today))
                                .font(.appLabel.weight(.bold))
                                .foregroundColor(row.kind == .volume ? .forge : .appTextPrimary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.appCardInsetH)
            .frame(maxWidth: .infinity, alignment: .leading)
            .recapCard(windowTitle: "Toi vs ta dernière \(recap.sessionName)")
        }
    }
}

/// readouts .lcd (Lecteur) : bloc dans un afficheur LCD encastré ; sinon inchangé.
private struct RecapLCDIfReadout: ViewModifier {
    static var isLCD: Bool {
        if case .lcd = AppTheme.shared.identity.readouts { return true }
        return false
    }
    func body(content: Content) -> some View {
        if Self.isLCD { content.lcdScreen() } else { content }
    }
}

private extension View {
    /// Carte du récap : fenêtre titrée si le thème a une barre (Lecteur), sinon fond de carte d'origine.
    @ViewBuilder func recapCard(windowTitle: String) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            glassCard(windowTitle: windowTitle)
        } else {
            background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        }
    }
}

private struct RecapMuscleBar: View {
    let line: RecapMuscleLine
    let fraction: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(line.muscle).font(.appLabel).foregroundColor(.appTextPrimary)
                Spacer()
                Text("\(line.sets) série\(line.sets > 1 ? "s" : "")").font(.appCaption).foregroundColor(.appTextSecondary)
            }
            GeometryReader { geo in
                Capsule().fill(Color.forge).frame(width: max(4, geo.size.width * fraction))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RecapExerciseCard: View {
    let line: RecapExerciseLine
    /// Playlist (Lecteur) : numéro de piste, pas de carte propre. nil = carte d'origine.
    var trackNumber: Int? = nil

    private var lastPrefix: String {
        guard line.displayGroups.count > 1, let equipment = line.comparedEquipment else { return "dernière fois " }
        return "dernière fois (\(equipment)) "
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(trackNumber.map { "\($0). \(line.name)" } ?? line.name)
                        .font(.appLabel.weight(.semibold)).foregroundColor(.appTextSecondary)
                    if line.isBonus {
                        Text("BONUS").font(.appMicro.weight(.bold)).foregroundColor(.forge)
                    }
                }
                ForEach(Array(line.displayGroups.enumerated()), id: \.offset) { _, group in
                    if let equipment = group.equipment {
                        Text(equipment).font(.appCaption).foregroundColor(.appTextSecondary)
                    }
                    RecapSetsLine(groups: RecapFormat.groups(group.sets, tracking: line.tracking),
                                  font: { .appCardMetric(scale: $0) }, color: .appTextPrimary)
                }
                if let last = line.lastTimeSets {
                    RecapSetsLine(groups: RecapFormat.groups(last, tracking: line.tracking), prefix: lastPrefix,
                                  font: { .appCaption(scale: $0) }, scales: (1, 0.92, 0.85), color: .appTextSecondary)
                }
                if let subtitle = line.subtitle {
                    Text(subtitle)
                        .font(.appCaption)
                        .foregroundColor(line.trend == .down ? .appDanger : .appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                if line.curve.count >= 2 {
                    RecapSparkline(values: line.curve)
                        .frame(width: 72, height: 28)
                        .accessibilityHidden(true)
                }
                if let title = line.title {
                    RecapBadgeView(text: title, isNew: line.isNew, trend: line.trend ?? .stable)
                }
            }
        }
        .padding(.appCardInsetH)
        .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(trackNumber == nil ? Color.appCard : Color.clear))
        .accessibilityElement(children: .combine)
    }
}

/// Séries sur UNE ligne, jamais coupée à l'intérieur d'un groupe : d'abord la ligne entière à taille
/// décroissante (`scales`), puis seulement une coupure ENTRE groupes de charge (une ligne par groupe,
/// aucune ne commence par « · »). Un groupe seul ne se coupe jamais : il rétrécit.
struct RecapSetsLine: View {
    let groups: [String]
    var prefix: String = ""
    let font: (CGFloat) -> Font
    var scales: (CGFloat, CGFloat, CGFloat) = (1, 0.8, 0.6)
    let color: Color

    private var full: String { prefix + groups.joined(separator: " · ") }

    private func single(_ scale: CGFloat) -> some View {
        Text(full).font(font(scale)).lineLimit(1)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            single(scales.0)
            single(scales.1)
            single(scales.2)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    Text((index == 0 ? prefix : "") + group)
                        .font(font(scales.2))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .foregroundColor(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(full)
    }
}

/// 4 états distincts au premier coup d'œil : hausse = plein accent ; neutre = gris ; baisse = rouge
/// atténué ; « Nouveau » = contour accent sans remplissage.
private struct RecapBadgeView: View {
    let text: String
    let isNew: Bool
    let trend: RecapTrend

    private var fg: Color {
        if isNew { return .forge }
        switch trend {
        case .up: return .onAccent
        case .stable: return .appTextPrimary
        case .down: return .appDanger
        }
    }
    private var fill: Color {
        if isNew { return .clear }
        switch trend {
        case .up: return .forge
        case .stable: return Color.appTextMuted.opacity(0.35)
        case .down: return Color.appDanger.opacity(0.16)
        }
    }

    var body: some View {
        Text(text)
            .font(.appCaption.weight(.bold))
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(fill))
            .overlay(Capsule().stroke(isNew ? Color.forge : .clear, lineWidth: 1.5))
            .accessibilityLabel(trend == .down ? "\(text), en baisse" : text)
    }
}

private struct RecapSparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geo in
            let lo = values.min() ?? 0
            let hi = values.max() ?? 0
            let span = hi - lo
            let step = geo.size.width / CGFloat(max(1, values.count - 1))
            let points: [CGPoint] = values.enumerated().map { i, v in
                let y = span > 0 ? (1 - CGFloat((v - lo) / span)) : 0.5
                return CGPoint(x: CGFloat(i) * step, y: 3 + y * (geo.size.height - 6))
            }
            ZStack {
                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: first)
                    points.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(Color.appTextMuted, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(Color.forge).frame(width: 7, height: 7).position(last)
                }
            }
        }
    }
}

// MARK: - Aperçus (données d'exemple, aucune séance requise)

extension SessionRecap {
    /// Payload d'exemple au format de GET /api/session_recap (aperçus et tests de rendu).
    static var preview: SessionRecap {
        // swiftlint:disable:next force_try
        var recap = try! JSONDecoder().decode(SessionRecap.self, from: Data(previewJSON.utf8))
        recap.muscles = [RecapMuscleLine(muscle: "Pectoraux", sets: 7), RecapMuscleLine(muscle: "Épaules", sets: 2),
                         RecapMuscleLine(muscle: "Triceps", sets: 2)]
        recap.zoneSets = [.chest: 7, .shoulders: 2, .triceps: 2]
        return recap
    }

    static let previewJSON = """
        {"date": "2026-11-29", "session_name": "Push A", "volume": 9420, "volume_delta_pct": 4.2,
         "volume_delta_on_common_exercises": false, "duration_min": null, "rpe": null, "set_count": 11,
         "exercise_count": 5, "bonus_count": 1, "effort": {"kind": "rir", "value": 2},
         "records": [{"kind": "weight", "exercise": "Bench Press", "weight": 205, "reps": 5, "gain_lbs": 5,
                      "previous_weight": 200, "previous_reps": 3, "previous_date": "2026-11-08"}],
         "exercises": [
          {"name": "Bench Press", "tracking": "reps", "is_bonus": false, "set_count": 3,
           "sets": [{"weight": 205, "reps": 5, "rir": 2}, {"weight": 195, "reps": 8, "rir": 2}, {"weight": 195, "reps": 6, "rir": 2}],
           "last_sets": [{"weight": 195, "reps": 8, "rir": 2}, {"weight": 195, "reps": 7, "rir": 2}],
           "title": "+10 lb", "subtitle": "8 → 5 reps, sous ta fourchette (6-8) : garde 205 lb jusqu'à 6 reps",
           "trend": "up", "curve": [240, 245, 239]},
          {"name": "Overhead Press", "tracking": "reps", "is_bonus": false, "set_count": 2,
           "sets": [{"weight": 115, "reps": 10, "rir": 2}, {"weight": 115, "reps": 8, "rir": 2}],
           "equipment_groups": [{"equipment": "Haltères", "sets": [{"weight": 115, "reps": 10, "rir": 2}]},
                                {"equipment": "Câble", "sets": [{"weight": 115, "reps": 8, "rir": 2}]}],
           "compared_equipment": "Haltères",
           "last_sets": [{"weight": 115, "reps": 8, "rir": 2}, {"weight": 115, "reps": 8, "rir": 2}],
           "title": "+2 reps", "subtitle": null, "trend": "up", "curve": [142, 153]},
          {"name": "Dips", "tracking": "reps", "is_bonus": false, "set_count": 2,
           "sets": [{"weight": 0, "reps": 12, "rir": 2}, {"weight": 0, "reps": 10, "rir": 2}],
           "last_sets": [{"weight": 0, "reps": 12, "rir": 2}, {"weight": 0, "reps": 10, "rir": 2}],
           "title": "Identique", "subtitle": null, "trend": "stable", "curve": []},
          {"name": "Incline DB Press", "tracking": "reps", "is_bonus": false, "set_count": 2,
           "sets": [{"weight": 50, "reps": 8, "rir": 2}, {"weight": 50, "reps": 7, "rir": 2}],
           "last_sets": [{"weight": 65, "reps": 10, "rir": 2}, {"weight": 65, "reps": 9, "rir": 2}],
           "title": "−15 lb", "subtitle": "↓ 1RM estimé 63 lbs vs 87 lbs (meilleur des 4 dernières séances). Garde 50 lbs, récupère avant d'augmenter.",
           "trend": "down", "curve": [87, 63]},
          {"name": "Cable Fly", "tracking": "reps", "is_bonus": true, "set_count": 2,
           "sets": [{"weight": 30, "reps": 15, "rir": 2}, {"weight": 30, "reps": 12, "rir": 2}],
           "last_sets": null, "title": "Nouveau", "subtitle": null, "trend": "up", "curve": []}],
         "comparison": {"previous_date": "2026-11-22", "volume_on_common_exercises": true, "sets_on_common_exercises": true,
                        "rows": [{"kind": "volume", "previous": 9040, "today": 9420}, {"kind": "sets", "previous": 9, "today": 9}]},
         "verdict": {"kind": "best", "weeks": null, "title": "Ta meilleure Push A",
                     "subtitle": "1 record · volume +4 % à exercices égaux"}}
        """
}

#Preview("Récap · Verdict") {
    NavigationStack { RecapVerdictPage(recap: .preview, close: {}, haptics: false) }
}

#Preview("Récap · Ce que tu as fait") {
    NavigationStack { RecapDetailPage(recap: .preview) }
}
