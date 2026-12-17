import SwiftUI
import Charts

/// Normalisation partagée pour comparer les noms d'exercices entre carte top
/// movers et liste progression (trim + case- + diacritic-insensitive, locale
/// fr_CA). Un seul endroit — toute vue qui dédoublonne par exercise_name
/// doit passer par ici pour éviter la divergence.
fileprivate func statsNormalizedExerciseName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
        .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_CA"))
}

// MARK: - Cartes de premier niveau
extension View {
    /// Carte Stats de premier niveau. Thème à fenêtres (ThemeIdentity.cardChrome .windowTitleBar) : glassCard dont la
    /// barre porte `windowTitle` (le titre interne s'efface, hasWindowBar). Sinon fond appCard d'origine, inchangé.
    @ViewBuilder func statsCard(windowTitle: String) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            glassCard(windowTitle: windowTitle)
        } else {
            background(Color.appCard).clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        }
    }
}

/// Chiffre clé Stats. readouts .lcd (Lecteur) : mini-écran LCD encastré, valeur en chiffres du thème
/// (Share Tech Mono), libellé en police pixel. Sinon `standard`, tel quel.
struct StatsReadout<Standard: View>: View {
    let value: String
    var label: String? = nil
    var valueColor: Color = .appTextPrimary
    var size: CGFloat = 34
    /// LCD en rangée : écrans de même hauteur quand un libellé passe à la ligne (la rangée fixe sa hauteur).
    var fillsHeight = false
    @ViewBuilder var standard: Standard

    var body: some View {
        if case .lcd(let labelFont) = AppTheme.shared.identity.readouts {
            VStack(alignment: .leading, spacing: 4) {
                if let label {
                    Text(label)
                        // Police pixel : 11 pt minimum, Dynamic Type, jamais réduite (règle Lecteur).
                        .font(labelFont.font(size: 11, weight: .regular, relativeTo: .caption2))
                        .pixelTypeCap()
                        .foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)   // retour à la ligne, jamais tronqué
                }
                Text(value)
                    .font(.themeNumber(size))
                    .foregroundColor(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .lcdScreen()
            .accessibilityElement(children: .combine)
        } else {
            standard
        }
    }
}

// MARK: - Oscilloscope (ThemeIdentity.chartStyle)
/// Quadrillage d'oscilloscope : écran (fond de carte) + grille fine. Décoratif.
struct OscilloscopeGrid: View {
    let o: ThemeOscilloscope
    var spacing: CGFloat = 12

    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x: CGFloat = 0
            while x <= size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += spacing }
            var y = size.height
            while y >= 0 { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y -= spacing }
            ctx.stroke(p, with: .color(o.grid), lineWidth: 0.5)
        }
        .background(Color.appCard)
        .accessibilityHidden(true)
    }
}

/// Trait de crête au sommet d'une barre (oscilloscope). Hors oscilloscope ou barre nulle : rien.
struct OscilloscopeCrest: View {
    var vertical = true
    var visible = true

    var body: some View {
        if visible, let o = AppTheme.shared.identity.oscilloscope {
            if vertical {
                VStack(spacing: 0) { Rectangle().fill(o.crest).frame(height: 2); Spacer(minLength: 0) }
            } else {
                HStack(spacing: 0) { Spacer(minLength: 0); Rectangle().fill(o.crest).frame(width: 2) }
            }
        }
    }
}

extension View {
    /// Swift Charts : zone de tracé quadrillée en oscilloscope ; sinon inchangé.
    @ViewBuilder func oscilloscopePlot() -> some View {
        if let o = AppTheme.shared.identity.oscilloscope {
            chartPlotStyle { $0.background(OscilloscopeGrid(o: o)) }
        } else {
            self
        }
    }

    /// Graphique dessiné à la main : fond quadrillé en oscilloscope ; sinon inchangé.
    @ViewBuilder func oscilloscopeBackground() -> some View {
        if let o = AppTheme.shared.identity.oscilloscope {
            background(OscilloscopeGrid(o: o))
        } else {
            self
        }
    }
}

/// Libellés d'axes : chiffres du thème en oscilloscope (Share Tech Mono 10 pt), sinon `standard`.
func statsAxisFont(_ standard: Font) -> Font {
    AppTheme.shared.identity.oscilloscope != nil ? .themeNumber(10) : standard
}

// MARK: - Canonical regularity
struct StatsRegularityHero: View {
    let trainingLoad: StatsCockpitTrainingLoad

    private var weekly: [StatsWeeklyTrainingLoad] { trainingLoad.weekly }
    private var maxDays: Int { max(weekly.map(\.activeDayCount).max() ?? 0, 1) }
    private var hasPartialCurrentWeek: Bool { weekly.last?.isPartial == true }

    private var anchorIndices: [Int] {
        guard !weekly.isEmpty else { return [] }
        let last = weekly.count - 1
        return Array(Set([0, last / 3, last * 2 / 3, last])).sorted()
    }

    private var accessibilitySummary: String {
        let activeDays = countLabel(
            trainingLoad.summary.activeDayCount,
            singular: "jour actif",
            plural: "jours actifs"
        )
        let sessions = countLabel(
            trainingLoad.summary.sessionCount,
            singular: "séance",
            plural: "séances"
        )
        let currentWeek = hasPartialCurrentWeek
            ? " La dernière barre représente la semaine en cours."
            : ""
        guard !weekly.isEmpty else {
            return "Rythme d’entraînement sur 84 jours. \(activeDays) et \(sessions). Pas encore de rythme hebdomadaire disponible."
        }
        let weeklyValues = weekly.map { String($0.activeDayCount) }.joined(separator: ", ")
        return "Rythme d’entraînement sur 84 jours. \(activeDays) et \(sessions). Jours actifs par semaine, du plus ancien au plus récent : \(weeklyValues).\(currentWeek)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("RYTHME D’ENTRAÎNEMENT")
                    .font(.appMicro.weight(.bold)).tracking(1.5).foregroundColor(.appTextMuted)
                Spacer()
                Text("84 JOURS")
                    .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
            }

            Text("Jours actifs par semaine")
                .font(.appCaption).foregroundColor(.appTextSecondary)

            if weekly.isEmpty {
                Text("Pas encore de rythme hebdomadaire disponible.")
                    .font(.appBody).foregroundColor(.appTextSecondary)
            } else {
                GeometryReader { geometry in
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(weekly, id: \.weekStart) { bucket in
                            bar(bucket, height: geometry.size.height)
                        }
                    }
                }
                .frame(height: 110)

                timeAnchors

                if hasPartialCurrentWeek {
                    Text("Semaine en cours")
                        .font(.appMicro).foregroundColor(.appTextMuted)
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text(countLabel(
                    trainingLoad.summary.activeDayCount,
                    singular: "jour actif",
                    plural: "jours actifs"
                ))
                .font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                Spacer(minLength: 16)
                Text(countLabel(
                    trainingLoad.summary.sessionCount,
                    singular: "séance",
                    plural: "séances"
                ))
                .font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
            }
        }
        .padding(.appCardInsetV).background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    @ViewBuilder
    private func bar(_ bucket: StatsWeeklyTrainingLoad, height: CGFloat) -> some View {
        VStack {
            if bucket.activeDayCount > 0 {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.domainAccent(.training))
                    .frame(height: CGFloat(bucket.activeDayCount) / CGFloat(maxDays) * height)
            } else {
                Circle()
                    .fill(Color.appTextMuted)
                    .frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .opacity(bucket.isPartial ? 0.4 : 1)
        .accessibilityHidden(true)
    }

    private var timeAnchors: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            ForEach(Array(anchorIndices.enumerated()), id: \.offset) { offset, index in
                Text(anchorLabel(at: index))
                    .font(.appMicro)
                    .foregroundColor(.appTextMuted)
                    .lineLimit(1)
                if offset < anchorIndices.count - 1 {
                    Spacer(minLength: 4)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func anchorLabel(at index: Int) -> String {
        let rawDate: String
        if index == 0 {
            rawDate = weekly[index].coveredWindow.start
        } else if index == weekly.count - 1 {
            rawDate = weekly[index].coveredWindow.end
        } else {
            rawDate = weekly[index].weekStart
        }
        guard let date = DateFormatter.isoDate.date(from: rawDate) else { return rawDate }
        return DateFormatter.shortDateFRCA.string(from: date)
    }

    private func countLabel(_ value: Int, singular: String, plural: String) -> String {
        "\(value) \(value == 1 ? singular : plural)"
    }
}

// MARK: - Charge summary and muscle comparison
struct StatsChargeHeroCard: View {
    let trainingLoad: StatsCockpitTrainingLoad
    /// Cible jours-actifs/semaine. Même source que l'onglet Régularité
    /// (streakData.weeklyTarget). nil si streak pas encore chargé.
    let weeklyTarget: Int?

    private var weeklyAverageActiveDays: String {
        let avg = Double(trainingLoad.summary.activeDayCount) / 12.0
        return String(format: "%.1f", locale: Locale(identifier: "fr_CA"), avg)
    }

    private var activityPhrase: String {
        let avg = weeklyAverageActiveDays
        if let target = weeklyTarget {
            return "\(trainingLoad.summary.activeDayCount) jours actifs en 12 semaines · \(avg) par semaine (cible \(target))"
        }
        return "\(trainingLoad.summary.activeDayCount) jours actifs en 12 semaines · \(avg) par semaine"
    }

    private var weeklySetDelta: Int? {
        let completeWeeks = trainingLoad.weekly
            .filter { !$0.isPartial }
            .sorted { $0.weekStart < $1.weekStart }
        guard completeWeeks.count >= 2 else { return nil }
        return completeWeeks[completeWeeks.count - 1].validRepsSetCount
            - completeWeeks[completeWeeks.count - 2].validRepsSetCount
    }

    private var sessionsPhrase: String {
        let sessions = trainingLoad.summary.sessionCount
        let sets = trainingLoad.summary.validRepsSetCount
        var phrase = "\(sessions) séance\(sessions <= 1 ? "" : "s") · \(sets) série\(sets <= 1 ? "" : "s") validée\(sets <= 1 ? "" : "s")"
        if let delta = weeklySetDelta {
            if delta == 0 {
                phrase += ". Dernière semaine : même nombre de séries que la précédente."
            } else {
                let sign = delta > 0 ? "+" : "−"
                let count = abs(delta)
                let unit = count == 1 ? "série" : "séries"
                phrase += ". Dernière semaine : \(sign)\(count) \(unit) vs la précédente."
            }
        }
        return phrase
    }

    private var accessibilitySummary: String {
        "Activité sur 12 semaines. \(activityPhrase). \(sessionsPhrase)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("ACTIVITÉ")
                        .font(.appMicro.weight(.bold))
                        .tracking(2)
                        .foregroundColor(.appTextMuted)
                }
                Spacer()
                Text("12 SEMAINES")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.appTextSecondary)
            }

            Text(activityPhrase)
                .font(.appHeadline.weight(.bold))
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(sessionsPhrase)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.appCardInsetV)
        .statsCard(windowTitle: "Activité")
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

}

