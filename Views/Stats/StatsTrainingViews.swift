import SwiftUI
import Charts

// MARK: - ACWR Card
struct ACWRCardView: View {
    let data: ACWRData

    private var formattedRatio: String {
        String(format: "%.2f", locale: Locale(identifier: "fr_CA"), data.ratio)
    }

    private var zoneColor: Color {
        switch data.zone.code {
        case "optimal":  return .appSuccess
        case "caution":  return .appWarning
        case "danger":   return .appDanger   // sang — toujours rouge, même en surgical
        case "under":    return .appTextSecondary
        default:         return .appTextMuted
        }
    }

    private var hasIncompleteHistory: Bool { data.daysOfData < 28 }
    private var factualZoneLabel: String {
        switch data.zone.code {
        case "under": return "Sous la plage 0,8–1,3"
        case "optimal": return "Dans la plage 0,8–1,3"
        case "caution": return "Au-dessus de la plage 0,8–1,3"
        case "danger": return "Au-dessus du seuil 1,5"
        default: return "Données insuffisantes"
        }
    }

    private var relativeLoadText: String {
        guard data.chronicLoad > 0 else { return "" }
        let pct = Int(round((data.ratio - 1.0) * 100))
        if pct == 0 {
            return "Charge récente au niveau de la référence 28 j"
        }
        let direction = pct > 0 ? "au-dessus de" : "sous"
        return "Charge récente : \(abs(pct)) % \(direction) la référence 28 j"
    }

    private var accessibilityZoneLabel: String {
        switch data.zone.code {
        case "under": return "Sous la plage de référence de 0,8 à 1,3."
        case "optimal": return "Dans la plage de référence de 0,8 à 1,3."
        case "caution": return "Au-dessus de la plage de référence de 0,8 à 1,3."
        case "danger": return "Au-dessus du seuil de 1,5."
        default: return ""
        }
    }

    private var accessibilitySummary: String {
        if hasIncompleteHistory {
            return "Charge interne. Historique de charge en construction. \(data.daysOfData) jours sur les 28 requis."
        }

        var parts = [
            "Charge interne.",
            "Ratio charge récente sur référence 28 jours : \(formattedRatio).",
            accessibilityZoneLabel
        ]
        if !relativeLoadText.isEmpty {
            parts.append("\(relativeLoadText).")
        }
        if data.trend.count > 1 {
            let current = data.trend.last.map { formattedRatio($0.ratio) } ?? formattedRatio
            parts.append("Tendance sur huit semaines. Valeur actuelle \(current).")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func formattedRatio(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "fr_CA"), value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("RATIO CHARGE RÉCENTE / RÉFÉRENCE")
                        .font(.appMicro).tracking(2).foregroundColor(.appTextMuted)
                }
                Spacer()
                StatsGlossaryButton(entry: .acwr)
            }

            if hasIncompleteHistory {
                // Pas assez d'historique — ne pas afficher le ratio
                VStack(alignment: .leading, spacing: 8) {
                    Text("Historique en construction")
                        .font(.system(size: 22, weight: .bold)).foregroundColor(.appTextMuted)
                    Text("\(data.daysOfData) / 28 jours depuis la première charge enregistrée")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                    ProgressView(value: Double(data.daysOfData), total: 28)
                        .tint(.appTextMuted).frame(maxWidth: 160)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    StatsReadout(value: formattedRatio, label: "Ratio 7 j / 28 j") {
                        Text(formattedRatio)
                            .font(.system(size: 42, weight: .black))
                            .foregroundColor(.appTextPrimary)
                    }
                    Text(factualZoneLabel)
                        .font(.appCaption.weight(.bold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(zoneColor.opacity(0.2))
                        .foregroundColor(zoneColor)
                        .clipShape(Capsule())

                    if !relativeLoadText.isEmpty {
                        Text(relativeLoadText)
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextSecondary)
                    }
                }
            }

            // Sparkline — seulement si données suffisantes
            if !hasIncompleteHistory, data.trend.count > 1 {
                ACWRSparkline(trend: data.trend)
            }
        }
        .padding(16).glassCard(windowTitle: "Ratio charge récente / référence")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }
}

private struct ACWRSparkline: View {
    let trend: [ACWRWeek]

    private let thresholds: [(Double, Color)] = [
        (1.5, Color.appDanger), (1.3, Color.appWarning), (0.8, Color.appTextMuted)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("ÉVOLUTION DU RATIO")
                    .font(.appMicro.weight(.bold)).tracking(1).foregroundColor(.appTextMuted)
                Spacer()
                Text("8 SEMAINES")
                    .font(.appMicro.weight(.semibold)).foregroundColor(.appTextSecondary)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Plage de référence : 0,8–1,3")
                    .font(.appMicro).foregroundColor(.appTextSecondary)
                Spacer()
                if let currentRatio = trend.last?.ratio {
                    Text("Actuel · \(formattedRatio(currentRatio))")
                        .font(.appMicro.weight(.semibold)).foregroundColor(.appTextPrimary)
                }
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let ratios = trend.map(\.ratio)
                let maxVal = max((ratios.max() ?? 1.6), 1.6)
                let step = w / CGFloat(trend.count - 1)

                ZStack(alignment: .topLeading) {
                    // Reference zone band (0.8–1.3)
                    let bandTop  = h * (1 - CGFloat(1.3 / maxVal))
                    let bandBot  = h * (1 - CGFloat(0.8 / maxVal))
                    Rectangle()
                        .fill(Color.appTextMuted.opacity(0.07))
                        .frame(width: w, height: max(0, bandBot - bandTop))
                        .offset(x: 0, y: bandTop)

                    // Threshold lines
                    ForEach(thresholds, id: \.0) { level, color in
                        let y = h * (1 - CGFloat(level / maxVal))
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y)) }
                            .stroke(color.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }

