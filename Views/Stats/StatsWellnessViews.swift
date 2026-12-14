import SwiftUI

// MARK: - Correlation Guard (règle unique)
// Toute vue qui calcule une corrélation Pearson passe par ce helper :
//   n < 14            → "Pas assez de données (n = X)", aucune droite.
//   |r| < 0.3         → "Pas de lien net", aucune droite.
//   sinon             → droite de tendance + "Corrélation {forte|modérée}
//                        {positive|négative} (r = ..., n = ...)".
enum CorrelationVerdict {
    case insufficient(n: Int)
    case noLink(r: Double, n: Int)
    case correlated(r: Double, n: Int, strength: Strength, direction: Direction)

    enum Strength { case moderate, strong }
    enum Direction { case positive, negative }

    var showsRegressionLine: Bool {
        if case .correlated = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .insufficient(let n):
            return "Pas assez de données (n = \(n))"
        case .noLink(let r, let n):
            return "Pas de lien net (r = \(String(format: "%.2f", r)), n = \(n))"
        case .correlated(let r, let n, let strength, let direction):
            let s = strength == .strong ? "forte" : "modérée"
            let d = direction == .positive ? "positive" : "négative"
            return "Corrélation \(s) \(d) (r = \(String(format: "%.2f", r)), n = \(n))"
        }
    }
}

enum CorrelationGuard {
    static let minSamples: Int = 14
    static let minAbsR: Double = 0.3

    static func pearson(xs: [Double], ys: [Double]) -> Double {
        let n = Double(min(xs.count, ys.count))
        guard n > 1 else { return 0 }
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let num = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
        let dx  = xs.map { pow($0 - mx, 2) }.reduce(0, +)
        let dy  = ys.map { pow($0 - my, 2) }.reduce(0, +)
        let den = sqrt(dx * dy)
        return den > 0 ? num / den : 0
    }

    static func evaluate(xs: [Double], ys: [Double]) -> CorrelationVerdict {
        let n = min(xs.count, ys.count)
        guard n >= minSamples else { return .insufficient(n: n) }
        let r = pearson(xs: xs, ys: ys)
        guard abs(r) >= minAbsR else { return .noLink(r: r, n: n) }
        let strength: CorrelationVerdict.Strength = abs(r) >= 0.6 ? .strong : .moderate
        let direction: CorrelationVerdict.Direction = r > 0 ? .positive : .negative
        return .correlated(r: r, n: n, strength: strength, direction: direction)
    }
}

// MARK: - Generic Scatter Plot View
struct ScatterPlotView: View {
    let data: [ScatterPoint]
    let xLabel: String
    let yLabel: String
    let title: String
    let color: Color

    private var xs: [Double] { data.map(\.x) }
    private var ys: [Double] { data.map(\.y) }
    private var minX: Double { xs.min() ?? 0 }
    private var maxX: Double { xs.max() ?? 1 }
    private var minY: Double { ys.min() ?? 0 }
    private var maxY: Double { ys.max() ?? 1 }

    var body: some View {
        let verdict = CorrelationGuard.evaluate(xs: xs, ys: ys)
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
            GeometryReader { geo in
                let xRange = maxX - minX, yRange = maxY - minY
                let xPad = xRange * 0.05, yPad = yRange * 0.05
                let xLo = minX - xPad, xSpan = xRange + 2 * xPad
                let yLo = minY - yPad, ySpan = yRange + 2 * yPad
                ZStack {
                    // Grid
                    ForEach([0.25, 0.5, 0.75], id: \.self) { f in
                        Path { p in
                            let y = geo.size.height * CGFloat(1 - f)
                            p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: geo.size.width, y: y))
                        }
                        .stroke(Color.appSurfaceInset, lineWidth: 1)
                    }
                    // Regression line — tracée uniquement si verdict `.correlated`.
                    if verdict.showsRegressionLine {
                        let n = Double(data.count)
                        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
                        let num = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
                        let den = xs.map { pow($0 - mx, 2) }.reduce(0, +)
                        let slope = den > 0 ? num / den : 0
                        let inter = my - slope * mx
                        let y0 = CGFloat(1 - (slope * xLo + inter - yLo) / ySpan) * geo.size.height
                        let y1 = CGFloat(1 - (slope * (xLo + xSpan) + inter - yLo) / ySpan) * geo.size.height
                        Path { p in p.move(to: .init(x: 0, y: y0)); p.addLine(to: .init(x: geo.size.width, y: y1)) }
                            .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    }
                    // Points
                    ForEach(data) { pt in
                        let px = CGFloat((pt.x - xLo) / xSpan) * geo.size.width
                        let py = geo.size.height * (1 - CGFloat((pt.y - yLo) / ySpan))
                        Circle().fill(color.opacity(0.7)).frame(width: 6, height: 6).position(x: px, y: py)
                    }
                }
            }
            .frame(height: 130)
            HStack {
                Text(xLabel).font(.appMicro).foregroundColor(Color.appTextSecondary)
                Spacer()
                Text(yLabel).font(.appMicro).foregroundColor(Color.appTextSecondary)
            }
            Text(verdict.message)
                .font(.appMicro)
                .foregroundColor(Color.appTextSecondary)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - Mood & Stress Trend View