struct StatsMuscleWorkloadComparisonChart: View {
    let muscles: StatsCockpitMuscles

    private var solicitedWorkloads: [StatsMuscleWorkload] {
        muscles.workloads.filter {
            $0.directExposureCount > 0 || $0.indirectExposureCount > 0
        }
    }

    private var solicitedMuscleCount: Int { solicitedWorkloads.count }

    private var directlyTargetedCount: Int {
        solicitedWorkloads.filter { $0.directExposureCount > 0 }.count
    }

    private var indirectOnlyCount: Int {
        solicitedWorkloads.filter {
            $0.directExposureCount == 0 && $0.indirectExposureCount > 0
        }.count
    }

    private var topWorkloads: [StatsMuscleWorkload] {
        let direct = muscles.workloads
            .filter { $0.directSetCount > 0 }
            .sorted {
                if $0.directSetCount != $1.directSetCount { return $0.directSetCount > $1.directSetCount }
                if $0.indirectSetCount != $1.indirectSetCount { return $0.indirectSetCount > $1.indirectSetCount }
                return $0.muscle.localizedCaseInsensitiveCompare($1.muscle) == .orderedAscending
            }
            .prefix(4)
        let indirect = muscles.workloads
            .filter { $0.indirectSetCount > 0 }
            .sorted {
                if $0.indirectSetCount != $1.indirectSetCount { return $0.indirectSetCount > $1.indirectSetCount }
                if $0.directSetCount != $1.directSetCount { return $0.directSetCount > $1.directSetCount }
                return $0.muscle.localizedCaseInsensitiveCompare($1.muscle) == .orderedAscending
            }
            .prefix(4)

        var selectedByMuscle: [String: StatsMuscleWorkload] = [:]
        for workload in direct { selectedByMuscle[workload.muscle] = workload }
        for workload in indirect { selectedByMuscle[workload.muscle] = workload }

        return selectedByMuscle.values.sorted {
            let dominant0 = max($0.directSetCount, $0.indirectSetCount)
            let dominant1 = max($1.directSetCount, $1.indirectSetCount)
            if dominant0 != dominant1 { return dominant0 > dominant1 }
            let combined0 = $0.directSetCount + $0.indirectSetCount
            let combined1 = $1.directSetCount + $1.indirectSetCount
            if combined0 != combined1 { return combined0 > combined1 }
            if $0.directSetCount != $1.directSetCount { return $0.directSetCount > $1.directSetCount }
            return $0.muscle.localizedCaseInsensitiveCompare($1.muscle) == .orderedAscending
        }
    }