                    // Ratio line
                    if trend.count > 1 {
                        Path { path in
                            for (i, week) in trend.enumerated() {
                                let x = CGFloat(i) * step
                                let y = week.ratio > 0
                                    ? h * (1 - CGFloat(week.ratio / maxVal))
                                    : h
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else if week.ratio > 0 { path.addLine(to: CGPoint(x: x, y: y)) }
                                else { path.move(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(AppTheme.shared.identity.oscilloscope?.trace ?? Color.appOnSurface.opacity(0.8),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        // Dots coloured by zone
                        ForEach(Array(trend.enumerated()), id: \.0) { i, week in
                            if week.ratio > 0 {
                                let x = CGFloat(i) * step
                                let y = h * (1 - CGFloat(week.ratio / maxVal))
                                let dot = dotColor(week.ratio)
                                let size: CGFloat = i == trend.count - 1 ? 8 : 5
                                Circle().fill(dot).frame(width: size, height: size).position(x: x, y: y)
                            }
                        }
                    }
                }
            }
            .frame(height: 70)
            .oscilloscopeBackground()

            // Relative labels only: the endpoint does not expose bucket dates.
            HStack {
                Text(relativeLabel(at: 0)).font(statsAxisFont(.appMicro)).foregroundColor(.appTextMuted)
                Spacer()
                if trend.count > 2 {
                    Text(relativeLabel(at: trend.count / 2)).font(statsAxisFont(.appMicro)).foregroundColor(.appTextMuted)
                    Spacer()
                }
                Text("Aujourd’hui").font(statsAxisFont(.appMicro)).foregroundColor(.appTextMuted)
            }
        }
    }

    private func formattedRatio(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "fr_CA"), value)
    }

    private func relativeLabel(at index: Int) -> String {
        let weeksAgo = max(trend.count - 1 - index, 0)
        return weeksAgo == 1 ? "−1 sem." : "−\(weeksAgo) sem."
    }

    private func dotColor(_ ratio: Double) -> Color {
        if ratio == 0   { return .appTextMuted }
        if ratio < 0.8  { return .appTextSecondary }
        if ratio <= 1.3 { return Color.appSuccess }
        if ratio <= 1.5 { return Color.appWarning }
        return .appDanger
    }
}

// MARK: - Heatmap (muscu=orange, HIIT=blue, both=purple)
// Heatmap enrichie : hero streak hebdo + jauge semaine courante + 90 jours
// avec encadrement des semaines réussies. Présence = workout OR HIIT OR cardio
// (parité avec la définition serveur du streak). Aucun calcul de streak
// côté iOS : weekly_streak_current / best / weeks[] lus depuis streakData.
struct SessionHeatmapView: View {
    let sessions: [String: SessionEntry]
    var hiitDates: Set<String> = []
    var cardioDates: Set<String> = []
    let streakData: StreakResponse?
    private let days = 90

    enum CellType: Equatable { case none, muscu, other, both }