struct MoodStressTrendView: View {
    let data: [MoodTrendPoint]
    let pssHistory: [PSSRecord]

    // mood_logs.score : slider 1–10 (MoodTrackerView)
    // life_stress_scores.score : LSS 0–100 (100 = récupération optimale, life_stress_engine.py)
    private let moodScaleMax: Double = 10.0
    private let stressScaleMax: Double = 100.0

    private var recentData: [MoodTrendPoint] { Array(data.suffix(30)) }
    private var n: Int { recentData.count }
    private var avgMood: Double {
        let m = recentData.compactMap(\.moodScore).map(Double.init)
        return m.isEmpty ? 0 : m.reduce(0,+)/Double(m.count)
    }
    /// nil sans aucune donnée d'équilibre de vie : affiché « — », jamais 0.
    static func averageBalance(_ points: [MoodTrendPoint]) -> Double? {
        let s = points.compactMap(\.lifeStressScore)
        return s.isEmpty ? nil : s.reduce(0,+)/Double(s.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("HUMEUR & BIEN-ÊTRE — 30 JOURS")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)

            // Graphique humeur (1-10, ↑ = bien)
            if n >= 2 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Humeur").font(.appMicro.weight(.semibold)).foregroundColor(Color.appTextSecondary)
                        Spacer()
                        Text(String(format: "Moy. %.1f / 10", avgMood))
                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    }
                    GeometryReader { geo in
                        let moodPts: [CGPoint] = recentData.enumerated().compactMap { i, pt in
                            guard let m = pt.moodScore else { return nil }
                            return CGPoint(
                                x: geo.size.width * CGFloat(i) / CGFloat(n - 1),
                                y: geo.size.height * (1 - CGFloat(Double(m) / moodScaleMax))
                            )
                        }
                        ZStack {
                            if moodPts.count >= 2 {
                                Path { p in
                                    moodPts.enumerated().forEach { i, pt in
                                        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                                    }
                                }
                                .stroke(Color.gray, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                            }
                            ForEach(Array(pssHistory.prefix(5)), id: \.id) { rec in
                                if let idx = recentData.firstIndex(where: { $0.date == rec.date }) {
                                    let x = geo.size.width * CGFloat(idx) / CGFloat(n - 1)
                                    let c: Color = rec.category == "low" ? Color.appSuccess : rec.category == "moderate" ? Color.appWarning : Color.appDanger
                                    Circle().fill(c).frame(width: 8, height: 8).position(x: x, y: geo.size.height * 0.5)
                                }
                            }
                        }
                    }
                    .frame(height: 55)
                }
            }

            // Graphique bien-être (LSS 0-100, 100 = optimal, ↑ = bien)
            if n >= 2 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Équilibre de vie").font(.appMicro.weight(.semibold)).foregroundColor(Color.forge)
                        Text("(100 = optimal)").font(.appMicro).foregroundColor(Color.appTextSecondary)
                        Spacer()
                        Text(Self.averageBalance(recentData).map { String(format: "Moy. %.0f / 100", $0) } ?? "Moy. —")
                            .font(.appMicro).foregroundColor(Color.forge)
                    }
                    GeometryReader { geo in
                        let stressPts: [CGPoint] = recentData.enumerated().compactMap { i, pt in
                            guard let s = pt.lifeStressScore else { return nil }
                            return CGPoint(
                                x: geo.size.width * CGFloat(i) / CGFloat(n - 1),
                                y: geo.size.height * (1 - CGFloat(s / stressScaleMax))
                            )
                        }
                        if stressPts.count >= 2 {
                            Path { p in
                                stressPts.enumerated().forEach { i, pt in
                                    i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                                }
                            }
                            .stroke(Color.forge, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        }
                    }
                    .frame(height: 55)
                }
            }

            HStack(spacing: 12) {
                Label("Humeur (1–10)", systemImage: "circle.fill").font(.appMicro).foregroundColor(Color.appTextSecondary)
                Label("Bien-être (0–100)", systemImage: "circle.fill").font(.appMicro).foregroundColor(Color.forge)
                Label("PSS", systemImage: "circle.fill").font(.appMicro).foregroundColor(Color.appTextSecondary)
            }
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - Self-Care Streaks View
struct SelfCareStreaksView: View {
    let streaks: [SelfCareStreak]
    let compliance: SelfCareComplianceData?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SELF-CARE — STREAKS")
                    .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                if let c = compliance {
                    Text(String(format: "Compliance 30j: %.0f%%", c.rate30d * 100))
                        .font(.appMicro.weight(.semibold))
                        .foregroundColor(c.rate30d >= 0.6 ? Color.appSuccess : Color.appWarning)
                }
            }
            if let c = compliance, !c.daily.isEmpty {
                SelfCareHeatStrip(daily: c.daily)
            }
            ForEach(Array(streaks.prefix(6)), id: \.habitId) { s in
                HStack(spacing: 12) {
                    Image(systemName: s.habitIcon)
                        .font(.system(size: 16))
                        .foregroundColor(Color.forge)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.habitName).font(.appCaption.weight(.semibold)).foregroundColor(.appTextPrimary)
                        Text("Meilleure série : \(s.longestStreak) jours")
                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    }
                    Spacer()
                    if s.currentStreak > 0 {
                        Text("\(s.currentStreak)🔥")
                            .font(.appLabel.weight(.bold)).foregroundColor(Color.forge)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

struct SelfCareHeatStrip: View {
    let daily: [SelfCareDailyEntry]
    private var maxCount: Int { daily.map(\.count).max() ?? 1 }
    private var last30: [SelfCareDailyEntry] { Array(daily.suffix(30)) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(last30) { entry in
                let intensity = maxCount > 0 ? Double(entry.count) / Double(maxCount) : 0
                RoundedRectangle(cornerRadius: 2) // shape inline
                    .fill(Color.forge.opacity(0.2 + intensity * 0.8))
                    .frame(height: 14)
            }
        }
    }
}