    /// Titre dynamique : top 2 par weeklyEffectiveSets (séries/sem).
    /// Règle testable : 0 → "Aucun muscle travaillé", 1 → "{m1} seul en tête",
    /// ≥2 → "{m1} et {m2} en tête cette période".
    private var topTitle: String {
        let ranked = muscles.workloads
            .compactMap { w -> (String, Double)? in
                guard let v = w.weeklyEffectiveSets, v > 0 else { return nil }
                return (statsMuscleDisplayName(w.muscle), v)
            }
            .sorted { $0.1 > $1.1 }
        switch ranked.count {
        case 0:  return "Aucun muscle travaillé sur cette période"
        case 1:  return "\(ranked[0].0) seul en tête"
        default: return "\(ranked[0].0) et \(ranked[1].0) en tête cette période"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("MUSCLES")
                        .font(.appMicro.weight(.bold))
                        .tracking(2)
                        .foregroundColor(.appTextMuted)
                }
                Spacer()
                Text("30 JOURS")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.appTextSecondary)
            }

            Text(topTitle)
                .font(.appHeadline.weight(.bold))
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)

            StatsReadout(value: "\(solicitedMuscleCount)", label: "Muscles sollicités") {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("\(solicitedMuscleCount)")
                        .themeTitle(size: 22).font(.appTitle.weight(.bold))
                        .foregroundColor(.appTextPrimary)
                    Text("Muscles sollicités")
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                }
            }
            Text("\(directlyTargetedCount) ciblés directement · \(indirectOnlyCount) uniquement indirectement")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)

            Divider().overlay(Color.appSeparatorSubtle)

            Text("MUSCLES LES PLUS SOLLICITÉS")
                .font(.appMicro.weight(.bold))
                .tracking(1.5)
                .foregroundColor(.appTextMuted)

            if topWorkloads.isEmpty {
                Text(emptyChartMessage)
                    .font(.appBody)
                    .foregroundColor(.appTextSecondary)
            } else {
                Text("Jusqu’à 8 muscles, sélectionnés selon le travail direct et indirect")
                    .font(.appMicro)
                    .foregroundColor(.appTextMuted)

                HStack(spacing: 14) {
                    legend(color: directColor, label: "Direct")
                    legend(color: indirectColor, label: "Indirect")
                    Spacer()
                }
                Text("Direct : muscle principal · Indirect : muscle secondaire")
                    .font(.appMicro)
                    .foregroundColor(.appTextSecondary)

                // SwiftUI Charts place mal les labels Y d'un bar horizontal
                // avec `position(by:)` (empilement visuel sur les barres).
                // ponytail: on désactive l'axe Y du Chart et on affiche la
                // colonne des muscles à gauche en HStack — hauteur par row
                // calée sur celle du Chart (rowHeight constant).
                chartWithLabels
            }
        }
        .padding(.appCardInsetV)
        .statsCard(windowTitle: "Muscles")
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
    }

    /// Chart avec colonne labels muscles à gauche. `rowHeight` doit matcher
    /// la hauteur réservée par muscle dans `Chart.frame(height:)` moins
    /// l'axe X (36 px). 36 px + rowHeight × count = hauteur totale.
    private var chartWithLabels: some View {
        let rowHeight: CGFloat = 44
        let axisHeight: CGFloat = 28
        let totalHeight = rowHeight * CGFloat(topWorkloads.count) + axisHeight
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(topWorkloads, id: \.muscle) { workload in
                    Text(displayLabel(workload.muscle))
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        // 2 lignes dans la colonne de 80 pt (« Ischio- / Jambiers ») plutôt que tronqué.
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .frame(height: rowHeight, alignment: .center)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Color.clear.frame(height: axisHeight)
            }
            .frame(width: 80)

            Chart {
                ForEach(topWorkloads, id: \.muscle) { workload in
                    BarMark(
                        x: .value("Séries", workload.directSetCount),
                        y: .value("Muscle", displayLabel(workload.muscle))
                    )
                    .foregroundStyle(directColor)
                    .position(by: .value("Type", "Direct"))
                    .annotation(position: .overlay, alignment: .trailing, spacing: 0) {
                        OscilloscopeCrest(vertical: false, visible: workload.directSetCount > 0)
                    }
                    BarMark(
                        x: .value("Séries", workload.indirectSetCount),
                        y: .value("Muscle", displayLabel(workload.muscle))
                    )
                    .foregroundStyle(indirectColor)
                    .position(by: .value("Type", "Indirect"))
                    .annotation(position: .overlay, alignment: .trailing, spacing: 0) {
                        OscilloscopeCrest(vertical: false, visible: workload.indirectSetCount > 0)
                    }
                }
            }
            .chartXAxis {
                AxisMarks(position: .bottom) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.appSeparatorSubtle)
                    AxisValueLabel().font(statsAxisFont(.caption2)).foregroundStyle(Color.appTextMuted)
                }
            }
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .oscilloscopePlot()
            .frame(height: totalHeight)
        }
    }

    /// Séries Direct / Indirect : tracé principal / de comparaison en oscilloscope, sinon palette du thème.
    private var directColor: Color { AppTheme.shared.identity.oscilloscope?.trace ?? AppTheme.shared.chartColor(0) }
    private var indirectColor: Color { AppTheme.shared.identity.oscilloscope?.traceDim ?? AppTheme.shared.chartColor(1) }

    private var emptyChartMessage: String {
        if solicitedMuscleCount > 0 {
            return "Des muscles ont été enregistrés, mais aucune série exploitable n’est disponible sur les 30 derniers jours."
        }
        return "Aucun muscle sollicité sur les 30 derniers jours."
    }

    private var accessibilitySummary: String {
        let summary = "Muscles sur 30 jours. \(solicitedMuscleCount) muscles sollicités : \(directlyTargetedCount) ciblés directement et \(indirectOnlyCount) uniquement indirectement."
        guard !topWorkloads.isEmpty else { return "\(summary) \(emptyChartMessage)" }
        return "\(summary) Direct signifie muscle principal. Indirect signifie muscle secondaire. Le graphique présente jusqu’à 8 muscles."
    }

    private func legend(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.appMicro.weight(.semibold)).foregroundColor(.appTextSecondary)
        }
    }

    private func displayLabel(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

private func statsMuscleDisplayName(_ rawValue: String) -> String {
    let known: [String: String] = [
        "rear_delts": "Deltoïdes postérieurs",
        "rotator_cuff": "Coiffe des rotateurs",
        "scalenes": "Scalènes",
        "semispinalis_capitis": "Semi-épineux de la tête",
        "longus_capitis": "Long de la tête",
        "rhomboids": "Rhomboïdes",
        "mid_traps": "Trapèzes moyens"
    ]
    if let label = known[rawValue.lowercased()] { return label }
    return rawValue
        .replacingOccurrences(of: "_", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .capitalized
}

private func statsMuscleRecency(_ rawDate: String) -> String {
    guard let date = DateFormatter.isoDate.date(from: rawDate) else { return rawDate }
    let calendar = Calendar.mtl
    let today = calendar.startOfDay(for: DisplayClock.now)
    let day = calendar.startOfDay(for: date)
    let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    if days < 0 { return rawDate }
    if days == 0 { return "Aujourd’hui" }
    if days == 1 { return "Hier" }
    return "Il y a \(days) j"
}

// MARK: - Canonical muscle workload
struct StatsMuscleWorkloadSection: View {
    let muscles: StatsCockpitMuscles
    /// Semaine en cours (/api/weekly_volume) : même chiffre que l'onglet Programme.
    var thisWeek: WeeklyVolume? = nil
    var thisWeekError: String? = nil
    @State private var isExpanded = false

    private var sortedWorkloads: [StatsMuscleWorkload] {
        muscles.workloads.sorted {
            let dominant0 = max($0.directSetCount, $0.indirectSetCount)
            let dominant1 = max($1.directSetCount, $1.indirectSetCount)
            if dominant0 != dominant1 { return dominant0 > dominant1 }
            if $0.directSetCount != $1.directSetCount { return $0.directSetCount > $1.directSetCount }
            if $0.indirectSetCount != $1.indirectSetCount { return $0.indirectSetCount > $1.indirectSetCount }
            return $0.muscle.localizedCaseInsensitiveCompare($1.muscle) == .orderedAscending
        }
    }

    private var visibleWorkloads: ArraySlice<StatsMuscleWorkload> {
        isExpanded ? sortedWorkloads[...] : sortedWorkloads.prefix(6)
    }

    private var remainingWorkloadCount: Int {
        max(sortedWorkloads.count - 6, 0)
    }

    private var expandLabel: String {
        if remainingWorkloadCount == 1 { return "Voir 1 autre muscle" }
        return "Voir les \(remainingWorkloadCount) autres muscles"
    }

    private var coverageMessage: String? {
        let coverage = muscles.coverage
        guard coverage.unmappedExposureCount > 0 else { return nil }
        return "Mapping partiel · \(coverage.mappedExposureCount) / \(coverage.totalExposureCount) expositions mappées"
    }

    private var previousByMuscle: [String: StatsMuscleWorkload] {
        Dictionary(uniqueKeysWithValues: muscles.previousWorkloads.map { ($0.muscle, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("DÉTAIL MUSCULAIRE")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                }
                Text("30 JOURS · vs 30 J PRÉCÉDENTS")
                    .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
                Spacer()
                StatsGlossaryButton(entry: .volumeEffectif)
            }
            Text("Volume effectif = direct + 0,5 × indirect, en séries/sem")
                .font(.appCaption).foregroundColor(.appTextSecondary)

            MuscleZoneLegend()

            if let thisWeekError {
                Text(thisWeekError)
                    .font(.appMicro.weight(.semibold)).foregroundColor(.appTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let coverageMessage {
                Text(coverageMessage)
                    .font(.appMicro.weight(.semibold)).foregroundColor(.appTextMuted)
            }

            if muscles.workloads.isEmpty {
                Text("Pas encore de travail musculaire mesurable.")
                    .font(.appBody).foregroundColor(.appTextSecondary)
            } else {
                ForEach(visibleWorkloads, id: \.muscle) { workload in
                    StatsMuscleWorkloadRow(
                        workload: workload,
                        previousWorkload: previousByMuscle[workload.muscle],
                        targets: muscles.targetsByMuscle[workload.muscle] ?? nil,
                        breakdown: muscles.breakdownByMuscle[workload.muscle] ?? [],
                        currentDeloadDaysExcluded: muscles.currentDeloadDaysExcluded,
                        previousDeloadDaysExcluded: muscles.previousDeloadDaysExcluded,
                        thisWeek: thisWeek?.volume(for: workload.muscle)
                    )
                    if workload.muscle != visibleWorkloads.last?.muscle {
                        Divider().overlay(Color.appSeparatorSubtle)
                    }
                }

                if remainingWorkloadCount > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        HStack {
                            Text(isExpanded ? "Réduire la liste" : expandLabel)
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(.appTextPrimary)
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .foregroundColor(.appTextSecondary)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Réduire la liste des détails musculaires" : expandLabel)
                }
            }
        }
        .padding(.appCardInsetV)
        .statsCard(windowTitle: "Détail musculaire")
        .padding(.horizontal, .appPagePadding)
    }
}

/// Classification de zone pour un muscle sur une fenêtre donnée.
/// Source unique utilisée par `StatsMuscleWorkloadRow` (badges de l'onglet
/// Charge) ET par `StatsChargeSummaryRow` (comptes Vue d'ensemble). Même
/// payload → mêmes comptes, par construction.
enum MuscleWorkloadZone {
    case belowMev, productive, high, overMrv, noTarget, deloaded

    /// `weeklyEffectiveSets == nil` = fenêtre 100 % décharge → `.deloaded`
    /// (pas de verdict). `targets == nil` = muscle hors doctrine → `.noTarget`.
    static func classify(workload: StatsMuscleWorkload,
                         targets: StatsMuscleTargets?) -> MuscleWorkloadZone {
        guard let w = workload.weeklyEffectiveSets else { return .deloaded }
        guard let targets else { return .noTarget }
        if w < Double(targets.mevWeek) { return .belowMev }
        if w < Double(targets.mavWeek) { return .productive }
        if w <= Double(targets.mrvWeek) { return .high }
        return .overMrv
    }

    var label: String {
        switch self {
        case .belowMev:   return "Sous MEV"
        case .productive: return "Productif"
        case .high:       return "Haut"
        case .overMrv:    return "Au-delà MRV"
        case .noTarget:   return "Pas de repère"
        case .deloaded:   return "Décharge"
        }
    }

    var color: Color {
        switch self {
        case .belowMev, .overMrv:              return .forge
        case .productive:                      return .statusGreen
        case .high, .noTarget, .deloaded:      return .appTextSecondary
        }
    }

    /// Mini-phrase actionnable affichée dans StatsMuscleWorkloadRow sous le
    /// volume, et nulle part ailleurs. nil = pas de phrase (noTarget).
    var guidance: String? {
        switch self {
        case .belowMev:   return "Sous le minimum pour progresser"
        case .productive: return "Dans la zone productive"
        case .high:       return "Volume élevé mais récupérable"
        case .overMrv:    return "Au-delà du maximum récupérable : surveille ta fatigue"
        case .deloaded:   return "Décharge en cours"
        case .noTarget:   return nil
        }
    }
}

/// Légende des badges MuscleWorkloadZone, affichée en tête du DÉTAIL
/// MUSCULAIRE. Source unique des labels/couleurs via `MuscleWorkloadZone`.
struct MuscleZoneLegend: View {
    private let zones: [MuscleWorkloadZone] = [.belowMev, .productive, .high, .overMrv, .noTarget]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                Text(zone.label)
                    .font(.appMicro.weight(.bold)).tracking(0.5)
                    .foregroundColor(zone.color)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(zone.color.opacity(0.14))
                    .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Légende : sous MEV, productif, haut, au-delà MRV, pas de repère.")
    }
}

struct StatsMuscleWorkloadRow: View {
    let workload: StatsMuscleWorkload
    let previousWorkload: StatsMuscleWorkload?
    let targets: StatsMuscleTargets?
    /// Sous-régions contribuantes pour ce groupe canonique (ex. Pectoral
    /// supérieur / moyen / inférieur sous Pectoraux). Vide si le groupe
    /// n'a pas de décomposition distincte. Ajout additif — l'ancienne
    /// version de la tuile n'affichait rien de tel.
    var breakdown: [StatsMuscleWorkload] = []
    let currentDeloadDaysExcluded: Int
    let previousDeloadDaysExcluded: Int
    /// Semaine en cours, même source que Programme (/api/weekly_volume).
    var thisWeek: WeeklyMuscleVolume? = nil

    /// « Cette semaine : 6 faites · 8 prévues » — chiffres identiques à l'onglet Programme.
    static func thisWeekLabel(_ v: WeeklyMuscleVolume) -> String {
        "Cette semaine : \(WeeklyVolume.format(v.done)) faites · \(WeeklyVolume.format(v.planned)) prévues"
    }

    private typealias Zone = MuscleWorkloadZone

    private var hasExposureWithoutValidSets: Bool {
        workload.directSetCount == 0
            && workload.indirectSetCount == 0
            && (workload.directExposureCount > 0 || workload.indirectExposureCount > 0)
    }

    /// Déload exclu dans l'une des deux fenêtres → affiche un badge
    /// SECONDAIRE discret "Décharge exclue". La zone principale reste
    /// évaluée normalement (volume normalisé sur jours hors décharge).
    private var showsDeloadNotice: Bool {
        currentDeloadDaysExcluded > 0 || previousDeloadDaysExcluded > 0
    }

    private var zone: Zone {
        MuscleWorkloadZone.classify(workload: workload, targets: targets)
    }

    private var zoneLabel: String { zone.label }
    private var zoneColor: Color { zone.color }

    private var maxBarValue: Double {
        let cur = workload.weeklyEffectiveSets ?? 0
        let prev = previousWorkload?.weeklyEffectiveSets ?? 0
        // Inclut MRV pour que les traits de plage restent dans la barre
        // même si le volume actuel est bien en-dessous.
        let mrv = targets.map { Double($0.mrvWeek) } ?? 0
        return max(cur, prev, mrv, 0.1)
    }

    private var deltaString: String? {
        guard let cur = workload.weeklyEffectiveSets,
              let prev = previousWorkload?.weeklyEffectiveSets else { return nil }
        let d = cur - prev
        let magnitude = String(format: "%.1f", locale: Locale(identifier: "fr_CA"), abs(d))
        let sign = d > 0 ? "+" : (d < 0 ? "−" : "±")
        return "\(sign)\(magnitude) séries/sem"
    }

    private func formatted(_ v: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "fr_CA"), v)
    }

    /// "dont Pectoral supérieur 8.2 · moyen 2.8 · inférieur 2.5".
    /// Le préfixe du groupe canonique (ici "Pectoral ") est retiré sur les
    /// répétitions pour rester lisible. Les sous-régions exactes non
    /// contributives (effective nil ou 0) sont déjà filtrées côté backend.
    private var breakdownSummary: String {
        let items = breakdown.compactMap { sub -> (String, Double)? in
            guard let v = sub.weeklyEffectiveSets, v > 0 else { return nil }
            return (sub.muscle, v)
        }
        guard let first = items.first else { return "" }
        let prefix = first.0.components(separatedBy: " ").first ?? ""
        let fragments = items.enumerated().map { idx, pair -> String in
            let name = (idx > 0 && !prefix.isEmpty && pair.0.hasPrefix(prefix + " "))
                ? String(pair.0.dropFirst(prefix.count + 1))
                : pair.0
            return "\(name) \(formatted(pair.1))"
        }
        return "dont " + fragments.joined(separator: " · ")
    }

    private var accessibilitySummary: String {
        let muscle = statsMuscleDisplayName(workload.muscle)
        if hasExposureWithoutValidSets {
            return "\(muscle). Aucune série exploitable. \(workload.sessionCount) séance\(workload.sessionCount == 1 ? "" : "s"). Dernière exposition, \(statsMuscleRecency(workload.lastExposureDate))."
        }
        let cur = workload.weeklyEffectiveSets.map { "\(formatted($0)) séries par semaine" } ?? "non calculé (fenêtre en décharge)"
        let prev: String
        if let prevValue = previousWorkload?.weeklyEffectiveSets {
            prev = "Précédent \(formatted(prevValue)) séries par semaine."
        } else {
            prev = "Aucune donnée exploitable pour la fenêtre précédente."
        }
        let deloadNote = showsDeloadNotice ? " Décharge exclue." : ""
        let weekNote = thisWeek.map { " \(Self.thisWeekLabel($0))." } ?? ""
        return "\(muscle). Volume effectif courant \(cur). \(prev) Zone \(zoneLabel.lowercased()).\(deloadNote)\(weekNote) \(workload.sessionCount) séance\(workload.sessionCount == 1 ? "" : "s"). Dernière exposition, \(statsMuscleRecency(workload.lastExposureDate))."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(statsMuscleDisplayName(workload.muscle))
                    .font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if showsDeloadNotice {
                    Text("Décharge exclue")
                        .font(.appMicro).foregroundColor(.appTextMuted)
                }
                zoneBadge
            }
            if hasExposureWithoutValidSets {
                Text("Aucune série exploitable")
                    .font(.appMicro.weight(.semibold)).foregroundColor(.appTextSecondary)
            } else {
                bars
                if let deltaString {
                    Text(deltaString)
                        .font(.appMicro.weight(.semibold))
                        .foregroundColor(.appTextSecondary).monospacedDigit()
                }
                if let guidance = zone.guidance {
                    Text(guidance)
                        .font(.appMicro.weight(.semibold))
                        .foregroundColor(zoneColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Muscle non suivi sans volume cette semaine : ligne masquée (même règle que Programme).
            if let thisWeek, thisWeek.tracked || thisWeek.hasVolume {
                Text(Self.thisWeekLabel(thisWeek))
                    .font(.appMicro.weight(.semibold))
                    .foregroundColor(.appTextSecondary).monospacedDigit()
            }
            if !breakdown.isEmpty {
                Text(breakdownSummary)
                    .font(.appMicro).foregroundColor(.appTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("\(workload.sessionCount) séance\(workload.sessionCount == 1 ? "" : "s") · \(workload.activeDayCount) jour actif\(workload.activeDayCount == 1 ? "" : "s")")
                Spacer(minLength: 8)
                Text(statsMuscleRecency(workload.lastExposureDate))
            }
            .font(.appMicro).foregroundColor(.appTextMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var zoneBadge: some View {
        Text(zoneLabel)
            .font(.appMicro.weight(.bold)).tracking(0.5)
            .foregroundColor(zoneColor)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(zoneColor.opacity(0.14))
            .clipShape(Capsule())
    }

    @ViewBuilder private var bars: some View {
        VStack(alignment: .leading, spacing: 4) {
            barRow(label: "Courant",
                   value: workload.weeklyEffectiveSets,
                   opacity: 1.0,
                   showsTargets: true)
            if let prev = previousWorkload {
                barRow(label: "Précédent",
                       value: prev.weeklyEffectiveSets,
                       opacity: 0.35,
                       showsTargets: false)
            }
        }
    }

    private func barRow(label: String, value: Double?, opacity: Double, showsTargets: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.appMicro).foregroundColor(.appTextMuted)
                .frame(width: 64, alignment: .leading)
            GeometryReader { geo in
                let fraction = (value.map { min(max($0 / maxBarValue, 0), 1) }) ?? 0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.appTextSecondary.opacity(0.12))
                        .frame(width: geo.size.width, height: 8)
                    Capsule()
                        .fill(Color.appTextSecondary.opacity(opacity))
                        .frame(width: max(geo.size.width * CGFloat(fraction), 2), height: 8)
                    if showsTargets, let t = targets {
                        // ponytail: traits MEV/MRV en séries/sem — même échelle
                        // que weeklyEffectiveSets, pas de ×4.
                        marker(x: geo.size.width * CGFloat(min(max(Double(t.mevWeek) / maxBarValue, 0), 1)))
                        marker(x: geo.size.width * CGFloat(min(max(Double(t.mrvWeek) / maxBarValue, 0), 1)))
                    }
                }
            }
            .frame(height: 10)
            Text(value.map(formatted) ?? "—")
                .font(.appMicro.weight(.semibold))
                .foregroundColor(.appTextPrimary)
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func marker(x: CGFloat) -> some View {
        Rectangle()
            .fill(Color.appTextPrimary.opacity(0.65))
            .frame(width: 1.5, height: 12)
            .offset(x: x - 0.75)
    }
}

// MARK: - Canonical external load
struct StatsExternalLoadSection: View {
    let trainingLoad: StatsCockpitTrainingLoad

    private var tonnageLabel: String {
        guard let tonnage = trainingLoad.summary.tonnage.value else { return "—" }
        return UnitSettings.shared.formatTonnage(tonnage)
    }

    private var coverageLabel: String {
        let tonnage = trainingLoad.summary.tonnage
        switch tonnage.coverage {
        case .complete: return "Complet"
        case .partial: return "Couverture partielle"
        case .unavailable: return "Indisponible"
        case .unknown: return "Données partielles"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("CHARGE EXTERNE")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                }
                Text("12 SEMAINES")
                    .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
                Spacer()
                StatsGlossaryButton(entry: .tonnage)
            }

            StatsReadout(value: tonnageLabel, label: "Tonnage 12 semaines", size: 28) {
                Text("Tonnage 12 semaines : \(tonnageLabel)")
                    .font(.appHeadline.weight(.bold))
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("\(trainingLoad.summary.validRepsSetCount) série\(trainingLoad.summary.validRepsSetCount <= 1 ? "" : "s") validée\(trainingLoad.summary.validRepsSetCount <= 1 ? "" : "s"). \(coverageLabel).")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)

            StatsWeeklyTonnageChart(weekly: trainingLoad.weekly)
        }
        .padding(.appCardInsetV)
        .statsCard(windowTitle: "Charge externe")
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Charge externe sur 12 semaines. Tonnage \(tonnageLabel). \(coverageLabel). \(trainingLoad.summary.validRepsSetCount) séries validées.")
    }

}

struct StatsWeeklyTonnageChart: View {
    let weekly: [StatsWeeklyTrainingLoad]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TONNAGE / SEMAINE")
                .font(.appMicro.weight(.bold)).tracking(1.5).foregroundColor(.appTextMuted)
            if weekly.isEmpty {
                Text("Pas encore de trajectoire hebdomadaire disponible.")
                    .font(.appCaption).foregroundColor(.appTextSecondary)
            } else {
                GeometryReader { geometry in
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(weekly.indices, id: \.self) { index in
                            weeklyBar(
                                weekly[index],
                                maxValue: maxValue,
                                height: geometry.size.height,
                                showLabel: shouldShowLabel(at: index)
                            )
                        }
                    }
                }
                .frame(height: 110)
                .oscilloscopeBackground()
                HStack(spacing: 12) {
                    Text("— indisponible").font(.appMicro).foregroundColor(.appTextMuted)
                    if weekly.contains(where: { $0.isPartial }) {
                        Text("· semaine partielle").font(.appMicro).foregroundColor(.appTextSecondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var maxValue: Double {
        max(weekly.compactMap { $0.tonnage.value }.max() ?? 0, 1)
    }

    @ViewBuilder
    private func weeklyBar(
        _ bucket: StatsWeeklyTrainingLoad,
        maxValue: Double,
        height: CGFloat,
        showLabel: Bool
    ) -> some View {
        let tonnage = bucket.tonnage.value
        VStack(spacing: 4) {
            if let tonnage {
                RoundedRectangle(cornerRadius: 3)
                    .fill(bucket.tonnage.coverage == .partial
                          ? Color.appWarning
                          : (AppTheme.shared.identity.oscilloscope?.trace ?? Color.domainAccent(.training)))
                    .frame(height: max(tonnage > 0 ? CGFloat(tonnage / maxValue) * (height - 22) : 2, 2))
                    .overlay { OscilloscopeCrest(visible: tonnage > 0) }
                    .accessibilityLabel(weeklyAccessibilityLabel(bucket, tonnage: tonnage))
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.appSurfaceInset)
                    .frame(height: 2)
                    .overlay(Rectangle().fill(Color.appTextMuted).frame(width: 10, height: 1))
                    .accessibilityLabel(weeklyAccessibilityLabel(bucket, tonnage: nil))
            }
            Color.clear
                .frame(height: 12)
                .overlay {
                    if showLabel {
                        Text(weekLabel(bucket.weekStart))
                            .font(statsAxisFont(.appMicro))
                            .foregroundColor(.appTextMuted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func shouldShowLabel(at index: Int) -> Bool {
        guard weekly.count > 7 else { return true }
        let lastIndex = weekly.count - 1
        return index == lastIndex || (index.isMultiple(of: 2) && index != lastIndex - 1)
    }

    private func weekLabel(_ rawDate: String) -> String {
        guard let date = DateFormatter.isoDate.date(from: rawDate) else { return rawDate }
        return DateFormatter.shortDateFRCA.string(from: date)
    }

    private func weeklyAccessibilityLabel(_ bucket: StatsWeeklyTrainingLoad, tonnage: Double?) -> String {
        let value = tonnage.map { UnitSettings.shared.format($0, decimals: 0) } ?? "indisponible"
        let partial = bucket.isPartial ? ", semaine partielle" : ""
        return "Semaine du \(bucket.weekStart). Tonnage reps \(value)\(partial)."
    }
}

// MARK: - Canonical Force progression
struct StatsForceProgressionHero: View {
    let progression: StatsCockpitProgression

    private var improving: Int { progression.statusCounts.improving }
    private var stable: Int { progression.statusCounts.stable }
    private var declining: Int { progression.statusCounts.declining }
    private var comparable: Int { improving + stable + declining }

    private var comparableLabel: String {
        comparable == 1 ? "1 exercice comparable" : "\(comparable) exercices comparables"
    }

    private var verdict: String {
        StatsForceVerdict.title(up: improving, down: declining)
    }

    private var accessibilitySummary: String {
        let stableSummary = stable == 1 ? "1 exercice stable" : "\(stable) exercices stables"
        return "\(verdict). Comparaison des \(progression.comparisonWindowDays) derniers jours aux \(progression.comparisonWindowDays) jours précédents. \(improving) exercices en hausse. \(stableSummary). \(declining) en baisse. \(comparableLabel)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("TRAJECTOIRE FORCE")
                        .font(.appMicro.weight(.bold))
                        .tracking(2)
                        .foregroundColor(Color.domainAccent(.training))
                }
                Spacer()
                StatsGlossaryButton(entry: .exosComparables)
            }

            Text(verdict)
                .font(.appHeadline.weight(.bold))
                .foregroundColor(.appTextPrimary)

            Text("\(progression.comparisonWindowDays) derniers jours vs \(progression.comparisonWindowDays) jours précédents")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)

            AccessibilityStack(spacing: 12) {
                metric(value: improving, label: "En hausse", color: .appSuccess)
                metric(value: stable, label: "Stables", color: .appTextSecondary)
                metric(value: declining, label: "En baisse", color: .appDanger)
            }
            .fixedSize(horizontal: false, vertical: true)   // Lecteur : trois écrans de même hauteur

            Text(comparableLabel)
                .font(.appMicro.weight(.semibold))
                .foregroundColor(.appTextMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.appCardInsetV)
        .modifier(ForceHeroCardChrome())
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func metric(value: Int, label: String, color: Color) -> some View {
        StatsReadout(value: "\(value)", label: label, valueColor: color, size: 28, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(value)")
                    .themeTitle(size: 22).font(.appTitle.weight(.bold))
                    .foregroundColor(color)
                Text(label)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Fond de la Trajectoire force : fenêtre si le thème en a, sinon fond appCard + filet d'origine.
private struct ForceHeroCardChrome: ViewModifier {
    func body(content: Content) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            content.glassCard(windowTitle: "Trajectoire force")
        } else {
            content
                .background(Color.appCard)
                .overlay(
                    RoundedRectangle(cornerRadius: .appCardRadius)
                        .stroke(Color.appSeparator, lineWidth: CGFloat.appHairline)
                )
                .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        }
    }
}

struct StatsStrengthProgressionSection: View {
    let comparisons: [StatsProgressionComparison]
    let comparisonWindowDays: Int
    /// Exercices déjà présents dans StatsMoversView (top movers hero). On les
    /// retire de la section "en hausse" ici pour éviter le double affichage ;
    /// la section reste intitulée "AUSSI EN HAUSSE" pour signaler le lien.
    /// Vide par défaut = pas de filtre (ex. appel hors Force tab).
    var moverExerciseNames: Set<String> = []
    var onSelectExercise: ((String) -> Void)? = nil
    @State private var isShowingAllProgressionRows = false
    private let compactRowLimit = 10
    private var normalizedMoverSet: Set<String> {
        Set(moverExerciseNames.map(statsNormalizedExerciseName))
    }
    private var improving: [StatsProgressionComparison] {
        comparisons.filter {
            $0.status == .improving
            && !normalizedMoverSet.contains(statsNormalizedExerciseName($0.exerciseName))
        }
    }
    private var stable: [StatsProgressionComparison] { comparisons.filter { $0.status == .stable } }
    private var declining: [StatsProgressionComparison] { comparisons.filter { $0.status == .declining } }
    private var insufficient: [StatsProgressionComparison] { comparisons.filter { $0.status == .insufficientData } }
    private var other: [StatsProgressionComparison] {
        comparisons.filter {
            if case .unknown(_) = $0.status { return true }
            return false
        }
    }
    private var totalRowCount: Int {
        improving.count + stable.count + declining.count + insufficient.count + other.count
    }
    private var remainingRowCount: Int { max(totalRowCount - compactRowLimit, 0) }
    private var expansionLabel: String {
        if isShowingAllProgressionRows { return "Réduire la liste" }
        if remainingRowCount == 1 { return "Voir 1 autre exercice" }
        return "Voir les \(remainingRowCount) autres exercices"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("DÉTAIL PAR EXERCICE — 1RM ESTIMÉ")
                        .font(.appMicro.weight(.bold))
                        .tracking(2)
                        .foregroundColor(.appTextMuted)
                }
                Spacer()
                StatsGlossaryButton(entry: .e1rm)
            }
            Text("\(comparisonWindowDays) derniers jours vs \(comparisonWindowDays) jours précédents")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)

            if comparisons.isEmpty {
                Text("Pas encore assez de données comparables.").font(.appBody).foregroundColor(.appTextSecondary)
            } else {
                group(normalizedMoverSet.isEmpty ? "EN HAUSSE" : "AUSSI EN HAUSSE",
                      comparisons: visibleRows(in: improving, after: 0))
                group("STABLE", comparisons: visibleRows(in: stable, after: improving.count))
                group("EN BAISSE", comparisons: visibleRows(in: declining, after: improving.count + stable.count))
                group("DONNÉES INSUFFISANTES", comparisons: visibleRows(in: insufficient, after: improving.count + stable.count + declining.count))
                group("DONNÉES DISPONIBLES", comparisons: visibleRows(in: other, after: improving.count + stable.count + declining.count + insufficient.count))

                if remainingRowCount > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isShowingAllProgressionRows.toggle()
                        }
                    } label: {
                        HStack {
                            Text(expansionLabel)
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(.appTextSecondary)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        isShowingAllProgressionRows
                            ? "Réduire la progression par exercice aux 10 premiers exercices"
                            : "Afficher \(remainingRowCount) exercice\(remainingRowCount == 1 ? "" : "s") supplémentaire\(remainingRowCount == 1 ? "" : "s")"
                    )
                }
            }
        }
        .padding(.appCardInsetV).statsCard(windowTitle: "Détail par exercice — 1RM estimé")
        .padding(.horizontal, .appPagePadding)
    }

    private func visibleRows(
        in group: [StatsProgressionComparison],
        after precedingRowCount: Int
    ) -> [StatsProgressionComparison] {
        guard !isShowingAllProgressionRows else { return group }
        return Array(group.prefix(max(compactRowLimit - precedingRowCount, 0)))
    }

    @ViewBuilder private func group(_ title: String, comparisons: [StatsProgressionComparison]) -> some View {
        if !comparisons.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.appMicro.weight(.bold)).tracking(1.5).foregroundColor(.appTextMuted)
                ForEach(comparisons, id: \.exerciseName) { comparison in
                    StatsStrengthComparisonRow(comparison: comparison) { onSelectExercise?(comparison.exerciseName) }
                    if comparison.exerciseName != comparisons.last?.exerciseName { Divider().overlay(Color.appSeparator) }
                }
            }
        }
    }
}