    private static let isoCal: Calendar = {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: "America/Montreal") ?? .current
        return cal
    }()

    private var successfulWeekMondays: Set<String> {
        Set(streakData?.weeks.compactMap { $0.success == true ? $0.weekStart : nil } ?? [])
    }

    private func mondayKey(for date: Date) -> String {
        var comps = Self.isoCal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        comps.weekday = 2
        let m = Self.isoCal.date(from: comps) ?? date
        return DateFormatter.isoDate.string(from: m)
    }

    private struct Cell: Identifiable {
        let date: String
        let type: CellType
        let weekMonday: String
        let isFuture: Bool
        var id: String { date }
    }

    /// Ordre : semaine la plus ancienne d'abord, puis Lun→Dim à l'intérieur.
    /// Consommé par cellsByWeek qui regroupe en 13 bundles de 7 ; rendu par
    /// un HStack de 13 VStack (une colonne = une semaine) pour permettre
    /// l'encadrement vertical compact des semaines réussies via .overlay.
    private var cells: [Cell] {
        let today = Date()
        let todayKey = DateFormatter.isoDate.string(from: today)
        var comps = Self.isoCal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
        comps.weekday = 2  // Monday
        guard let currentMonday = Self.isoCal.date(from: comps),
              let oldestMonday = Self.isoCal.date(byAdding: .day, value: -12 * 7, to: currentMonday)
        else { return [] }

        var out: [Cell] = []
        for weekIdx in 0..<13 {
            guard let weekMondayDate = Self.isoCal.date(byAdding: .day, value: weekIdx * 7, to: oldestMonday)
            else { continue }
            let mondayStr = DateFormatter.isoDate.string(from: weekMondayDate)
            for dayIdx in 0..<7 {
                guard let dayDate = Self.isoCal.date(byAdding: .day, value: dayIdx, to: weekMondayDate)
                else { continue }
                let dayKey = DateFormatter.isoDate.string(from: dayDate)
                let isFuture = dayKey > todayKey
                let hasMuscu = sessions[dayKey] != nil
                let hasOther = hiitDates.contains(dayKey) || cardioDates.contains(dayKey)
                let type: CellType = isFuture ? .none
                                   : hasMuscu && hasOther ? .both
                                   : hasMuscu ? .muscu
                                   : hasOther ? .other
                                   : .none
                out.append(Cell(date: dayKey, type: type, weekMonday: mondayStr, isFuture: isFuture))
            }
        }
        return out
    }

    private func cellColor(_ t: CellType) -> Color {
        switch t {
        case .none:  return Color.appSurfaceInset
        case .muscu: return Color.forge
        case .other: return Color.appTextSecondary
        case .both:  return Color.appTextSecondary.opacity(0.5)
        }
    }

    /// Groupe les 91 cells en 13 bundles de 7, dans l'ordre chronologique.
    /// LazyVGrid n'est pas utilisé : HStack(VStack) donne un contrôle direct
    /// sur l'encadrement d'une semaine entière via .overlay sur la VStack.
    private var cellsByWeek: [(monday: String, cells: [Cell])] {
        let groups = Dictionary(grouping: cells) { $0.weekMonday }
        return groups.keys.sorted().map { monday in
            (monday, (groups[monday] ?? []).sorted { $0.date < $1.date })
        }
    }

    @ViewBuilder
    private func cellView(_ cell: Cell) -> some View {
        ZStack {
            if cell.isFuture {
                // Jour futur de la semaine en cours : contour seul, pas de
                // fill — visuellement distinct d'un jour inactif passé.
                RoundedRectangle(cornerRadius: 2)
                    .stroke(Color.appSurfaceInset, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 2).fill(cellColor(cell.type))
                if cell.type == .both {
                    Circle().fill(Color.appTextPrimary).frame(width: 4, height: 4)
                }
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private var oldestDateLabel: String {
        guard let rawDate = cells.first?.date,
              let date = DateFormatter.isoDate.date(from: rawDate) else {
            return cells.first?.date ?? ""
        }
        return DateFormatter.shortDateFRCA.string(from: date)
    }

    private var weeklyCurrent: Int { streakData?.weeklyStreakCurrent ?? 0 }
    private var weeklyBest:    Int { streakData?.weeklyStreakBest ?? 0 }
    private var daysActive:    Int { streakData?.currentWeek.daysActive ?? 0 }
    private var weeklyTarget:  Int { streakData?.weeklyTarget ?? 0 }

    private var accessibilitySummary: String {
        let streak = weeklyCurrent == 1 ? "1 semaine consécutive" : "\(weeklyCurrent) semaines consécutives"
        let progress = weeklyTarget > 0 ? " Cette semaine : \(daysActive) jours actifs sur \(weeklyTarget)." : ""
        return "\(streak). Record : \(weeklyBest).\(progress) Calendrier d'activité 13 semaines."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("RÉGULARITÉ")
                    .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                Spacer()
                Text("13 SEMAINES")
                    .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(weeklyCurrent)")
                        .themeTitle(size: 42).font(.appHero).foregroundColor(.appTextPrimary)
                        .lineLimit(1)
                    Text(weeklyCurrent == 1 ? "SEMAINE D'AFFILÉE" : "SEMAINES D'AFFILÉE")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextSecondary)
                }
                if weeklyBest > 0 {
                    Text("Record : \(weeklyBest) \(weeklyBest == 1 ? "semaine" : "semaines")")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }

            if weeklyTarget > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Cette semaine")
                            .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
                        Spacer()
                        Text("\(daysActive) / \(weeklyTarget) jours")
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(daysActive >= weeklyTarget ? .statusGreen : .appTextPrimary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.appSurfaceInset).frame(height: 4)
                            let pct = min(Double(daysActive) / Double(weeklyTarget), 1.0)
                            Capsule()
                                .fill(daysActive >= weeklyTarget ? Color.statusGreen : Color.forge)
                                .frame(width: max(4, geo.size.width * pct), height: 4)
                        }
                    }
                    .frame(height: 4)
                }
            }

            Text("\(oldestDateLabel) → Aujourd'hui")
                .font(.appMicro).foregroundColor(.appTextMuted)

            let successful = successfulWeekMondays
            // 13 colonnes (une par entrée weeks[], de la plus ancienne à la plus
            // récente) × 7 lignes Lun→Dim. Semaine réussie = overlay stroke sur
            // la VStack entière → encadrement vertical compact de la colonne.
            HStack(alignment: .top, spacing: 3) {
                ForEach(cellsByWeek, id: \.monday) { week in
                    VStack(spacing: 3) {
                        ForEach(week.cells) { cell in
                            cellView(cell)
                        }
                    }
                    .overlay(
                        Group {
                            if successful.contains(week.monday) {
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.forge, lineWidth: 1.2)
                                    .padding(-2)
                            }
                        }
                    )
                }
            }

            HStack(spacing: 12) {
                legend(type: .muscu, label: "Muscu")
                legend(type: .other, label: "HIIT / cardio")
                legend(type: .both, label: "Les deux")
            }
            if weeklyTarget > 0 {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(Color.forge, lineWidth: 1.2)
                        .frame(width: 10, height: 10)
                    Text("Semaine réussie (≥ \(weeklyTarget) jours actifs)")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }
        }
        .padding(16).glassCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func legend(type: CellType, label: String) -> some View {
        HStack(spacing: 4) {
            ZStack {
                Circle().fill(cellColor(type)).frame(width: 8, height: 8)
                if type == .both {
                    Circle().fill(Color.appTextPrimary).frame(width: 3, height: 3)
                }
            }
            Text(label).font(.appCaption).foregroundColor(.appTextSecondary)
        }
    }
}

// MARK: - Badges View
// MARK: - Week Comparison Card
// PersonalRecordsView supprimée — remplacée par StatsPRTimelineView
// (composant partagé Vue d'ensemble + Force, StatsComponents.swift).

// MARK: - Simple Bar Chart
struct SimpleBarChart: View {
    let title: String
    let data: [(String, Double)]
    let color: Color
    let unit: String

    var maxVal: Double { data.map(\.1).max() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(Color.appTextSecondary)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(data.enumerated()), id: \.0) { i, item in
                        let pct = maxVal > 0 ? item.1 / maxVal : 0
                        let isLast = i == data.count - 1
                        VStack(spacing: 0) {
                            Spacer()
                            RoundedRectangle(cornerRadius: 3) // shape inline
                                .fill(isLast ? color : color.opacity(0.4))
                                .frame(height: max(CGFloat(pct) * 60, 2))
                        }
                        .frame(maxWidth: .infinity, maxHeight: 60)
                    }
                }
                .frame(height: 60)

                // Show label for first and last
                HStack {
                    Text(data.first?.0 ?? "")
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    Spacer()
                    if let last = data.last, last.1 > 0 {
                        Text(formatVal(last.1))
                            .font(.appMicro.weight(.bold)).foregroundColor(color)
                    }
                }
            }
        }
        .padding(12).glassCard()
        .frame(maxWidth: .infinity)
    }

    private func formatVal(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.0fK", v / 1000) }
        return String(format: "%.0f", v)
    }
}