// MARK: - PSS History View
// Mini-courbe PSS-10 sur les 12 derniers mois. Bandes de fond PSS-10 :
// 0-13 bas (success), 14-26 modéré (warning), 27-40 élevé (danger).
// Plus bas = mieux. Filtre type == "full" pour garder une échelle cohérente
// (le PSS-4 — maxScore 16 — ne partage pas les mêmes seuils de catégorie).
struct PSSHistoryView: View {
    let records: [PSSRecord]

    private static let scaleMax: Double = 40          // PSS-10 total
    private static let bandLowUpper: Double = 13      // 0-13 bas
    private static let bandModerateUpper: Double = 26 // 14-26 modéré ; 27-40 élevé
    private static let windowDays: Int = 365

    private var points: [PSSRecord] {
        let cutoff = DateFormatter.isoDate.string(
            from: Calendar.mtl.date(byAdding: .day, value: -Self.windowDays, to: Date()) ?? Date()
        )
        return records
            .filter { $0.type == "full" && String($0.date.prefix(10)) >= cutoff }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        let pts = points
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("STRESS PERÇU — 12 MOIS")
                    .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                if let latest = pts.last {
                    Text("\(latest.score)/40")
                        .font(.appCaption.weight(.bold))
                        .foregroundColor(pssColor(latest.category))
                }
            }