struct StatsStrengthComparisonRow: View {
    let comparison: StatsProgressionComparison
    var onSelect: (() -> Void)? = nil
    private var statusLabel: String {
        switch comparison.status { case .improving: return "En hausse"; case .stable: return "Stable"; case .declining: return "En baisse"; case .insufficientData: return "Données insuffisantes"; case .unknown: return "Données disponibles" }
    }
    private var statusColor: Color {
        switch comparison.status { case .improving: return .appSuccess; case .declining: return .appDanger; case .stable: return .appTextSecondary; case .insufficientData, .unknown: return .appTextMuted }
    }
    private var reason: String? {
        guard case .insufficientData = comparison.status, let reason = comparison.insufficiencyReason else { return nil }
        switch reason { case .nonComparableTrackingType: return "Type de suivi non comparable"; case .noValidExposure: return "Aucune exposition valide"; case .insufficientBaselineExposures: return "Historique de référence insuffisant"; case .insufficientRecentExposures: return "Pas assez d’expositions récentes"; case .insufficientBothWindows: return "Historique insuffisant sur les deux périodes"; case .invalidBaseline: return "Référence non comparable"; case .unknown: return "Historique insuffisant" }
    }
    private var deltaLabel: String? {
        guard let delta = comparison.relativeDelta else { return nil }
        if abs(delta) < 0.0005 { return "0,0 %" }
        return String(format: "%+.1f", delta * 100).replacingOccurrences(of: ".", with: ",") + " %"
    }
    private var exposureLabel: String {
        let previous = comparison.baselineExposureCount == 1 ? "séance préc." : "séances préc."
        let recent = comparison.recentExposureCount == 1 ? "récente" : "récentes"
        return "\(comparison.baselineExposureCount) \(previous) · \(comparison.recentExposureCount) \(recent)"
    }
    private var accessibilitySummary: String {
        var parts = [comparison.exerciseName, statusLabel]
        if let baseline = comparison.baselineBestE1RM, let recent = comparison.recentBestE1RM {
            parts.append("1RM estimé, \(UnitSettings.shared.format(baseline, decimals: 0)) précédemment, \(UnitSettings.shared.format(recent, decimals: 0)) récemment")
        } else if let recent = comparison.recentBestE1RM {
            parts.append("1RM estimé récent, \(UnitSettings.shared.format(recent, decimals: 0))")
        } else if let baseline = comparison.baselineBestE1RM {
            parts.append("1RM estimé précédent, \(UnitSettings.shared.format(baseline, decimals: 0))")
        }
        if let delta = comparison.relativeDelta {
            let value = String(format: "%.1f", abs(delta * 100)).replacingOccurrences(of: ".", with: ",")
            if delta > 0 {
                parts.append("Hausse de \(value) pour cent")
            } else if delta < 0 {
                parts.append("Baisse de \(value) pour cent")
            } else {
                parts.append("Aucun écart en pourcentage")
            }
        }
        if let reason { parts.append(reason) }
        parts.append(exposureLabel.replacingOccurrences(of: " · ", with: ", "))
        return parts.joined(separator: ". ") + "."
    }
    var body: some View {
        Button(action: { onSelect?() }) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text(comparison.exerciseName).font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary).lineLimit(1); Spacer(minLength: 6); Text(statusLabel).font(.appCaption.weight(.semibold)).foregroundColor(statusColor) }

                if let baseline = comparison.baselineBestE1RM, let recent = comparison.recentBestE1RM {
                    Text("1RM ESTIMÉ")
                        .font(.appMicro.weight(.semibold))
                        .tracking(1)
                        .foregroundColor(.appTextMuted)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(UnitSettings.shared.format(baseline, decimals: 0)) → \(UnitSettings.shared.format(recent, decimals: 0))")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                        Spacer(minLength: 6)
                        if let deltaLabel {
                            Text(deltaLabel)
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(statusColor)
                        }
                    }
                } else if let recent = comparison.recentBestE1RM {
                    estimatedValue(label: "1RM ESTIMÉ RÉCENT", value: recent)
                } else if let baseline = comparison.baselineBestE1RM {
                    estimatedValue(label: "1RM ESTIMÉ PRÉCÉDENT", value: baseline)
                }

                if let reason { Text(reason).font(.appMicro).foregroundColor(.appTextSecondary) }
                Text(exposureLabel).font(.appMicro).foregroundColor(.appTextMuted)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("Ouvre l’historique de l’exercice")
    }

    private func estimatedValue(label: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.appMicro.weight(.semibold))
                .tracking(1)
                .foregroundColor(.appTextMuted)
            Text(UnitSettings.shared.format(value, decimals: 0))
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextPrimary)
        }
    }
}

