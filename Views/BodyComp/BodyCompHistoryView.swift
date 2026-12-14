import SwiftUI
import SwiftData
import Charts

struct BodyCompHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BodyCompEntry.date, order: .reverse) private var entries: [BodyCompEntry]
    @ObservedObject private var units = UnitSettings.shared

    var body: some View {
        ZStack {
            AmbientBackground(color: .statusGreen)

            if entries.isEmpty {
                emptyState
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        if entries.count >= 2 {
                            chartCard
                                .appearAnimation(delay: 0.05)
                        }
                        historyList
                            .appearAnimation(delay: 0.1)
                    }
                    .padding(.vertical, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .themeNavigationTitle("Historique")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Chart

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("% MASSE GRASSE")
                .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(Color.appTextSecondary)

            let sorted = entries.sorted { $0.date < $1.date }
            let correctionDate = Calendar.current.date(
                from: DateComponents(year: 2026, month: 5, day: 18)
            ) ?? Date()
            let hasPre = sorted.contains { $0.date < correctionDate }

            Chart {
                ForEach(sorted) { entry in
                    LineMark(
                        x: .value("Date", entry.date),
                        y: .value("% MG", entry.bodyFatPct)
                    )
                    .foregroundStyle(Color.statusGreen.gradient)
                    .interpolationMethod(.catmullRom)

                    AreaMark(
                        x: .value("Date", entry.date),
                        y: .value("% MG", entry.bodyFatPct)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.statusGreen.opacity(0.25), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("Date", entry.date),
                        y: .value("% MG", entry.bodyFatPct)
                    )
                    .foregroundStyle(Color.statusGreen)
                    .symbolSize(28)
                }
                if hasPre {
                    RuleMark(x: .value("Correction", correctionDate))
                        .foregroundStyle(Color.statusYellow)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("Correction formule")
                                .font(.appMicro)
                                .foregroundColor(Color.statusYellow)
                        }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.appSurfaceInset)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%.0f%%", v))
                                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.appSurfaceInset)
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(d, format: .dateTime.month(.abbreviated).day())
                                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
            }
            .frame(height: 160)
        }
        .padding(16)
        .glassCard()
        .cornerRadius(16)
        .padding(.horizontal, 16)
    }

    // MARK: - History list

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ENTRÉES")
                .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                .padding(.horizontal, 16)

            ForEach(entries) { entry in
                historyRow(entry)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func historyRow(_ entry: BodyCompEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.date, style: .date)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text(entry.date, style: .time)
                    .font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Text(String(format: "%.1f%%", entry.bodyFatPct))
                        .font(.appBody.weight(.black))
                        .foregroundColor(.statusBlue)
                }
                HStack(spacing: 10) {
                    Label(units.format(entry.fatMassLbs, decimals: 1), systemImage: "")
                        .font(.appCaption).foregroundColor(Color.forge)
                    Label(units.format(entry.leanMassLbs, decimals: 1), systemImage: "")
                        .font(.appCaption).foregroundColor(.statusGreen)
                }
            }
        }
        .padding(14)
        .glassCard(color: .statusGreen, intensity: 0.04)
        .cornerRadius(14)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                modelContext.delete(entry)
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "figure.arms.open")
                .font(.system(size: 48))
                .foregroundColor(Color.statusGreen)
            Text("Aucune mesure enregistrée")
                .font(.appBody.weight(.semibold))
                .foregroundColor(Color.appTextSecondary)
            Text("Utilise le calculateur pour enregistrer ta première composition corporelle.")
                .font(.appLabel.weight(.regular))
                .foregroundColor(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }
}