            if pts.count < 2 {
                Text(pts.isEmpty
                     ? "Aucun PSS-10 enregistré sur les 12 derniers mois."
                     : "Un seul PSS-10 (n = 1) — courbe disponible dès 2 enregistrements.")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    .frame(height: 110, alignment: .center)
                    .frame(maxWidth: .infinity)
            } else {
                GeometryReader { geo in
                    ZStack {
                        // Bandes de fond PSS-10 (bas = vert, modéré = orange, élevé = rouge).
                        let lowH = geo.size.height * CGFloat(1 - Self.bandLowUpper / Self.scaleMax)
                        let modH = geo.size.height * CGFloat(1 - Self.bandModerateUpper / Self.scaleMax)
                        VStack(spacing: 0) {
                            Rectangle().fill(Color.appDanger.opacity(0.10))
                                .frame(height: modH)
                            Rectangle().fill(Color.appWarning.opacity(0.10))
                                .frame(height: lowH - modH)
                            Rectangle().fill(Color.appSuccess.opacity(0.10))
                                .frame(height: geo.size.height - lowH)
                        }

                        // Ligne reliant les scores dans le temps.
                        let step = geo.size.width / CGFloat(max(pts.count - 1, 1))
                        let xys: [CGPoint] = pts.enumerated().map { i, rec in
                            let x = CGFloat(i) * step
                            let y = geo.size.height * (1 - CGFloat(Double(rec.score) / Self.scaleMax))
                            return CGPoint(x: x, y: y)
                        }
                        Path { p in
                            xys.enumerated().forEach { i, pt in
                                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                            }
                        }
                        .stroke(Color.appOnSurface.opacity(0.6),
                                style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

                        // Points colorés par catégorie.
                        ForEach(Array(pts.enumerated()), id: \.element.id) { i, rec in
                            Circle()
                                .fill(pssColor(rec.category))
                                .frame(width: 6, height: 6)
                                .position(xys[i])
                        }
                    }
                }
                .frame(height: 110)

                HStack(spacing: 12) {
                    Label("Bas (0–13)", systemImage: "circle.fill")
                        .font(.appMicro).foregroundColor(Color.appSuccess)
                    Label("Modéré (14–26)", systemImage: "circle.fill")
                        .font(.appMicro).foregroundColor(Color.appWarning)
                    Label("Élevé (27–40)", systemImage: "circle.fill")
                        .font(.appMicro).foregroundColor(Color.appDanger)
                }

                Text("\(pts.count) mesure\(pts.count > 1 ? "s" : "") PSS-10")
                    .font(.appMicro).foregroundColor(Color.appTextSecondary)
            }
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }

    private func pssColor(_ cat: String) -> Color {
        switch cat {
        case "low":      return Color.appSuccess
        case "moderate": return Color.appWarning
        default:         return Color.appDanger
        }
    }
}

// MARK: - HRV Baseline Card

struct HRVBaselineCard: View {
    let data: HRVAnalysis

    private var accentColor: Color {
        data.hrvZone != nil ? data.zoneColor : (data.flagRest ? Color.appDanger : Color.gray)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {

            // ── En-tête ──────────────────────────────────────────────────────
            HStack {
                Image(systemName: "waveform.path.ecg")
                    .foregroundColor(accentColor)
                Text("BASELINE HRV PERSONNALISÉE")
                    .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                if data.streakAlert {
                    Text("⚠️ FATIGUE \(data.consecutiveLowDays)J")
                        .font(.appMicro.weight(.black)).foregroundColor(Color.appDanger)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.appDanger.opacity(0.12)).clipShape(Capsule())
                } else if data.flagRest {
                    Text("⚠️ REPOS")
                        .font(.appMicro.weight(.black)).foregroundColor(Color.appDanger)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.appDanger.opacity(0.12)).clipShape(Capsule())
                }
            }

