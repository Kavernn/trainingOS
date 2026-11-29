import SwiftUI

// MARK: - Lot 3 — écran de récap : page 1 (Verdict) → page 2 (Ce que tu as fait)
// Présentation seule : toutes les valeurs viennent de SessionRecap (SessionRecapBuilder).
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
        SessionRecapBuilder.setsText(sets, tracking: tracking) { units.inputStr($0) }
    }

    static func groups(_ sets: [RecapSet], tracking: String) -> [String] {
        SessionRecapBuilder.setsGroups(sets, tracking: tracking) { units.inputStr($0) }
    }

    static func effort(_ effort: RecapEffort) -> String {
        switch effort {
        case .rir(let v): return "RIR " + decimal(v)
        case .rpe(let v): return "RPE " + RPEHelper.display(v)
        }
    }

    static func decimal(_ v: Double) -> String {
        String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    static func badge(_ badge: RecapBadge) -> String {
        switch badge {
        case .heavier(let d): return "+" + units.format(d)
        case .lighter(let d): return "−" + units.format(d)
        case .moreReps(let n): return "+\(n) reps"
        case .fewerReps(let n): return "−\(n) reps"
        case .same: return "="
        case .new: return "Nouveau"
        }
    }

    static func badgeAccessibility(_ badge: RecapBadge) -> String {
        switch badge {
        case .heavier(let d): return "\(units.format(d)) de plus que la dernière fois"
        case .lighter(let d): return "\(units.format(d)) de moins que la dernière fois"
        case .moreReps(let n): return "\(n) répétitions de plus que la dernière fois"
        case .fewerReps(let n): return "\(n) répétitions de moins que la dernière fois"
        case .same: return "Identique à la dernière fois"
        case .new: return "Nouvel exercice"
        }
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
                verdict
                kpiGrid
                records
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.appBg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { detailButton }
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
                    .font(.appHero)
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
        }
        .accessibilityElement(children: .combine)
    }

    private var kpiGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: .appCardSpacing),
                            GridItem(.flexible(), spacing: .appCardSpacing)],
                  spacing: .appCardSpacing) {
            ForEach(kpis) { kpi in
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

private struct RecapRecordCard: View {
    let record: RecapRecord
    let featured: Bool

    private var kindLabel: String { record.kind == .weight ? "RECORD DE CHARGE" : "RECORD DE REPS" }
    private var main: String {
        "\(record.exercise) · \(RecapFormat.units.inputStr(record.weight)) × \(record.reps)"
    }
    private var previous: String {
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
                Text(kindLabel)
                    .font(.appMicro.weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(fg.opacity(0.8))
                Text(main)
                    .font(.appHeadline)
                    .foregroundColor(fg)
                Text(previous)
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

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.appMicro.weight(.bold))
            .tracking(2)
            .foregroundColor(.appTextSecondary)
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
            .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        }
    }

    @ViewBuilder
    private var exercises: some View {
        if !recap.exercises.isEmpty {
            VStack(alignment: .leading, spacing: .appCardSpacing) {
                sectionTitle("EXERCICE PAR EXERCICE")
                ForEach(recap.exercises, id: \.name) { RecapExerciseCard(line: $0) }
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
            .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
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
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(line.name).font(.appLabel.weight(.semibold)).foregroundColor(.appTextSecondary)
                    if line.isBonus {
                        Text("BONUS").font(.appMicro.weight(.bold)).foregroundColor(.forge)
                    }
                }
                RecapSetsLine(groups: RecapFormat.groups(line.todaySets, tracking: line.tracking),
                              font: { .appCardMetric(scale: $0) }, color: .appTextPrimary)
                if let last = line.lastTimeSets {
                    RecapSetsLine(groups: RecapFormat.groups(last, tracking: line.tracking), prefix: "dernière fois ",
                                  font: { .appCaption(scale: $0) }, scales: (1, 0.92, 0.85), color: .appTextSecondary)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                if line.sparkline.count >= 2 {
                    RecapSparkline(values: line.sparkline)
                        .frame(width: 72, height: 28)
                        .accessibilityHidden(true)
                }
                if let badge = line.badge { RecapBadgeView(badge: badge, trend: line.badgeTrend ?? .stable) }
            }
        }
        .padding(.appCardInsetH)
        .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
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
    let badge: RecapBadge
    let trend: RecapTrend

    private var isNew: Bool { badge == .new }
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
        Text(RecapFormat.badge(badge))
            .font(.appCaption.weight(.bold))
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(fill))
            .overlay(Capsule().stroke(isNew ? Color.forge : .clear, lineWidth: 1.5))
            .accessibilityLabel(RecapFormat.badgeAccessibility(badge))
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

private extension SessionRecap {
    static var preview: SessionRecap {
        func s(_ w: Double, _ r: Int, _ rir: Int? = 2) -> RecapSet { RecapSet(weight: w, reps: r, rir: rir) }
        func h(_ d: String, _ sets: [RecapSet]) -> RecapHistoryEntry { RecapHistoryEntry(date: d, sets: sets) }
        let exercises = [
            // Record de charge, en hausse
            RecapExerciseInput(name: "Bench Press", tracking: "reps", isBonus: false,
                               todaySets: [s(205, 5), s(195, 8), s(195, 6)],
                               history: [h("2026-11-22", [s(195, 8), s(195, 7), s(195, 6)]),
                                         h("2026-11-15", [s(190, 8), s(190, 8)]),
                                         h("2026-11-08", [s(200, 3)])], primaryMuscle: "Pectoraux", zone: .chest),
            // Record de reps
            RecapExerciseInput(name: "Overhead Press", tracking: "reps", isBonus: false,
                               todaySets: [s(115, 10), s(115, 8)],
                               history: [h("2026-11-22", [s(115, 8), s(115, 8)]),
                                         h("2026-11-15", [s(115, 7)])], primaryMuscle: "Épaules", zone: .shoulders),
            // Stable
            RecapExerciseInput(name: "Dips", tracking: "reps", isBonus: false,
                               todaySets: [s(0, 12), s(0, 10)],
                               history: [h("2026-11-22", [s(0, 12), s(0, 10)])], primaryMuscle: "Triceps", zone: .triceps),
            // En baisse
            RecapExerciseInput(name: "Incline DB Press", tracking: "reps", isBonus: false,
                               todaySets: [s(60, 10), s(60, 9)],
                               history: [h("2026-11-22", [s(65, 10), s(65, 9)])], primaryMuscle: "Pectoraux", zone: .chest),
            // Nouveau (bonus)
            RecapExerciseInput(name: "Cable Fly", tracking: "reps", isBonus: true,
                               todaySets: [s(30, 15), s(30, 12)], history: [], primaryMuscle: "Pectoraux", zone: .chest)
        ]
        // Durée inconnue → case masquée dans la grille.
        return SessionRecapBuilder.build(SessionRecapInput(
            sessionName: "Push A", date: "2026-11-29",
            programExercises: ["Bench Press", "Overhead Press", "Dips", "Incline DB Press"],
            exercises: exercises, durationMin: nil, sessionRPE: nil,
            pastSessionMeta: ["2026-11-22": RecapSessionMeta(durationMin: 58, rpe: nil)]))
    }
}

#Preview("Récap · Verdict") {
    NavigationStack { RecapVerdictPage(recap: .preview, close: {}, haptics: false) }
}

#Preview("Récap · Ce que tu as fait") {
    NavigationStack { RecapDetailPage(recap: .preview) }
}