// MARK: - Top Movers avec sparkline 12 sem
// Composant Force : chaque mover = nom + mini-sparkline 12 semaines + delta en gros.
// Série lue depuis cockpit.progression.topMoversSeries (backend e799aec,
// source complète strength_exposures, zéro troncature contrairement à
// weights.history limited à 20 entries).
struct StatsMoversView: View {
    let movers: [StatsProgressionComparison]
    let series: [String: [StatsMoverE1RMPoint]]
    @ObservedObject private var units = UnitSettings.shared

    var body: some View {
        if !movers.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !AppTheme.shared.identity.hasWindowBar {
                        Text("PROGRESSIONS SUR 12 SEMAINES")
                            .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                    }
                    Spacer()
                    StatsGlossaryButton(entry: .e1rm)
                }
                Text("Classé par hausse du 1RM estimé.")
                    .font(.appCaption).foregroundColor(.appTextSecondary)
                ForEach(Array(movers.enumerated()), id: \.element.exerciseName) { index, mover in
                    moverRow(mover)
                    if index < movers.count - 1 {
                        Divider().overlay(Color.appSeparator)
                    }
                }
            }
            .padding(16).glassCard(windowTitle: "Progressions sur 12 semaines")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
        }
    }

    @ViewBuilder
    private func moverRow(_ mover: StatsProgressionComparison) -> some View {
        let points = series[mover.exerciseName] ?? []
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(mover.exerciseName)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(1)
                if points.count >= 2 {
                    sparkline(points: points, color: deltaColor(for: mover.status))
                        .frame(height: 24)
                } else if let recent = mover.recentBestE1RM {
                    Text(units.format(recent, decimals: 0))
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let delta = mover.relativeDelta {
                    Text("\(delta >= 0 ? "+" : "")\(Int((delta * 100).rounded())) %")
                        .themeTitle(size: 22).font(.appTitle)
                        .foregroundColor(deltaColor(for: mover.status))
                        .lineLimit(1)
                        .monospacedDigit()
                }
                if let recent = mover.recentBestE1RM, let baseline = mover.baselineBestE1RM {
                    Text("\(units.format(baseline, decimals: 0)) → \(units.format(recent, decimals: 0))")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                        .monospacedDigit()
                }
            }
        }
    }

    /// Status drive la couleur du delta ET du trait de sparkline. Backend garantit
    /// improving-only dans top_movers aujourd'hui (progression_comparison.py:320),
    /// mais le switch complet reste robuste si la vue est réutilisée ailleurs ou
    /// si le filtre backend s'élargit un jour. Jamais vert sur delta négatif.
    private func deltaColor(for status: StatsProgressionStatus) -> Color {
        switch status {
        case .improving:                       return .statusGreen
        case .declining:                       return .forge
        case .stable, .insufficientData,
             .unknown:                         return .appTextSecondary
        }
    }

    private func sparkline(points: [StatsMoverE1RMPoint], color: Color) -> some View {
        let dated = points.compactMap { p -> (date: Date, value: Double)? in
            guard let d = DateFormatter.isoDate.date(from: p.date) else {
                // Backend émet des ISO YYYY-MM-DD stricts. Un fail = contrat
                // rompu — crash loud en DEBUG, silent compactMap en release.
                assertionFailure("StatsMoversView: date mover non parsable \(p.date)")
                return nil
            }
            return (d, p.bestE1RM)
        }
        return Chart(dated, id: \.date) { entry in
            LineMark(
                x: .value("Date", entry.date),
                y: .value("e1RM", entry.value)
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.8))
            .interpolationMethod(.monotone)
            PointMark(
                x: .value("Date", entry.date),
                y: .value("e1RM", entry.value)
            )
            .foregroundStyle(color)
            .symbolSize(6)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .oscilloscopePlot()
    }

    private var accessibilityLabel: String {
        let count = movers.count
        let header = count == 1 ? "1 top mover sur 12 semaines." : "\(count) top movers sur 12 semaines."
        let details = movers.map { m -> String in
            let delta = (m.relativeDelta ?? 0) * 100
            let pct = Int(delta.rounded())
            let recent = m.recentBestE1RM.map { "\(Int($0.rounded())) \(units.label)" } ?? "—"
            return "\(m.exerciseName), \(pct >= 0 ? "+" : "")\(pct) pour cent, 1RM estimé récent \(recent)"
        }.joined(separator: ". ")
        return "\(header) \(details)."
    }
}