            if !data.baselineAvailable {
                // Cold start — aucune moyenne trompeuse. Doctrine anti-fantôme.
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Text("Baseline en construction — \(data.dataPoints7d)/3 jours minimum")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
                if let today = data.todayRmssd {
                    HStack(spacing: 8) {
                        Text(String(format: "Aujourd'hui : %.0f ms", today))
                            .font(.appLabel.weight(.semibold)).foregroundColor(Color.appTextSecondary)
                        Text("· mesure isolée, pas encore de tendance")
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                }
            } else {
                // ── Métriques ─────────────────────────────────────────────────
                HStack(spacing: 16) {
                    if let today = data.todayRmssd {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AUJOURD'HUI").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
                            HStack(spacing: 4) {
                                Text(String(format: "%.0f ms", today))
                                    .font(.appHeadline.weight(.black)).foregroundColor(accentColor)
                                Text(data.trendArrow).font(.appLabel.weight(.bold)).foregroundColor(data.trendColor)
                            }
                        }
                    }
                    if let avg7 = data.hrv7dAvg {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("MOY. 7J").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
                            Text(String(format: "%.0f ms", avg7))
                                .font(.appHeadline.weight(.black)).foregroundColor(Color.appOnSurface)
                        }
                    }
                    if let baseline = data.hrv30dAvg {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("BASELINE 30J").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
                            Text(String(format: "%.0f ms", baseline))
                                .font(.appHeadline.weight(.black)).foregroundColor(Color.appTextSecondary)
                        }
                    }
                    if let cv = data.hrvCv {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CV 30J").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
                            Text(String(format: "%.0f%%", cv))
                                .font(.appHeadline.weight(.black))
                                .foregroundColor(cv < 10 ? Color.appSuccess : cv < 20 ? Color.appWarning : Color.appDanger)
                        }
                    } else if let sd = data.sd30d {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("±SD").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
                            Text(String(format: "%.0f ms", sd))
                                .font(.appHeadline.weight(.black)).foregroundColor(Color.appTextSecondary)
                        }
                    }
                    Spacer()
                }

                // ── Score normalisé ───────────────────────────────────────────
                if let score = data.hrvScore {
                    HStack(spacing: 8) {
                        Text(String(format: "%.0f%%", score))
                            .font(.system(size: 22, weight: .black)).foregroundColor(accentColor)
                        Text("vs baseline 7j")
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                }

                // ── Message contextuel ────────────────────────────────────────
                if let msg = data.contextualMessage {
                    Text(msg)
                        .font(.appCaption)
                        .foregroundColor(data.hrvZone == "red" ? Color.appDanger : Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let dev = data.deviationFrom30d {
                    Text(dev >= 0 ? String(format: "+%.0f ms vs baseline 30j", dev) : String(format: "%.0f ms vs baseline 30j", dev))
                        .font(.appCaption).foregroundColor(dev >= 0 ? Color.appSuccess : Color.appWarning)
                }
            }

            Text("\(data.dataPoints30d) jours de données (30j)")
                .font(.appMicro).foregroundColor(Color.appTextSecondary)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(14)
    }
}

// MARK: - Soreness Threshold Card
// MARK: - Sleep Performance Insight (enriched scatter)
struct SleepPerformanceInsightView: View {
    let scatter: [ScatterPoint]