// MARK: - Top 5 Volume
// MARK: - HIIT Stats
// MARK: - RPE Chart
struct RPEChartView: View {
    let data: [(String, Double)]
    var maxY: Double { 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ÉVOLUTION RPE")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)

            GeometryReader { geo in
                ZStack {
                    ForEach([5.0, 7.0, 10.0], id: \.self) { level in
                        let y = geo.size.height * (1 - level / maxY)
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y)) }
                            .stroke(Color.appSurfaceInset, lineWidth: 1)
                        Text("\(Int(level))")
                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                            .position(x: 12, y: y)
                    }
                    if data.count > 1 {
                        let step = geo.size.width / CGFloat(data.count - 1)
                        Path { path in
                            for (i, (_, rpe)) in data.enumerated() {
                                let x = CGFloat(i) * step
                                let y = geo.size.height * (1 - rpe / maxY)
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(Color.forge, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        ForEach(Array(data.enumerated()), id: \.0) { i, entry in
                            let x = CGFloat(i) * step
                            let y = geo.size.height * (1 - entry.1 / maxY)
                            Circle().fill(rpeColor(entry.1)).frame(width: 6, height: 6).position(x: x, y: y)
                        }
                    }
                }
            }
            .frame(height: 80)

            if let last = data.last {
                HStack {
                    Text("Dernière:").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Text("RPE \(last.1, specifier: "%.1f")")
                        .font(.appCaption.weight(.bold)).foregroundColor(rpeColor(last.1))
                }
            }
        }
        .padding(16).background(Color.appCard).cornerRadius(14)
    }

    private func rpeColor(_ rpe: Double) -> Color { RPEHelper.color(for: rpe) }
}

// MARK: - KPI Card
struct KPICard: View {
    let value: String
    let label: String
    let color: Color
    var subtitle: String? = nil

    private var isNull: Bool { value == "—" }

    var body: some View {
        // readouts .lcd (Lecteur) : afficheur LCD (libellé pixel, chiffre du thème) ; sinon carte d'origine.
        if ThemeLCD.isOn {
            VStack(alignment: .leading, spacing: 4) {
                StatsReadout(value: value, label: label, valueColor: isNull ? Color.appTextSecondary : color, size: 22) {
                    EmptyView()
                }
                if let sub = subtitle {
                    Text(sub).font(.appMicro).foregroundColor(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            standardBody
        }
    }

    private var standardBody: some View {
        VStack(spacing: 8) {
            Text(value)
                .font(.system(size: 22, weight: .black))
                .foregroundColor(isNull ? Color.appTextSecondary : color)
                .contentTransition(.numericText()).minimumScaleFactor(0.6).lineLimit(1)
            Text(label)
                .font(.appMicro.weight(.semibold)).tracking(1.3)
                .foregroundColor(Color.appTextSecondary)
                .textCase(.uppercase).lineLimit(1)
            if let sub = subtitle {
                Text(sub)
                    .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassCard()
    }
}

/// Force › Tous les exercices : recherche + une ligne par exercice. Toucher = historique de l'exercice.
struct StatsAllExercisesSection: View {
    @Binding var searchText: String
    let exercises: [(String, WeightData)]
    let onSelect: (String) -> Void

    /// Lecteur (listStyle .playlist) : exercices numérotés dans une seule fenêtre « Tous les exercices ».
    private var asPlaylist: Bool {
        if case .playlist = AppTheme.shared.identity.listStyle { return !exercises.isEmpty }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !asPlaylist {
                    Text("TOUS LES EXERCICES")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                }
                Spacer()
                StatsGlossaryButton(entry: .e1rm)
            }
            .padding(.horizontal, 16)
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(Color.appTextSecondary)
                TextField("Rechercher un exercice...", text: $searchText)
                    .foregroundColor(.appTextPrimary).tint(Color.forge)
            }
            .padding(12)
            .background(Color.appCard).cornerRadius(8)
            .padding(.horizontal, 16)

            if asPlaylist {
                VStack(spacing: 0) {
                    ForEach(Array(exercises.enumerated()), id: \.element.0) { index, item in
                        ExerciseStatRow(name: item.0, data: item.1, trackNumber: index + 1)
                            .onTapGesture { onSelect(item.0) }
                        if index < exercises.count - 1 { Divider().overlay(Color.appSeparator) }
                    }
                }
                .padding(.horizontal, 8)
                .glassCard(windowTitle: "Tous les exercices")
                .padding(.horizontal, 16)
            } else {
                ForEach(exercises, id: \.0) { name, data in
                    ExerciseStatRow(name: name, data: data)
                        .padding(.horizontal, 16)
                        .onTapGesture { onSelect(name) }
                }
            }
        }
    }
}

// MARK: - Exercise Stat Row (Stage C — sparkline 8 sem + delta 30j)
// Sparkline sur oneRM stocké (strength) ou max reps du jour (bodyweight).
// Fenêtre réelle affichée via "sur N sem" quand weights.history (limit_per=20)
// ne couvre pas 8 sem pour les exos à haute fréquence. Formatage UnitSettings.
struct ExerciseStatRow: View {
    let name: String
    let data: WeightData
    /// Piste d'une playlist (Lecteur) : nom numéroté, ligne sans carte propre (la fenêtre englobante la porte).
    var trackNumber: Int? = nil
    @ObservedObject private var units = UnitSettings.shared

    private var isBodyweight: Bool { (data.currentWeight ?? 0) == 0 }

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    /// Points filtrés dans la fenêtre 8 sem, triés chronologiquement.
    /// Valeur = oneRM pour strength, max reps du jour pour bodyweight.
    private var windowed: [Point] {
        guard let history = data.history,
              let cutoff = Calendar.mtl.date(byAdding: .day, value: -8 * 7, to: DisplayClock.now)
        else { return [] }
        return history.compactMap { entry -> Point? in
            guard let dateStr = entry.date,
                  let date = DateFormatter.isoDate.date(from: dateStr),
                  date >= cutoff else { return nil }
            let v: Double? = isBodyweight ? Double(maxReps(entry)) : entry.oneRM
            guard let value = v, value > 0 else { return nil }
            return Point(date: date, value: value)
        }
        .sorted { $0.date < $1.date }
    }

    /// Couverture réelle en semaines (ceil). nil si pas de point.
    private var coverageWeeks: Int? {
        guard let oldest = windowed.first else { return nil }
        let days = Calendar.mtl.dateComponents([.day], from: oldest.date, to: DisplayClock.now).day ?? 0
        return max(1, Int(ceil(Double(days) / 7.0)))
    }

    /// Delta % entre le dernier point et un point proche de 30 jours (± 14 j).
    /// nil si fenêtre insuffisante ou pas de point ancien pour comparer.
    private var deltaPct: Double? {
        let pts = windowed
        guard pts.count >= 2, let recent = pts.last,
              let target = Calendar.mtl.date(byAdding: .day, value: -30, to: DisplayClock.now)
        else { return nil }
        let within = pts.filter { abs($0.date.timeIntervalSince(target)) <= 14 * 86400 }
        guard let old = within.min(by: {
            abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target))
        }), old.value > 0, old.date < recent.date else { return nil }
        return (recent.value - old.value) / old.value * 100
    }