// MARK: - PR Timeline (shared Vue d'ensemble compact + Force full)
// Composant unique pour les 2 call sites PR (StatsPRTimelineView). Si recentPRs
// est vide, affiche "Dernier PR : <exo>, il y a N jours" via lastPR (source
// serveur /api/pr-tracker, backend commit 5c1d916). Formatage via UnitSettings.
struct StatsPRTimelineView: View {
    let prs: [RecentPR]
    let lastPR: LastPROverall?
    let compact: Bool
    @ObservedObject private var units = UnitSettings.shared

    private static let fmt = DateFormatter.isoDate
    private let windowDays = 30

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            header
            if !prs.isEmpty {
                countLine
                timeline
                if !compact { detailList }
            } else if let last = lastPR {
                emptyWithLast(last)
            } else {
                Text("Pas assez de données — accumule 2+ séances par exercice pour tracker tes PRs.")
                    .font(.appCaption).foregroundColor(.appTextSecondary)
            }
        }
        .padding(16).glassCard(windowTitle: "Records récents")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !AppTheme.shared.identity.hasWindowBar {
                Text("RECORDS RÉCENTS")
                    .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
            }
            Text("\(windowDays) JOURS")
                .font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
            Spacer()
            StatsGlossaryButton(entry: .pr)
        }
    }

    @ViewBuilder private var countLine: some View {
        if compact {
            Text(prs.count == 1 ? "1 PR sur 30 jours" : "\(prs.count) PR sur 30 jours")
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextPrimary)
        } else {
            StatsReadout(value: "\(prs.count)", label: "PR sur 30 jours") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(prs.count)")
                        .themeTitle(size: 42).font(.appHero).foregroundColor(.appTextPrimary)
                    Text("PR SUR 30 JOURS")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextSecondary)
                }
            }
        }
    }

    private var timeline: some View {
        GeometryReader { geo in
            ZStack(alignment: .center) {
                Rectangle()
                    .fill(Color.appSurfaceInset)
                    .frame(height: 2)
                ForEach(prs) { pr in
                    let x = positionX(for: pr.date, totalWidth: geo.size.width)
                    Circle()
                        .fill(Color.forge)
                        .frame(width: 10, height: 10)
                        .offset(x: x - geo.size.width / 2)
                }
                HStack {
                    Text("J-\(windowDays)")
                    Spacer()
                    Text("Aujourd'hui")
                }
                .font(.appMicro).foregroundColor(.appTextMuted)
                .offset(y: 14)
            }
        }
        .frame(height: 28)
    }

    @ViewBuilder private var detailList: some View {
        if case .playlist = AppTheme.shared.identity.listStyle {
            playlist
        } else {
            standardDetailList
        }
    }

    /// Lecteur (listStyle .playlist) : records numérotés, plus récent en tête, valeur et date à droite.
    private var playlist: some View {
        VStack(spacing: 0) {
            ForEach(Array(prs.sorted { $0.date > $1.date }.enumerated()), id: \.element.id) { index, pr in
                // Date sous le nom : à 320 pt, nom + valeur + date sur une ligne tronquaient le nom.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("\(index + 1). \(pr.name)")
                            .foregroundColor(.appTextPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text(units.format(pr.est1RM, decimals: 0))
                            .foregroundColor(Color.forge)
                            .fixedSize()
                    }
                    .font(.themeNumber(13))
                    Text(formattedDate(pr.date))
                        .font(.themeNumber(11))
                        .foregroundColor(.appTextSecondary)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
    }

    private var standardDetailList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(prs.sorted { $0.date > $1.date }) { pr in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(pr.name)
                        .font(.appLabel).foregroundColor(.appTextPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text(units.format(pr.est1RM, decimals: 0))
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .monospacedDigit()
                    Text(formattedDate(pr.date))
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                }
            }
        }
    }

    private func emptyWithLast(_ last: LastPROverall) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Aucun PR sur 30 jours")
                .font(compact ? .appLabel.weight(.semibold) : .appHeadline.weight(.semibold))
                .foregroundColor(.appTextPrimary)
            Text("Dernier : \(last.name) · \(units.format(last.est1RM, decimals: 0)) · \(formattedDate(last.date))")
                .font(.appCaption).foregroundColor(.appTextSecondary)
        }
    }

    private func positionX(for isoDate: String, totalWidth: CGFloat) -> CGFloat {
        guard let date = Self.fmt.date(from: isoDate) else { return totalWidth }
        let days = Calendar.mtl.dateComponents([.day], from: date, to: DisplayClock.now).day ?? 0
        let clamped = max(0, min(windowDays, days))
        return totalWidth * (1 - CGFloat(clamped) / CGFloat(windowDays))
    }

    private func formattedDate(_ rawDate: String) -> String {
        guard let date = Self.fmt.date(from: rawDate) else { return rawDate }
        let cal = Calendar.mtl
        if cal.isDateInToday(date) { return "aujourd'hui" }
        if cal.isDateInYesterday(date) { return "hier" }
        let days = cal.dateComponents([.day], from: date, to: DisplayClock.now).day ?? 0
        return "il y a \(days) j"
    }

    private var accessibilityLabel: String {
        if prs.isEmpty, let last = lastPR {
            return "Records récents. Aucun PR sur 30 jours. Dernier record : \(last.name), \(Int(last.est1RM.rounded())) \(units.label), \(formattedDate(last.date))."
        }
        if prs.isEmpty { return "Records récents. Pas assez de données." }
        let base = "\(prs.count) records sur \(windowDays) jours."
        let detail = prs.sorted { $0.date > $1.date }
            .map { "\($0.name), \(Int($0.est1RM.rounded())) \(units.label), \(formattedDate($0.date))" }
            .joined(separator: ". ")
        return base + " " + detail
    }
}