    private var insight: String? {
        // Seuil aligné sur CorrelationGuard.minSamples. Sous le seuil, la
        // phrase d'insight se tait ; ScatterPlotView affichera déjà
        // "Pas assez de données (n = X)".
        guard scatter.count >= CorrelationGuard.minSamples else { return nil }
        let goodSleep = scatter.filter { $0.x >= 7 }
        let poorSleep = scatter.filter { $0.x < 7 }
        guard !goodSleep.isEmpty, !poorSleep.isEmpty else { return nil }
        let avgGood = goodSleep.map(\.y).reduce(0, +) / Double(goodSleep.count)
        let avgPoor = poorSleep.map(\.y).reduce(0, +) / Double(poorSleep.count)
        guard avgPoor > 0 else { return nil }
        let diff = Int(round((avgGood - avgPoor) / avgPoor * 100))
        if abs(diff) < 5 { return "Pas de corrélation significative entre ton sommeil et tes performances." }
        let dir = diff > 0 ? "mieux" : "moins bien"
        return "Tu performes \(abs(diff))% \(dir) les jours après une nuit de qualité ≥ 7/10."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScatterPlotView(
                data: scatter,
                xLabel: "Qualité sommeil J-1 (1–10)",
                yLabel: "Volume séance J",
                title: "SOMMEIL → PERFORMANCE",
                color: Color.forge
            )
            if let msg = insight {
                Text(msg)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.appOnSurface)
                    .padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Wellness Trend (3 sparklines)
struct WellnessTrendView: View {
    let recovery: [RecoveryEntry]
    let pssHistory: [PSSRecord]

    private func movingAvg(_ values: [Double], window: Int = 7) -> [Double] {
        values.indices.map { i in
            let start = max(0, i - window + 1)
            let slice = values[start...i]
            return slice.reduce(0, +) / Double(slice.count)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("WELLNESS — TENDANCES 30J")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)

            if recovery.isEmpty {
                EmptyChartPlaceholder(message: "Logge ta récupération quotidiennement pour voir les tendances")
            } else {
                VStack(spacing: 8) {
                    let sleepVals = recovery.compactMap { $0.sleepQuality.map { Double($0) } }
                    let sorenessVals = recovery.compactMap { $0.soreness.map { Double($0) } }
                    let fatigueVals = recovery.compactMap { $0.fatigue.map { Double($0) } }

                    let stepsVals    = recovery.compactMap { $0.steps.map { min(Double($0) / 1000.0, 20.0) } }
                    let energyVals   = recovery.compactMap { $0.energyPre }
                    let restingHrVals = recovery.compactMap { $0.restingHr }

                    if !sleepVals.isEmpty {
                        WellnessSparkline(label: "Sommeil", values: movingAvg(sleepVals), color: Color.forge, range: 1...10)
                    }
                    if !sorenessVals.isEmpty {
                        WellnessSparkline(label: "Douleurs", values: movingAvg(sorenessVals), color: Color.forge, range: 1...10, invertTrend: true)
                    }
                    if !fatigueVals.isEmpty {
                        WellnessSparkline(label: "Fatigue", values: movingAvg(fatigueVals), color: Color.forge, range: 1...10, invertTrend: true)
                    }
                    if !stepsVals.isEmpty {
                        WellnessSparkline(label: "Pas (k)", values: movingAvg(stepsVals), color: Color.forge, range: 0...20)
                    }
                    if !energyVals.isEmpty {
                        WellnessSparkline(label: "Énergie", values: movingAvg(energyVals), color: Color.appSuccess, range: 1...10)
                    }
                    if !restingHrVals.isEmpty {
                        WellnessSparkline(label: "FC repos", values: movingAvg(restingHrVals), color: Color.appDanger, range: 40...100, invertTrend: true)
                    }
                }
            }
        }
        .padding(16).glassCard()
    }
}

private struct WellnessSparkline: View {
    let label: String
    let values: [Double]
    let color: Color
    let range: ClosedRange<Double>
    var invertTrend: Bool = false