    private func maxReps(_ entry: WeightHistoryEntry) -> Int {
        if let sets = entry.sets, !sets.isEmpty {
            return sets.compactMap { Int($0.reps.trimmingCharacters(in: .whitespaces)) }.max() ?? 0
        }
        if let repsStr = entry.reps {
            return repsStr.split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                .max() ?? 0
        }
        return 0
    }

    private func deltaColor(_ pct: Double) -> Color {
        if pct >= 0.5  { return .statusGreen }
        if pct <= -0.5 { return .forge }
        return .appTextSecondary
    }

    /// "10,10,10,10" → "4 × 10 reps" si toutes identiques, sinon "10, 10, 8 reps".
    /// nil si lastReps vide ou non parsable.
    private var compactRepsLabel: String? {
        guard let reps = data.lastReps, !reps.isEmpty else { return nil }
        let parts = reps.split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty else { return nil }
        if parts.count > 1, Set(parts).count == 1 {
            return "\(parts.count) × \(parts[0]) reps"
        }
        return parts.map(String.init).joined(separator: ", ") + " reps"
    }

    /// Ancienneté du dernier point utile de la fenêtre 8 sem.
    /// Granularité : aujourd'hui / hier / il y a N j / il y a N sem / il y a N mois.
    private var ageLabel: String? {
        guard let last = windowed.last?.date else { return nil }
        let days = Calendar.mtl.dateComponents([.day], from: last, to: DisplayClock.now).day ?? 0
        switch days {
        case ..<1: return "aujourd'hui"
        case 1: return "hier"
        case 2..<7: return "il y a \(days) j"
        case 7..<28:
            let weeks = Int(ceil(Double(days) / 7.0))
            return weeks == 1 ? "il y a 1 sem" : "il y a \(weeks) sem"
        default:
            let months = Int(round(Double(days) / 30.0))
            return months <= 1 ? "il y a 1 mois" : "il y a \(months) mois"
        }
    }

    private var subLabel: String? {
        let parts = [compactRepsLabel, ageLabel].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(trackNumber.map { "\($0). \(name)" } ?? name).font(.appBody.weight(.semibold))
                    .foregroundColor(.appTextPrimary).lineLimitUnlessAccessibility(1)
                if let sub = subLabel {
                    Text(sub).font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }
            Spacer(minLength: 4)
            if windowed.count >= 2 { sparkline.frame(width: 70, height: 22) }
            VStack(alignment: .trailing, spacing: 2) {
                headlineValue
                if let delta = deltaPct {
                    let sign = delta >= 0 ? "+" : ""
                    Text("\(sign)\(Int(delta.rounded())) %")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(deltaColor(delta))
                        .monospacedDigit()
                    Text("vs il y a 1 mois")
                        .font(.appMicro).foregroundColor(.appTextMuted)
                }
            }
            Image(systemName: "chevron.right").font(.appCaption).foregroundColor(Color.appTextSecondary)
        }
        .modifier(TrackOrCard(isTrack: trackNumber != nil))
    }

    private struct TrackOrCard: ViewModifier {
        let isTrack: Bool
        func body(content: Content) -> some View {
            if isTrack {
                content.padding(.vertical, 10).padding(.horizontal, 6).contentShape(Rectangle())
            } else {
                content.padding(14).glassCard()
            }
        }
    }

    @ViewBuilder private var headlineValue: some View {
        if isBodyweight {
            if let last = windowed.last {
                Text("\(Int(last.value)) reps")
                    .font(.appHeadline.weight(.black))
                    .foregroundColor(Color.forge).monospacedDigit()
            } else {
                Text("pas de reps").font(.appCaption).foregroundColor(.appTextSecondary)
            }
        } else if let w = data.currentWeight, w > 0 {
            Text(units.format(w, decimals: 0))
                .font(.appHeadline.weight(.black))
                .foregroundColor(Color.forge).monospacedDigit()
        } else {
            Text("pas de poids").font(.appCaption).foregroundColor(.appTextSecondary)
        }
    }

    private var sparkline: some View {
        let color = deltaPct.map(deltaColor) ?? .appTextSecondary
        return Chart(windowed) { p in
            LineMark(x: .value("Date", p.date), y: .value("v", p.value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.6))
                .interpolationMethod(.monotone)
            PointMark(x: .value("Date", p.date), y: .value("v", p.value))
                .foregroundStyle(color)
                .symbolSize(4)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .oscilloscopePlot()
    }
}

// MARK: - Exercise Detail
struct ExerciseWrapper: Identifiable { var id: String { name }; let name: String }