// MARK: - Stats Tab Bar
struct StatsTabBar: View {
    @Binding var selectedTab: StatsTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if AppTheme.shared.identity.tabBarStyle == .transport {
            transportBar
        } else {
            standardBar
        }
    }

    /// Lecteur : rangée de boutons de transport en relief (remplissage et biseau du bouton du thème), l'actif enfoncé
    /// (biseau inversé, dégradé retourné) avec son voyant allumé. Réduire les animations : bascule sans ressort.
    private var transportBar: some View {
        let button = AppTheme.shared.identity.button
        let radius = button.radius ?? 3
        return HStack(spacing: 4) {
            ForEach(StatsTab.allCases) { tab in
                let on = selectedTab == tab
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3)) { selectedTab = tab }
                } label: {
                    VStack(spacing: 3) {
                        Circle()
                            .fill(on ? Color.appTextPrimary : Color.appSurfaceInset)
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                        Image(systemName: tab.systemImage)
                            .font(.appLabel)
                        Text(tab.title)
                            .font(.appMicro.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundColor(button.ink ?? .onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(transportFill(button.fill, pressed: on))
                    .overlay { ThemeBevelView(bevel: button.bevel, pressed: on, cornerRadius: radius) }
                    .clipShape(RoundedRectangle(cornerRadius: radius))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.accessibilityLabel)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
    }

    @ViewBuilder private func transportFill(_ fill: ThemeButton.Fill, pressed: Bool) -> some View {
        switch fill {
        case .accent: Color.forge
        case .color(let color): color
        case .gradient(let g):
            LinearGradient(colors: pressed ? g.colors.reversed() : g.colors, startPoint: .top, endPoint: .bottom)
        }
    }

    private var standardBar: some View {
        HStack(spacing: 0) {
            ForEach(StatsTab.allCases) { tab in
                Button {
                    withAnimation(.spring(response: 0.3)) { selectedTab = tab }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.appLabel.weight(selectedTab == tab ? .bold : .regular))
                        Text(tab.title)
                            .font(.appMicro.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundColor(selectedTab == tab ? Color.domainAccent(.training) : Color.appTextSecondary)
                    .background(selectedTab == tab ? Color.appSurfaceInset : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: .appCardRadius / 2))
                }
                .accessibilityLabel(tab.accessibilityLabel)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
    }
}

// MARK: - Period Picker
struct PeriodPicker: View {
    @Binding var selected: StatsPeriod

    var body: some View {
        HStack(spacing: 8) {
            ForEach(StatsPeriod.allCases, id: \.self) { p in
                Button {
                    withAnimation(.spring(response: 0.25)) { selected = p }
                } label: {
                    Text(p.rawValue)
                        .font(.appCaption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(selected == p ? Color.forge : Color.appSurfaceInset)
                        .foregroundColor(selected == p ? Color.onAccent : Color.appTextSecondary)
                        .clipShape(Capsule())
                }
            }
            Spacer()
        }
    }
}

// MARK: - Smart Insights Banner
// MARK: - Adherence Rings Card

// MARK: - Ma semaine (en tête de la Vue d'ensemble)
//
// Deux dimensions motivation :
//  a) semaine courante vs semaine passée AU MÊME JOUR — volume cumulé + séances
//  b) avancement vs objectif de la semaine — slots faits / prévus + volume fait / ref
//
// Source unique : trainingLoad.daily (backend cockpit, mêmes filtres que weekly).
// Zéro somme locale d'exerciseVolume. Semaines deload détectées via daily.isDeload.
struct StatsMySevenDaysCard: View {
    let trainingLoad: StatsCockpitTrainingLoad
    let sessions: [String: SessionEntry]
    let plan: DashboardPlan?

    private static let isoCal: Calendar = {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: "America/Montreal") ?? .current
        return cal
    }()
    private static let fmt = DateFormatter.isoDate

    // ── Fenêtres ─────────────────────────────────────────────────────────────

    private var monday: Date { thisMonday() }
    private var mondayStr: String { Self.fmt.string(from: monday) }
    private var sundayStr: String { Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: 6, to: monday) ?? monday) }
    private var prevMondayStr: String { Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: -7, to: monday) ?? monday) }
    private var todayIdx: Int { // 0 = Lun … 6 = Dim, borné à 6
        let w = Self.isoCal.component(.weekday, from: DisplayClock.now)
        return (w + 5) % 7
    }

    private func thisMonday() -> Date {
        let today = DisplayClock.now
        var comps = Self.isoCal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
        comps.weekday = 2
        return Self.isoCal.date(from: comps) ?? today
    }

    // ── Courbes cumulées ─────────────────────────────────────────────────────

    private struct Point: Identifiable {
        let id: String   // "cur-0", "prev-3"
        let series: String
        let dayIdx: Int
        let volume: Double
    }

    private func cumulative(from startStr: String, upTo endIdx: Int) -> [(dayIdx: Int, volume: Double)] {
        guard let start = Self.fmt.date(from: startStr) else { return [] }
        var running = 0.0
        var out: [(Int, Double)] = []
        for i in 0...endIdx {
            let d = Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: i, to: start) ?? start)
            running += trainingLoad.daily.first(where: { $0.date == d })?.tonnage.value ?? 0
            out.append((i, running))
        }
        return out
    }

    private var currentCurve: [(dayIdx: Int, volume: Double)] { cumulative(from: mondayStr, upTo: todayIdx) }
    private var previousCurve: [(dayIdx: Int, volume: Double)] { cumulative(from: prevMondayStr, upTo: 6) }

    /// Tonnage du jour (pas cumulatif) sur une fenêtre démarrant à `startStr`.
    /// Pas de barre future : on borne à `endIdx` (todayIdx pour cette sem).
    private func daily(from startStr: String, upTo endIdx: Int) -> [(dayIdx: Int, volume: Double)] {
        guard let start = Self.fmt.date(from: startStr) else { return [] }
        var out: [(Int, Double)] = []
        for i in 0...endIdx {
            let d = Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: i, to: start) ?? start)
            let v = trainingLoad.daily.first(where: { $0.date == d })?.tonnage.value ?? 0
            out.append((i, v))
        }
        return out
    }

    private var currentDaily: [(dayIdx: Int, volume: Double)] { daily(from: mondayStr, upTo: todayIdx) }
    private var previousDaily: [(dayIdx: Int, volume: Double)] { daily(from: prevMondayStr, upTo: 6) }

    /// Barres jour-par-jour. Une paire par jour (cette sem / sem passée)
    /// qui n'a plus l'ambiguïté des courbes cumulatives croisées.
    private var chartPoints: [Point] {
        var all: [Point] = []
        for (i, v) in currentDaily  { all.append(.init(id: "cur-\(i)",  series: "Cette semaine",   dayIdx: i, volume: v)) }
        for (i, v) in previousDaily { all.append(.init(id: "prev-\(i)", series: "Semaine passée",  dayIdx: i, volume: v)) }
        return all
    }

    // ── Deload (semaine courante / passée) ───────────────────────────────────

    private func anyDeload(from startStr: String, days: Int = 7) -> Bool {
        guard let start = Self.fmt.date(from: startStr) else { return false }
        for i in 0..<days {
            let d = Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: i, to: start) ?? start)
            if trainingLoad.daily.first(where: { $0.date == d })?.isDeload == true { return true }
        }
        return false
    }

    private var isCurrentDeload: Bool { anyDeload(from: mondayStr, days: todayIdx + 1) }
    private var isPreviousDeload: Bool { anyDeload(from: prevMondayStr) }

    // ── Référence 4 semaines ─────────────────────────────────────────────────

    private struct WeekRef { let tonnage: Double; let sessions: Int }

    /// Détecte si une semaine ISO (weekStart "YYYY-MM-DD") a au moins un jour en deload.
    private func weekIsDeload(_ weekStart: String) -> Bool { anyDeload(from: weekStart) }

    private var reference: (volume: Double, sessions: Double)? {
        let completeNonDeload = trainingLoad.weekly
            .filter { !$0.isPartial && !weekIsDeload($0.weekStart) }
            .sorted { $0.weekStart > $1.weekStart }   // plus récentes en premier
        guard completeNonDeload.count >= 2 else { return nil }
        let last4 = Array(completeNonDeload.prefix(4))
        let vols = last4.compactMap { $0.tonnage.value }
        let sess = last4.map { Double($0.sessionCount) }
        guard !vols.isEmpty else { return nil }
        return (volume: vols.reduce(0, +) / Double(vols.count),
                sessions: sess.reduce(0, +) / Double(sess.count))
    }

    // ── Séances prévues / faites ─────────────────────────────────────────────

    private var plannedSlotsThisWeek: Int {
        guard let plan else { return 0 }
        // Semaine effective courante (lun → dim) : un changement daté compte ici aussi.
        if let week = plan.programme.effective_week {
            return week.days.prefix(7).reduce(0) { acc, day in
                acc + (isActive(day.morning.session) ? 1 : 0) + (isActive(day.evening.session) ? 1 : 0)
            }
        }
        return TrainingDoctrine.dayNames.reduce(0) { acc, day in
            let am = plan.programme.schedule[day]
            let pm = plan.eveningSchedule[day]
            return acc
                + (isActive(am) ? 1 : 0)
                + (isActive(pm) ? 1 : 0)
        }
    }

    private func isActive(_ name: String?) -> Bool {
        guard let name, !name.isEmpty, name.lowercased() != "repos" else { return false }
        return true
    }

    private var doneSlotsThisWeek: Int {
        var total = 0
        for i in 0...todayIdx {
            let d = Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: i, to: monday) ?? monday)
            total += sessions[d]?.sessionCount ?? 0
        }
        return total
    }

    private var doneSlotsPrevWeek: Int {
        var total = 0
        for i in 0...todayIdx {
            let d = Self.fmt.string(from: Self.isoCal.date(byAdding: .day, value: i, to: Self.isoCal.date(byAdding: .day, value: -7, to: monday) ?? monday) ?? monday)
            total += sessions[d]?.sessionCount ?? 0
        }
        return total
    }

    // ── Delta volume au même jour ────────────────────────────────────────────

    private var currentVolumeToday: Double { currentCurve.last?.volume ?? 0 }
    private var previousVolumeSameDay: Double {
        previousCurve.first(where: { $0.dayIdx == todayIdx })?.volume ?? 0
    }
    private var volumeDelta: Double { currentVolumeToday - previousVolumeSameDay }

    // ── UI ───────────────────────────────────────────────────────────────────

    private var dateRangeLabel: String {
        let sun = Self.isoCal.date(byAdding: .day, value: 6, to: monday) ?? monday
        let f = DateFormatter(); f.dateFormat = "d MMM"; f.locale = Locale(identifier: "fr_CA")
        return "\(f.string(from: monday)) → \(f.string(from: sun))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .firstTextBaseline) {
                if !AppTheme.shared.identity.hasWindowBar {
                    Text("MA SEMAINE")
                        .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextMuted)
                }
                Spacer()
                Text(dateRangeLabel)
                    .font(.appCaption).foregroundColor(.appTextSecondary)
            }

            // Chiffre clé + delta au même jour — même formatage que l'onglet
            // Charge (nombre groupé par espace insécable + label unité).
            VStack(alignment: .leading, spacing: 4) {
                StatsReadout(value: UnitSettings.shared.formatTonnage(currentVolumeToday), label: "Volume cette semaine") {
                    Text(UnitSettings.shared.formatTonnage(currentVolumeToday))
                        .themeTitle(size: 42).font(.appHero).foregroundColor(.appTextPrimary)
                        .lineLimit(1)
                }
                deltaLine
            }

            if isCurrentDeload {
                Label("Semaine de décharge — volume réduit volontairement",
                      systemImage: "arrow.down.circle.fill")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.statusBlue)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.statusBlue.opacity(0.1))
                    .overlay(Capsule().stroke(Color.statusBlue.opacity(0.3), lineWidth: 1))
                    .clipShape(Capsule())
            }

            HStack(spacing: 14) {
                legendDot(color: currentWeekColor, label: "Cette semaine")
                legendDot(color: previousWeekColor, label: "Semaine passée")
                Spacer()
            }
            chart
                .frame(height: 120)

            // Jauges fait/prévu
            VStack(spacing: 10) {
                gauge(label: "Séances",
                      subtitle: plan != nil && plannedSlotsThisWeek > 0
                          ? "\(doneSlotsThisWeek) \(doneSlotsThisWeek <= 1 ? "séance faite" : "séances faites") · \(plannedSlotsThisWeek) \(plannedSlotsThisWeek <= 1 ? "prévue" : "prévues") cette semaine"
                          : nil,
                      done: Double(doneSlotsThisWeek),
                      target: Double(max(plannedSlotsThisWeek, 1)),
                      targetAvailable: plan != nil && plannedSlotsThisWeek > 0,
                      format: { String(Int($0.rounded())) })
                if let ref = reference {
                    gauge(label: "Volume",
                          subtitle: "\(UnitSettings.shared.formatTonnage(currentVolumeToday)) sur une semaine habituelle de ~\(UnitSettings.shared.formatTonnage(ref.volume))",
                          done: currentVolumeToday,
                          target: ref.volume,
                          targetAvailable: true,
                          format: { UnitSettings.shared.formatTonnage($0) })
                } else {
                    Text("Référence volume disponible après 2 semaines complètes")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }
        }
        .padding(.appCardInsetV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .statsCard(windowTitle: "Ma semaine")
        .padding(.horizontal, .appPagePadding)
    }

    @ViewBuilder private var deltaLine: some View {
        if previousVolumeSameDay <= 0 {
            Text("Pas de référence au même jour")
                .font(.appCaption).foregroundColor(.appTextSecondary)
        } else {
            let diff = volumeDelta
            let color: Color = diff >= 0 ? .statusGreen : .forge
            HStack(spacing: 4) {
                Image(systemName: diff >= 0 ? "arrow.up" : "arrow.down").font(.appCaption)
                Text("\(UnitSettings.shared.formatTonnage(abs(diff))) vs la semaine passée au même jour")
                    .font(.appCaption)
            }
            .foregroundColor(color)
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.appMicro.weight(.semibold)).foregroundColor(.appTextSecondary)
        }
    }

    @ViewBuilder private var chart: some View {
        Chart(chartPoints) { pt in
            BarMark(
                x: .value("Jour", TrainingDoctrine.dayNames[pt.dayIdx]),
                y: .value("Volume", pt.volume)
            )
            .foregroundStyle(by: .value("Semaine", pt.series))
            .position(by: .value("Semaine", pt.series))
            .cornerRadius(2)
            .annotation(position: .overlay, alignment: .top, spacing: 0) {
                OscilloscopeCrest(visible: pt.volume > 0)
            }
        }
        .chartXScale(domain: TrainingDoctrine.dayNames)
        .chartForegroundStyleScale([
            "Cette semaine":  currentWeekColor,
            "Semaine passée": previousWeekColor,
        ])
        .chartLegend(.hidden)
        .chartYAxis { AxisMarks(position: .leading) { _ in
            AxisGridLine().foregroundStyle(AppTheme.shared.identity.oscilloscope?.grid ?? Color.appTextSecondary)
            AxisValueLabel().font(statsAxisFont(.appMicro)).foregroundStyle(Color.appTextSecondary)
        }}
        .chartXAxis { AxisMarks(values: TrainingDoctrine.dayNames) { _ in
            AxisValueLabel().font(statsAxisFont(.appMicro)).foregroundStyle(Color.appTextSecondary)
        }}
        .oscilloscopePlot()
    }

    /// Cette semaine / semaine passée : tracé principal / de comparaison en oscilloscope, sinon accent / gris.
    private var currentWeekColor: Color { AppTheme.shared.identity.oscilloscope?.trace ?? .forge }
    private var previousWeekColor: Color {
        AppTheme.shared.identity.oscilloscope?.traceDim ?? Color.appTextSecondary.opacity(0.45)
    }

    @ViewBuilder private func gauge(label: String, subtitle: String?, done: Double, target: Double,
                                    targetAvailable: Bool, format: (Double) -> String) -> some View {
        let pct = targetAvailable && target > 0 ? min(done / target, 1.5) : 0
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.appCaption.weight(.semibold)).foregroundColor(.appTextSecondary)
                Spacer()
                if targetAvailable {
                    Text("\(Int((done / target * 100).rounded())) %")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(done >= target ? .statusGreen : .appTextSecondary)
                } else {
                    Text(format(done)).font(.appCaption).foregroundColor(.appTextPrimary)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.appTextSecondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.forge)
                        .frame(width: targetAvailable ? geo.size.width * CGFloat(min(pct, 1.0)) : 0)
                }
            }
            .frame(height: 6)
        }
    }
}