    private var trend: Color {
        guard values.count >= 7 else { return .gray }
        let recent = Array(values.suffix(7)).reduce(0, +) / 7
        let earlier = Array(values.prefix(7)).reduce(0, +) / 7
        let diff = recent - earlier
        if abs(diff) < 0.3 { return .gray }
        let isGood = invertTrend ? diff < 0 : diff > 0
        return isGood ? Color.appSuccess : Color.appDanger
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                .frame(width: 56, alignment: .leading)

            GeometryReader { g in
                let w = g.size.width
                let h = g.size.height
                let step = w / CGFloat(max(values.count - 1, 1))
                let span = range.upperBound - range.lowerBound

                Path { path in
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h * (1 - CGFloat((v - range.lowerBound) / span))
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            .frame(height: 28)

            if let last = values.last {
                Text(String(format: "%.1f", last))
                    .font(.appCaption.weight(.bold))
                    .foregroundColor(trend)
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }
}

// MARK: - Best Day of Week
// Fenêtre 180 jours. Seuil par jour de semaine : ≥ 4 séances valides pour
// afficher une barre pleine. Sous le seuil → barre grisée + "n = X".
// Verdict (flèche "→ Jour") uniquement si ≥ 2 jours passent le seuil.
// Volume = session.sessionVolume uniquement — pas de recalcul iOS depuis
// weights.history (fallback volume supprimé pour éviter la divergence avec
// la source serveur).
struct BestDayOfWeekView: View {
    let sessions: [String: SessionEntry]

    private static let windowDays   = 180
    private static let minSessions  = 4   // seuil par jour de semaine
    private static let minQualified = 2   // nb de jours au-dessus du seuil pour un verdict

    private struct DowStats {
        let avgEfficiency: Double  // moyenne (volume/RPE) sur ce jour
        let count: Int             // nb de séances valides
    }

    private var statsByDow: [Int: DowStats] {
        let cutoff = DateFormatter.isoDate.string(from: Calendar.mtl.date(byAdding: .day, value: -Self.windowDays, to: Date()) ?? Date())
        var totals: [Int: Double] = [:]
        var counts: [Int: Int] = [:]
        for (dateStr, session) in sessions {
            guard dateStr >= cutoff,
                  let date = DateFormatter.isoDate.date(from: dateStr),
                  let rpe = session.rpe, rpe > 0,
                  let vol = session.sessionVolume, vol > 0 else { continue }
            let dow = (Calendar.mtl.component(.weekday, from: date) + 5) % 7 // 0=Mon
            totals[dow, default: 0] += vol / rpe
            counts[dow, default: 0] += 1
        }
        var result: [Int: DowStats] = [:]
        for d in 0..<7 {
            let c = counts[d, default: 0]
            result[d] = DowStats(
                avgEfficiency: c > 0 ? (totals[d] ?? 0) / Double(c) : 0,
                count: c,
            )
        }
        return result
    }

    private var qualifiedDows: [Int] {
        statsByDow.compactMap { $0.value.count >= Self.minSessions ? $0.key : nil }
    }

    private var bestDow: Int? {
        guard qualifiedDows.count >= Self.minQualified else { return nil }
        let qualified = statsByDow.filter { qualifiedDows.contains($0.key) }
        return qualified.max(by: { $0.value.avgEfficiency < $1.value.avgEfficiency })?.key
    }

    var body: some View {
        let stats = statsByDow
        let maxV = stats.values.filter { $0.count >= Self.minSessions }.map(\.avgEfficiency).max() ?? 1
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("JOUR LE PLUS EFFICACE")
                        .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                    Text("(volume / RPE · 180 j · min \(Self.minSessions) séances)")
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                }
                Spacer()
                if let best = bestDow {
                    Text("→ \(TrainingDoctrine.dayNames[best])")
                        .font(.appCaption.weight(.bold)).foregroundColor(Color.forge)
                } else {
                    Text("Pas assez de données")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<7, id: \.self) { d in
                    let s = stats[d] ?? DowStats(avgEfficiency: 0, count: 0)
                    let qualified = s.count >= Self.minSessions
                    let isBest = qualified && d == bestDow
                    VStack(spacing: 4) {
                        Spacer()
                        RoundedRectangle(cornerRadius: 4) // shape inline
                            .fill(isBest ? Color.forge : (qualified ? Color.forge.opacity(0.3) : Color.appTextMuted.opacity(0.25)))
                            .frame(height: max(CGFloat(maxV > 0 && qualified ? s.avgEfficiency / maxV : 0) * 60, 3))
                        Text(TrainingDoctrine.dayNames[d])
                            .font(.appMicro).foregroundColor(isBest ? Color.forge : Color.appTextSecondary)
                        Text("n = \(s.count)")
                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 85)
                }
            }
            .frame(height: 85)
        }
        .padding(16).glassCard()
    }
}

// MARK: - Sleep Debt Card
struct SleepDebtCard: View {
    let recovery: [RecoveryEntry]
    @AppStorage("sleep_goal_hours") private var sleepGoal: Double = 8.0

    private var last7Hours: [Double] {
        recovery
            .sorted { ($0.date ?? "") > ($1.date ?? "") }
            .prefix(7)
            .compactMap(\.sleepHours)
    }

    private var totalDebt: Double {
        last7Hours.reduce(0) { $0 + max(0, sleepGoal - $1) }
    }

    private var avgSleep: Double? {
        guard !last7Hours.isEmpty else { return nil }
        return last7Hours.reduce(0, +) / Double(last7Hours.count)
    }

    private var debtColor: Color {
        if totalDebt < 2 { return Color.appSuccess }
        if totalDebt < 5 { return Color.appWarning }
        return Color.appDanger
    }