struct ExerciseDetailView: View {
    let name: String
    let data: WeightData?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var units = UnitSettings.shared
    @State private var isShowingAllHistory = false
    private let compactHistoryLimit = 10

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(spacing: 4) {
                            if let w = data?.currentWeight {
                                Text(units.format(w))
                                    .font(.system(size: 42, weight: .black)).foregroundColor(Color.forge)
                            }
                            if let reps = data?.lastReps {
                                Text("Dernières reps: \(reps)").font(.appBody).foregroundColor(Color.appTextSecondary)
                            }
                        }
                        .padding()

                        if let history = data?.history, !history.isEmpty {
                            StrengthCurveChart(exerciseName: name, history: history)
                                .padding(.horizontal, 16)
                        }

                        if let history = data?.history, !history.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text("HISTORIQUE")
                                        .font(.appMicro.weight(.bold))
                                        .tracking(2)
                                        .foregroundColor(.appTextMuted)
                                    Spacer()
                                    Text("180 JOURS")
                                        .font(.appCaption.weight(.semibold))
                                        .foregroundColor(.appTextSecondary)
                                }

                                ForEach(visibleHistory(history), id: \.date) { entry in
                                    historyRow(entry)
                                    Divider().background(Color.appSeparator)
                                }

                                if history.count > compactHistoryLimit {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            isShowingAllHistory.toggle()
                                        }
                                    } label: {
                                        HStack {
                                            Text(historyExpansionLabel(totalCount: history.count))
                                                .font(.appCaption.weight(.semibold))
                                                .foregroundColor(.appTextSecondary)
                                            Spacer()
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(
                                        isShowingAllHistory
                                            ? "Réduire l’historique aux 10 séances les plus récentes"
                                            : "Afficher \(history.count - compactHistoryLimit) séance\(history.count - compactHistoryLimit == 1 ? "" : "s") supplémentaire\(history.count - compactHistoryLimit == 1 ? "" : "s")"
                                    )
                                }
                            }
                            .padding(16).background(Color.appCard).cornerRadius(14)
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .themeNavigationTitle(name).navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let w = data?.currentWeight, let reps = data?.lastReps {
                        let oneRMStr = data?.history?.first?.oneRM.map { String(format: "→ 1RM estimé %.1f\(units.label)", $0) } ?? ""
                        ShareLink(item: "🏆 Record personnel — TrainingOS\n\(name) : \(units.format(w)) × \(reps) \(oneRMStr)") {
                            Image(systemName: "square.and.arrow.up").foregroundColor(Color.forge)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") { dismiss() }.foregroundColor(Color.forge)
                }
            }
        }
    }

    private func visibleHistory(_ history: [WeightHistoryEntry]) -> ArraySlice<WeightHistoryEntry> {
        isShowingAllHistory ? history[...] : history.prefix(compactHistoryLimit)
    }

    private func historyExpansionLabel(totalCount: Int) -> String {
        if isShowingAllHistory { return "Réduire la liste" }
        let remaining = totalCount - compactHistoryLimit
        return remaining == 1 ? "Voir 1 autre séance" : "Voir les \(remaining) autres séances"
    }

    private func formattedHistoryDate(_ rawDate: String?) -> String {
        guard let rawDate, let date = DateFormatter.isoDate.date(from: rawDate) else {
            return rawDate ?? "Date indisponible"
        }
        let calendar = Calendar.mtl
        if calendar.isDateInToday(date) { return "Aujourd’hui" }
        if calendar.isDateInYesterday(date) { return "Hier" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            return DateFormatter.shortDateFRCA.string(from: date)
        }
        return DateFormatter.longDateFR.string(from: date)
    }

    private func usableSets(for entry: WeightHistoryEntry) -> [WeightHistoryEntry.SetEntry] {
        (entry.sets ?? []).filter { !$0.reps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func formattedWeight(_ weight: Double) -> String {
        "\(units.inputStr(weight)) \(units.label)"
    }

    private func primaryWeightLabel(for entry: WeightHistoryEntry) -> String? {
        let sets = usableSets(for: entry)
        if !sets.isEmpty {
            let weights = Set(sets.map(\.weight))
            guard weights.count == 1, let weight = weights.first, weight > 0 else { return nil }
            return formattedWeight(weight)
        }
        guard let weight = entry.weight, weight > 0 else { return nil }
        return formattedWeight(weight)
    }

    private func sessionDetailLabel(for entry: WeightHistoryEntry) -> String? {
        let sets = usableSets(for: entry)
        if !sets.isEmpty {
            if Set(sets.map(\.weight)).count == 1 {
                return formattedRepetitionSequence(sets.map(\.reps))
            }
            return sets.map { set in
                set.weight > 0
                    ? "\(formattedWeight(set.weight)) × \(set.reps)"
                    : set.reps
            }.joined(separator: " · ")
        }
        guard let reps = entry.reps?.trimmingCharacters(in: .whitespacesAndNewlines), !reps.isEmpty else {
            return nil
        }
        let values = reps.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !values.isEmpty, values.allSatisfy({ Double($0) != nil }) else { return reps }
        return formattedRepetitionSequence(values)
    }

    private func formattedRepetitionSequence(_ values: [String]) -> String {
        guard values.allSatisfy({ Double($0) != nil }) else {
            return values.joined(separator: " · ")
        }
        let suffix = values.count == 1 && Double(values[0]) == 1 ? "rep" : "reps"
        return values.joined(separator: " · ") + " \(suffix)"
    }

    private func accessibilityWeight(_ weight: Double) -> String {
        "\(units.inputStr(weight)) \(units.isKg ? "kilogrammes" : "livres")"
    }

    private func joinedForSpeech(_ values: [String]) -> String {
        guard let last = values.last else { return "" }
        if values.count == 1 { return last }
        return values.dropLast().joined(separator: ", ") + " et " + last
    }

    private func historyAccessibilityLabel(for entry: WeightHistoryEntry) -> String {
        var parts = [formattedHistoryDate(entry.date)]
        let sets = usableSets(for: entry)

        if !sets.isEmpty {
            let weights = Set(sets.map(\.weight))
            if weights.count == 1, let weight = weights.first, weight > 0 {
                parts.append("Charge \(accessibilityWeight(weight))")
                let reps = sets.map(\.reps)
                let suffix = reps.allSatisfy({ Double($0) != nil }) ? " répétitions" : ""
                parts.append("\(sets.count == 1 ? "Une série" : "\(sets.count) séries") : \(joinedForSpeech(reps))\(suffix)")
            } else {
                let descriptions = sets.map { set in
                    let suffix = Double(set.reps) != nil ? " répétitions" : ""
                    return set.weight > 0
                        ? "\(accessibilityWeight(set.weight)) pour \(set.reps)\(suffix)"
                        : "\(set.reps)\(suffix)"
                }
                parts.append("\(sets.count == 1 ? "Une série" : "\(sets.count) séries") : \(joinedForSpeech(descriptions))")
            }
        } else {
            if let weight = entry.weight, weight > 0 {
                parts.append("Charge \(accessibilityWeight(weight))")
            }
            if let reps = entry.reps?.trimmingCharacters(in: .whitespacesAndNewlines), !reps.isEmpty {
                let values = reps.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let suffix = values.allSatisfy({ Double($0) != nil }) ? " répétitions" : ""
                parts.append("Séries : \(joinedForSpeech(values))\(suffix)")
            }
        }

        if let note = entry.note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: ". ") + "."
    }

    private func historyRow(_ entry: WeightHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(formattedHistoryDate(entry.date))
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
                Spacer()
                if let weight = primaryWeightLabel(for: entry) {
                    Text(weight)
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                }
            }

            if let detail = sessionDetailLabel(for: entry) {
                Text(detail)
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note = entry.note, !note.isEmpty {
                Text(note)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(note.hasPrefix("+") ? .appSuccess : .appWarning)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(historyAccessibilityLabel(for: entry))
    }
}

// MARK: - Training Load Chart
// MARK: - Energy Trend
struct EnergyTrendView: View {
    let data: [(String, Int)]   // (date, energy 1-5)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ÉNERGIE PRÉ-SÉANCE")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)

            GeometryReader { geo in
                let step = data.count > 1 ? geo.size.width / CGFloat(data.count - 1) : geo.size.width
                ZStack {
                    // Grid lines at 1,3,5
                    ForEach([1, 3, 5], id: \.self) { level in
                        let y = geo.size.height * (1 - CGFloat(level - 1) / 4.0)
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y)) }
                            .stroke(Color.appSurfaceInset, lineWidth: 1)
                        Text("\(level)").font(.appMicro).foregroundColor(Color.appTextSecondary)
                            .position(x: 10, y: y)
                    }
                    if data.count > 1 {
                        Path { path in
                            for (i, (_, e)) in data.enumerated() {
                                let x = CGFloat(i) * step
                                let y = geo.size.height * (1 - CGFloat(e - 1) / 4.0)
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(Color.forge, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        ForEach(Array(data.enumerated()), id: \.0) { i, entry in
                            let x = CGFloat(i) * step
                            let y = geo.size.height * (1 - CGFloat(entry.1 - 1) / 4.0)
                            Circle().fill(energyColor(entry.1)).frame(width: 7, height: 7).position(x: x, y: y)
                        }
                    }
                }
            }
            .frame(height: 70)

            HStack {
                Text("1 = Épuisé").font(.appMicro).foregroundColor(.appDanger)
                Spacer()
                if let last = data.last {
                    Text("Dernière: \(energyLabel(last.1))")
                        .font(.appMicro.weight(.bold)).foregroundColor(energyColor(last.1))
                }
                Spacer()
                Text("5 = Excellent").font(.appMicro).foregroundColor(.appSuccess)
            }
        }
        .padding(16).background(Color.appCard).cornerRadius(14)
    }

    private func energyColor(_ v: Int) -> Color { v >= 4 ? .appSuccess : v == 3 ? .appWarning : .appDanger }
    private func energyLabel(_ v: Int) -> String {
        ["", "Épuisé 😴", "Fatigué 😕", "Normal 😐", "En forme 💪", "Excellent ⚡"][v]
    }
}