// MARK: - Glossaire ⓘ (popover partagé entre onglets Stats)

enum StatsGlossary {
    case e1rm, pr, mevMrv, tonnage, volumeEffectif, acwr, exosComparables

    var title: String {
        switch self {
        case .e1rm: return "1RM estimé (e1RM)"
        case .pr: return "PR (Personal Record)"
        case .mevMrv: return "MEV / MRV"
        case .tonnage: return "Tonnage"
        case .volumeEffectif: return "Volume effectif"
        case .acwr: return "Ratio charge récente / référence"
        case .exosComparables: return "Exercices comparables"
        }
    }

    var body: String {
        switch self {
        case .e1rm:
            return "Charge théorique que tu lèverais pour 1 rep max, calculée depuis tes séries normales (formule d’Epley). Évite de tester un vrai 1RM."
        case .pr:
            return "Personal Record : meilleure charge jamais soulevée sur un exercice, exprimée en 1RM estimé équivalent."
        case .mevMrv:
            return "MEV = volume minimum pour progresser. MRV = maximum avant surcharge. Entre les deux = zone productive."
        case .tonnage:
            return "Poids × reps additionnés sur chaque série. Mesure le travail mécanique total."
        case .volumeEffectif:
            return "Séries par semaine = séries directes + 50 % des séries indirectes. Le facteur 0,5 est une convention d’estimation (pas une mesure exacte). Les jours de décharge sont exclus."
        case .acwr:
            return "Charge des 7 derniers jours ÷ moyenne des 28 derniers. Au-dessus de 1,3, ta charge monte plus vite que ton habitude ; en dessous de 0,8, elle baisse."
        case .exosComparables:
            return "Exercices avec au moins 2 séances dans la fenêtre récente ET 2 dans la fenêtre précédente. Les autres sont ignorés faute de base de comparaison."
        }
    }
}

/// Verdict et détail de la Trajectoire Force. Source unique appelée par la
/// carte résumé Vue d'ensemble (`StatsForceSummaryRow`) ET par le hero
/// `StatsForceProgressionHero` dans l'onglet Force. Même entrée → même titre.
enum StatsForceVerdict {
    static func title(up: Int, down: Int) -> String {
        if up > down + 1 { return "Force en progression" }
        if down > up + 1 { return "Force en recul" }
        return "Force stable"
    }

    static func detail(up: Int, down: Int, stable: Int) -> String {
        "\(up) progressent · \(down) reculent · \(stable) stables"
    }
}

struct StatsGlossaryButton: View {
    let entry: StatsGlossary
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "info.circle")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Comment lire : \(entry.title)")
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.title)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text(entry.body)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: 280)
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Overview Summary Rows (Vue d’ensemble = résumés + chevrons)

/// Carte-résumé compacte : icône + verdict (gros) + détail (petit) + ⓘ + chevron.
/// Tap → action (bascule d’onglet). Les règles de calcul des verdicts sont
/// internes aux 4 wrappers ci-dessous, pas dans ce composant.
struct StatsOverviewSummaryRow: View {
    let icon: String
    let title: String
    let detail: String?
    let glossary: StatsGlossary?
    let action: (() -> Void)?

    var body: some View {
        let content = HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .multilineTextAlignment(.leading)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 8)

            if let glossary {
                StatsGlossaryButton(entry: glossary)
            }
            if action != nil {
                Image(systemName: "chevron.right")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.appTextMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        Group {
            if let action {
                Button(action: action) { content }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isButton)
            } else {
                content
            }
        }
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        .padding(.horizontal, .appPagePadding)
    }
}

// MARK: - Force résumé

struct StatsForceSummaryRow: View {
    let counts: StatsProgressionStatusCounts
    let action: () -> Void

    var body: some View {
        StatsOverviewSummaryRow(
            icon: "dumbbell.fill",
            title: StatsForceVerdict.title(up: counts.improving, down: counts.declining),
            detail: StatsForceVerdict.detail(up: counts.improving, down: counts.declining, stable: counts.stable),
            glossary: nil,
            action: action
        )
    }
}

// MARK: - Charge résumé

struct StatsChargeSummaryRow: View {
    let muscles: StatsCockpitMuscles
    let action: () -> Void

    private struct Classified { var inZone = 0; var below = 0; var above = 0 }

    /// Compte via `MuscleWorkloadZone.classify` — même source que les badges
    /// "Productif" / "Sous MEV" / "Au-delà MRV" de StatsMuscleWorkloadRow.
    /// `.high`, `.noTarget`, `.deloaded` ne contribuent à aucun compteur ici
    /// (visibles seulement dans l'onglet détail).
    private var classified: Classified {
        var c = Classified()
        for w in muscles.workloads {
            let targets = muscles.targetsByMuscle[w.muscle] ?? nil
            switch MuscleWorkloadZone.classify(workload: w, targets: targets) {
            case .productive: c.inZone += 1
            case .belowMev:   c.below += 1
            case .overMrv:    c.above += 1
            case .high, .noTarget, .deloaded: break
            }
        }
        return c
    }

    private var verdict: String {
        let n = classified.inZone
        return n <= 1 ? "\(n) muscle en zone productive" : "\(n) muscles en zone productive"
    }

    private var detail: String? {
        let c = classified
        if c.below > 0 {
            return c.below <= 1 ? "1 sous le minimum" : "\(c.below) sous le minimum"
        }
        if c.above > 0 {
            return c.above <= 1 ? "1 au-delà du max" : "\(c.above) au-delà du max"
        }
        return nil
    }

    var body: some View {
        StatsOverviewSummaryRow(
            icon: "figure.strengthtraining.traditional",
            title: verdict,
            detail: detail,
            glossary: .mevMrv,
            action: action
        )
    }
}

// MARK: - Régularité résumé

struct StatsRegularitySummaryRow: View {
    let daysActive: Int
    let target: Int
    let action: () -> Void

    private var verdict: String {
        let doneLabel = daysActive <= 1 ? "jour actif" : "jours actifs"
        let targetLabel = target <= 1 ? "visé" : "visés"
        return "\(daysActive) \(doneLabel) sur \(target) \(targetLabel) cette semaine"
    }

    var body: some View {
        StatsOverviewSummaryRow(
            icon: "calendar.badge.clock",
            title: verdict,
            detail: nil,
            glossary: nil,
            action: action
        )
    }
}

// MARK: - Records résumé (fenêtre glissante 30 jours)

struct StatsRecordsSummaryRow: View {
    let recentPRs: [RecentPR]

    private var count: Int {
        let cal = Calendar.mtl
        guard let cutoff = cal.date(byAdding: .day, value: -30, to: DisplayClock.now) else { return 0 }
        let cutoffStr = DateFormatter.isoDate.string(from: cutoff)
        return recentPRs.filter { $0.date >= cutoffStr }.count
    }

    private var verdict: String {
        let n = count
        if n == 0 { return "Aucun record ces 30 derniers jours" }
        if n == 1 { return "1 record ces 30 derniers jours" }
        return "\(n) records ces 30 derniers jours"
    }

    var body: some View {
        StatsOverviewSummaryRow(
            icon: "trophy.fill",
            title: verdict,
            detail: nil,
            glossary: .pr,
            action: nil
        )
    }
}