    private var insightText: String {
        if totalDebt <= 0 { return "Aucune dette — tu respectes ton objectif sommeil. Excellent." }
        if totalDebt < 2  { return "Dette légère : \(String(format: "%.1f", totalDebt))h sur 7 jours. Récupère ce week-end." }
        if totalDebt < 5  { return "Dette modérée : \(String(format: "%.1f", totalDebt))h sur 7 jours. Ton HRV et ta récup en souffrent probablement." }
        return "Dette sévère : \(String(format: "%.1f", totalDebt))h en 7 jours. Dors davantage avant ta prochaine séance lourde."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("DETTE DE SOMMEIL — 7 JOURS")
                    .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                Text("obj. \(String(format: "%.0f", sleepGoal))h/j")
                    .font(.appMicro).foregroundColor(Color.appTextSecondary)
            }
            if last7Hours.isEmpty {
                EmptyChartPlaceholder(message: "Logge tes heures de sommeil quotidiennement")
            } else {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(totalDebt <= 0 ? "0h" : "-\(String(format: "%.1f", totalDebt))h")
                            .themeTitle(size: 22).font(.appTitle.weight(.black)).foregroundColor(debtColor)
                        Text("dette accumulée").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                    Spacer()
                    if let avg = avgSleep {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(String(format: "%.1fh", avg))
                                .themeTitle(size: 22).font(.appTitle.weight(.black)).foregroundColor(.appTextPrimary)
                            Text("moy. / nuit").font(.appCaption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
                Rectangle().fill(Color.appSurfaceInset).frame(height: 0.5)
                Text(insightText)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.appOnSurface)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).glassCard()
    }
}

// MARK: - Recovery Profile
// Un profil de récupération par séance RPE ≥ 7.5 : nombre de jours
// avant un log soreness < 3 (recherche fenêtre 21 j). Les épisodes non
// résolus dans ce délai sont comptés à part — ils n'alimentent PAS la
// médiane (on ne connaît pas la vraie durée).
struct RecoveryProfile {
    struct Stats {
        let medianDays: Double
        let p25Days: Double
        let p75Days: Double
    }
    let stats: Stats?        // nil tant que resolvedCount < 5
    let resolvedCount: Int
    let unresolvedCount: Int
}

// MARK: - Recovery Profile Card
struct RecoveryProfileCard: View {
    let profile: RecoveryProfile

    private var profileColor: Color {
        guard let s = profile.stats else { return .appTextSecondary }
        if s.medianDays <= 1.5 { return Color.statusGreen }
        if s.medianDays <= 3.0 { return Color.appTextSecondary }
        return Color.forge
    }

    private var insightText: String? {
        guard let s = profile.stats else { return nil }
        let m = Int(round(s.medianDays))
        if s.medianDays <= 1.5 { return "Tu récupères vite. Tu peux enchaîner les séances lourdes à \(m) jour d'intervalle." }
        if s.medianDays <= 3.0 { return "Récupération standard. Prévois \(m) jours entre deux séances à RPE ≥ 7,5." }
        return "Récupération lente. Espace tes séances lourdes d'au moins \(m) jours pour éviter de cumuler la fatigue."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PROFIL DE RÉCUPÉRATION")
                .font(.appMicro).tracking(2).foregroundColor(Color.appTextSecondary)

            if let s = profile.stats {
                HStack(alignment: .bottom, spacing: 8) {
                    Text(String(format: "%.1f", s.medianDays))
                        .themeTitle(size: 42).font(.appHero.weight(.black)).foregroundColor(profileColor)
                    Text("j · médiane")
                        .font(.appBody.weight(.medium)).foregroundColor(Color.appTextSecondary)
                        .padding(.bottom, 8)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("après RPE ≥ 7,5").font(.appCaption).foregroundColor(Color.appTextSecondary)
                        Text("pour soreness < 3").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                }
                HStack(spacing: 10) {
                    Text("IQR \(fmt(s.p25Days))—\(fmt(s.p75Days)) j")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appTextSecondary)
                    Spacer()
                    Text("n = \(profile.resolvedCount)")
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                }
                if profile.unresolvedCount > 0 {
                    Text("\(profile.unresolvedCount) épisode\(profile.unresolvedCount > 1 ? "s" : "") sans retour sous 3 (fenêtre 21 j)")
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                }
                Rectangle().fill(Color.appSurfaceInset).frame(height: 0.5)
                if let msg = insightText {
                    Text(msg)
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appOnSurface)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                // Garde-fou n < 5 : pas de médiane, on reste honnête.
                Text("Pas assez de données (n = \(profile.resolvedCount))")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.appTextSecondary)
                if profile.unresolvedCount > 0 {
                    Text("\(profile.unresolvedCount) épisode\(profile.unresolvedCount > 1 ? "s" : "") RPE ≥ 7,5 sans retour soreness < 3 observé (fenêtre 21 j).")
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16).glassCard()
    }

    private func fmt(_ d: Double) -> String {
        String(format: "%.1f", d)
    }
}