// MARK: - Pattern Volume Chart
// MARK: - Programme Compliance
// MARK: - 1RM Trend View
struct OneRMTrendView: View {
    let trend: [String: [OneRMPoint]]
    private let units = UnitSettings.shared
    @State private var selectedExercise: String = ""

    private var exercises: [String] { Array(trend.keys).sorted() }
    private var currentExercise: String { selectedExercise.isEmpty ? (exercises.first ?? "") : selectedExercise }
    private var points: [OneRMPoint] { trend[currentExercise] ?? [] }
    private var maxRM: Double { points.map(\.oneRM).max() ?? 1 }
    private var minRM: Double { points.map(\.oneRM).min() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("TENDANCE 1RM — BLOC ACTIF")
                    .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                if let last = points.last, let first = points.first, last.oneRM > first.oneRM {
                    Text("+\(String(format: "%.1f", last.oneRM - first.oneRM)) \(units.label)")
                        .font(.appMicro.weight(.semibold)).foregroundColor(.appSuccess)
                }
            }
            if exercises.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(exercises, id: \.self) { ex in
                            Button {
                                withAnimation { selectedExercise = ex }
                            } label: {
                                Text(ex)
                                    .font(.appMicro.weight(.semibold))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(currentExercise == ex ? Color.forge : Color.appSurfaceInset)
                                    .foregroundColor(currentExercise == ex ? Color.onAccent : Color.appTextSecondary)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }
            GeometryReader { geo in
                if points.count >= 2 {
                    let range = maxRM - minRM
                    let pad: Double = range > 0 ? range * 0.1 : 5
                    let lo = minRM - pad, hi = maxRM + pad, span = hi - lo
                    let step = geo.size.width / CGFloat(points.count - 1)
                    ZStack {
                        Path { p in
                            for (i, pt) in points.enumerated() {
                                let x = CGFloat(i) * step
                                let y = geo.size.height * (1 - CGFloat((pt.oneRM - lo) / span))
                                if i == 0 { p.move(to: .init(x: x, y: y)) }
                                else { p.addLine(to: .init(x: x, y: y)) }
                            }
                        }
                        .stroke(Color.forge, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

                        ForEach(Array(points.enumerated()), id: \.0) { i, pt in
                            let x = CGFloat(i) * step
                            let y = geo.size.height * (1 - CGFloat((pt.oneRM - lo) / span))
                            Circle().fill(Color.forge).frame(width: 6, height: 6)
                                .position(x: x, y: y)
                        }
                    }
                }
            }
            .frame(height: 80)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - RPE Progression View
struct RPEProgressionView: View {
    let data: RPEProgressionData

    private var buckets: [(String, Double?, Color)] {[
        ("<7",   data.lt7,   Color.forge.opacity(0.30)),
        ("7–8",  data.r7_8,  Color.forge.opacity(0.55)),
        ("8–9",  data.r8_9,  Color.forge.opacity(0.75)),
        ("9–10", data.r9_10, Color.forge),
    ]}
    private var maxAbs: Double {
        buckets.compactMap { $0.1 }.map { abs($0) }.max() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QUELLE INTENSITÉ TE FAIT PROGRESSER ?")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
            Text("Gain de charge moyen sur la séance suivante par zone d'intensité")
                .font(.appMicro).foregroundColor(Color.appTextSecondary)
            GeometryReader { outer in
                VStack(spacing: 12) {
                    ForEach(buckets, id: \.0) { name, val, color in
                        let pct = val.map { abs($0) / max(maxAbs, 1) } ?? 0
                        let c = (val ?? 0) >= 0 ? color : Color.appDanger
                        let barW = outer.size.width - 126
                        HStack(spacing: 8) {
                            Text("RPE \(name)")
                                .font(.appCaption.weight(.semibold)).foregroundColor(.appTextPrimary)
                                .frame(width: 60, alignment: .leading)
                            HStack(spacing: 0) {
                                RoundedRectangle(cornerRadius: 3) // shape inline.fill(c).frame(width: max(barW * CGFloat(pct), 2), height: 14)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 14)
                            if let v = val {
                                Text(v >= 0 ? "+\(String(format: "%.1f", v))%" : "\(String(format: "%.1f", v))%")
                                    .font(.appMicro.weight(.semibold))
                                    .foregroundColor((v) >= 0 ? .appSuccess : .appDanger)
                                    .frame(width: 50, alignment: .trailing)
                            } else {
                                Text("—").font(.appMicro).foregroundColor(Color.appTextSecondary).frame(width: 50, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            .frame(height: CGFloat(buckets.count) * (14 + 10) - 10)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - RIR By Exercise View
struct RIRByExerciseView: View {
    let entries: [RIREntry]
    private var maxRIR: Double { entries.map(\.avgRir).max() ?? 5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RIR MOYEN PAR EXERCICE")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
            Text("Reps In Reserve — distance à l'échec musculaire")
                .font(.appMicro).foregroundColor(Color.appTextSecondary)
            GeometryReader { outer in
                VStack(spacing: 12) {
                    ForEach(entries.prefix(8)) { e in
                        let pct = maxRIR > 0 ? e.avgRir / maxRIR : 0
                        let c: Color = e.avgRir <= 1 ? .appDanger : e.avgRir <= 2 ? .appWarning : .appSuccess
                        let barW = outer.size.width - 164
                        HStack(spacing: 8) {
                            Text(e.exercise)
                                .font(.appMicro.weight(.semibold)).foregroundColor(.appTextPrimary)
                                .frame(width: 120, alignment: .leading).lineLimit(1)
                            RoundedRectangle(cornerRadius: 3) // shape inline.fill(c.opacity(0.7))
                                .frame(width: barW * CGFloat(pct), height: 12)
                            Spacer(minLength: 0)
                            Text(String(format: "%.1f", e.avgRir))
                                .font(.appMicro.weight(.bold)).foregroundColor(c)
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(height: CGFloat(min(entries.count, 8)) * (12 + 10) - 10)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - Top 5 Frequency View
// MARK: - Preview ACWR danger zone (Sin City N&B test)
// Vérifier que le rouge surgit UNIQUEMENT ici en mode surgical.
// À supprimer après validation device.
#Preview("ACWR — Danger (Sin City)") {
    let dangerZone = ACWRData(
        ratio: 1.65,
        acuteLoad: 825,
        chronicLoad: 500,
        zone: ACWRZone(
            code: "danger",
            label: "Danger (surmenage)",
            color: "red",
            recommendation: "Réduire l'intensité immédiatement. Risque de blessure élevé."
        ),
        trend: [
            ACWRWeek(week: "S-7", ratio: 0.95, acute: 460, chronic: 480),
            ACWRWeek(week: "S-6", ratio: 1.05, acute: 510, chronic: 490),
            ACWRWeek(week: "S-5", ratio: 1.10, acute: 550, chronic: 500),
            ACWRWeek(week: "S-4", ratio: 1.20, acute: 600, chronic: 500),
            ACWRWeek(week: "S-3", ratio: 1.35, acute: 675, chronic: 500),
            ACWRWeek(week: "S-2", ratio: 1.50, acute: 750, chronic: 500),
            ACWRWeek(week: "S-1", ratio: 1.65, acute: 825, chronic: 500)
        ],
        confidence: "high",
        daysOfData: 28
    )
    ScrollView {
        ACWRCardView(data: dangerZone)
            .padding()
    }
    .background(Color.appBg)
    .onAppear { AppTheme.shared.applyTheme(.noir) }
}

// MARK: - Stats Hero Card
