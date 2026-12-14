import SwiftUI
import Combine
import OSLog

private let seasonLogger = Logger(subsystem: "TrainingOS", category: "season")

// MARK: - Main view

struct SeasonView: View {
    @StateObject private var vm = SeasonViewModel()
    @State private var showStart = false
    @State private var showClose = false
    @State private var selectedReport: SeasonReport?
    @State private var showReport = false
    @State private var chapterError: String?

    private var chapterErrorBinding: Binding<Bool> {
        Binding(get: { chapterError != nil },
                set: { if !$0 { chapterError = nil } })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground(color: Color.forge)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        if let msg = vm.loadError {
                            ErrorBannerView(error: msg,
                                onRetry: { Task { await vm.load() } },
                                onDismiss: { vm.loadError = nil })
                        }
                        if let active = vm.activeSeason {
                            activeCard(active)
                        } else if vm.activeFailed {
                            unavailableCard(label: "Saison active indisponible")
                        } else {
                            noActiveCard
                        }

                        if !vm.completedSeasons.isEmpty {
                            chaptersSection
                        } else if vm.allFailed {
                            unavailableCard(label: "Chapitres indisponibles")
                        }
                    }
                    .padding(16)
                    .padding(.top, 8)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("MES CHAPITRES")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.primary)
                        .tracking(4)
                }
            }
        }
        .task { await vm.load() }
        .fullScreenCover(isPresented: $showStart, onDismiss: { Task { await vm.load() } }) {
            SeasonStartView(
                seasonNumber: (vm.allSeasons.map(\.number).max() ?? 0) + 1,
                onStarted: {
                    showStart = false
                    Task { await vm.load() }
                },
                onDismiss: { showStart = false }
            )
        }
        .fullScreenCover(isPresented: $showClose, onDismiss: { Task { await vm.load() } }) {
            if let active = vm.activeSeason {
                SeasonCloseView(season: active) {
                    showClose = false
                    Task { await vm.load() }
                }
            }
        }
        .sheet(isPresented: $showReport) {
            if let r = selectedReport {
                seasonReportSheet(r)
            }
        }
        .alert("Erreur", isPresented: chapterErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(chapterError ?? "")
        }
    }

    // MARK: Indisponible

    private func unavailableCard(label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .foregroundColor(.appTextSecondary)
            Text(label)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(14)
        .background(Color.appCard)
        .cornerRadius(12)
    }

    // MARK: Active card

    private func activeCard(_ season: Season) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("EN COURS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.forge)
                        .tracking(4)
                    Text("SEASON \(season.number)")
                        .font(.system(size: 28, weight: .black, design: .monospaced))
                        .foregroundStyle(Color.primary)
                        .tracking(2)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("JOUR")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.appTextSecondary)
                        .tracking(2)
                    Text("\(season.dayNumber)")
                        .font(.system(size: 36, weight: .black, design: .rounded))
                        .foregroundStyle(Color.forge)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                    Text("/ 90")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.appTextSecondary)
                }
            }

            ProgressView(value: min(Double(season.dayNumber) / 90.0, 1.0))
                .tint(Color.forge)
                .background(Color.secondary.opacity(0.2), in: Capsule())

            Text("Depuis le \(season.startFormatted)")
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)

            // G7: ritual completion rate for this season
            if let rate = season.ritualCompletionRate, rate > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill").font(.appCaption).foregroundStyle(Color.forge)
                    Text("Rituel \(Int(rate * 100))% cette saison").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                    Spacer()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15)).frame(height: 4)
                            Capsule().fill(Color.forge).frame(width: geo.size.width * CGFloat(rate), height: 4)
                        }
                    }
                    .frame(width: 80, height: 4)
                }
            }

            if season.dayNumber >= 80 {
                Button {
                    showClose = true
                } label: {
                    Label("Clore la saison", systemImage: "checkmark.seal")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.forge, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(20)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.forge.opacity(0.25), lineWidth: 1))
    }

    // MARK: No active season

    private var noActiveCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "flag")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color.appTextSecondary)
            Text("Aucune saison active.")
                .font(.appBody)
                .foregroundStyle(Color.appTextSecondary)
            Button("Commencer une saison") { showStart = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.forge)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(Color.forge.opacity(0.12), in: Capsule())
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Chapters

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CHAPITRES PRÉCÉDENTS")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.appTextSecondary)
                .tracking(4)
                .padding(.horizontal, 4)

            ForEach(vm.completedSeasons) { season in
                chapterCard(season)
            }
        }
    }

    private func chapterCard(_ season: Season) -> some View {
        Button {
            Task {
                do {
                    if let r = try await APIService.shared.closeSeason(id: season.id) {
                        await MainActor.run {
                            selectedReport = r
                            showReport = true
                        }
                    }
                } catch {
                    await MainActor.run {
                        chapterError = "Le rapport de saison n'a pas pu être chargé — vérifie ta connexion et réessaie."
                    }
                }
            }
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(arcColor(season.dominantArc).opacity(0.15))
                        .frame(width: 48, height: 48)
                    Text("\(season.number)")
                        .font(.system(size: 18, weight: .black, design: .monospaced))
                        .foregroundStyle(arcColor(season.dominantArc))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(season.displayTitle)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text("\(season.startFormatted) → \(season.endFormatted)")
                        .font(.appCaption)
                        .foregroundStyle(Color.appTextSecondary)
                }

                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .padding(16)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func seasonReportSheet(_ r: SeasonReport) -> some View {
        NavigationStack {
            SeasonReportView(report: r)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Fermer") { showReport = false; selectedReport = nil }
                            .foregroundStyle(Color.appTextSecondary)
                    }
                }
        }
    }

    private func arcColor(_ arc: String?) -> Color {
        switch arc {
        case "rebirth":      return .statusPurple
        case "comeback":     return Color.forge
        case "war":          return .statusRed
        case "breakthrough": return .statusYellow
        case "ascent":       return .statusGreen
        case "descent":      return Color.statusRed.opacity(0.7)
        case "plateau":      return .secondary
        default:             return .statusBlue
        }
    }
}

// MARK: - Season banner (for DashboardView)

struct SeasonStripView: View {
    let season: Season
    let onCloseTap: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("S\(season.number) · JOUR \(season.dayNumber)/90")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(Color.forge)
                .tracking(1.5)
            if season.dayNumber >= 80 {
                Text("· fin de saison proche")
                    .font(.system(size: 10))
                    .foregroundColor(Color.appTextSecondary)
            }
            Spacer()
            if season.dayNumber >= 80 {
                Button("Bilan →") { onCloseTap() }
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.forge)
                    .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
    }
}

// MARK: - ViewModel

@MainActor
class SeasonViewModel: ObservableObject {
    @Published var activeSeason: Season?
    @Published var allSeasons: [Season] = []
    @Published var isLoading = false
    @Published var loadError: String?
    private(set) var activeFailed = false
    private(set) var allFailed    = false

    var completedSeasons: [Season] { allSeasons.filter { !$0.isActive } }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        activeFailed = false
        allFailed = false
        do { activeSeason = try await APIService.shared.getActiveSeason() }
        catch {
            activeFailed = true
            loadError = LoadError.from(error)?.message ?? "Impossible de charger la saison active."
            seasonLogger.error("getActiveSeason: \(error, privacy: .public)")
        }
        do { allSeasons = try await APIService.shared.getAllSeasons() }
        catch {
            allFailed = true
            if loadError == nil {
                loadError = LoadError.from(error)?.message ?? "Impossible de charger les saisons."
            }
            seasonLogger.error("getAllSeasons: \(error, privacy: .public)")
        }
    }
}
