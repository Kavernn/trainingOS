import SwiftUI

/// Plus › Manuel (M3) : énoncés de la semaine, par rubrique, tels que rédigés par GET /api/manual.
/// Rubrique vide : masquée. Cache daté comme Santé (seed disque, puis rafraîchissement qui lève).
struct ManualView: View {
    @State private var state = Loadable<ManualPayload>()
    @State private var openedAt: Date?
    @State private var showTimeline = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appSectionSpacing) {
                if let payload = state.value {
                    ManualContent(payload: payload,
                                  freshness: HealthTodayFreshness.text(serverDate: nil, savedAt: state.lastUpdated,
                                                                       isRefreshing: state.isLoading, openedAt: openedAt),
                                  staleError: state.error?.message,
                                  openTimeline: { showTimeline = true })
                } else if let error = state.error {
                    ErrorBannerView(error: error.message, onRetry: { Task { await load() } })
                } else {
                    AppLoadingView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.bottom, 32)
        }
        .background(Color.appBg.ignoresSafeArea())
        .refreshable { await load() }
        .themeNavigationTitle("Manuel")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: $showTimeline) { LifeTimelineView() }
        .task {
            openedAt = DisplayClock.now
            await load()
        }
    }

    private func load() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.manualCacheKey, as: ManualPayload.self)
        await state.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchManual(forceRefresh: true)
        }
    }
}

/// Contenu sans état (rendu aussi par la galerie).
struct ManualContent: View {
    let payload: ManualPayload
    var freshness: String? = nil
    var staleError: String? = nil
    var openTimeline: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: .appSectionSpacing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(payload.subtitle)
                    .font(.appBody)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let freshness {
                    Text(freshness).font(.appCaption).foregroundColor(.appTextSecondary)
                }
                if let staleError {
                    Text(staleError).font(.appCaption).foregroundColor(.appDanger)
                }
            }

            ManualCounts(sections: payload.sections)

            ForEach(payload.sections.filter { !$0.items.isEmpty }) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if !(AppTheme.shared.identity.hasWindowBar && !["established", "to_confirm"].contains(section.cls)) {
                        AppSectionHeader(section.title)
                    }
                    switch section.cls {
                    case "established", "to_confirm":
                        VStack(spacing: .appCardSpacing) {
                            ForEach(section.items) { item in
                                NavigationLink(destination: ManualDetailView(key: item.key)) {
                                    ManualStatementCard(item: item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    default:
                        ManualCompactList(items: section.items, windowTitle: section.title)
                    }
                }
            }

            PrimaryButton(title: "Ouvrir la ligne du temps", icon: "calendar", action: openTimeline)
        }
    }
}

/// Les quatre compteurs, libellés = titres de rubrique renvoyés par la route.
private struct ManualCounts: View {
    let sections: [ManualSection]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(section.count)")
                        .font(ManualLCD.isOn ? .themeNumber(26) : .appCardMetric)
                        .foregroundColor(.appTextPrimary)
                    Text(section.title)
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                .modifier(ManualLCD())
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Carte d'un énoncé établi ou à confirmer ; bordure en pointillés = à confirmer.
private struct ManualStatementCard: View {
    let item: ManualStatement

    var body: some View {
        let tentative = item.cls == "to_confirm"
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.appHeadline)
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.body)
                .font(.appLabel)
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(item.meta).font(.appCaption).foregroundColor(.appTextSecondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(.appTextSecondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: .appCardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .strokeBorder(tentative ? Color.appSeparatorStrong : Color.appSeparator,
                              style: StrokeStyle(lineWidth: 1, dash: tentative ? [5, 4] : []))
        )
        .contentShape(Rectangle())
    }
}

/// Liste compacte (sans effet, en attente) : titre + ligne du serveur ; barre de progression en attente.
private struct ManualCompactList: View {
    let items: [ManualStatement]
    /// Titre de la rubrique : barre de fenêtre si le thème en a une (Lecteur).
    var windowTitle: String = ""

    var body: some View {
        let list = VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                NavigationLink(destination: ManualDetailView(key: item.key)) {
                    row(item, number: AppTheme.shared.identity.listStyle.isPlaylist ? index + 1 : nil)
                }
                .buttonStyle(.plain)
                if index < items.count - 1 {
                    Divider().overlay(Color.appSeparatorSubtle)
                }
            }
        }
        if AppTheme.shared.identity.hasWindowBar {
            list.glassCard(windowTitle: windowTitle)
        } else {
            list
                .background(Color.appCard, in: RoundedRectangle(cornerRadius: .appCardRadius))
                .overlay(RoundedRectangle(cornerRadius: .appCardRadius).strokeBorder(Color.appSeparator))
        }
    }

    private func row(_ item: ManualStatement, number: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(number.map { "\($0). \(item.title)" } ?? item.title)
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if item.progress != nil {
                    Text(item.meta).font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }
            if let progress = item.progress {
                ManualBar(fraction: progress, height: 4, fill: .forge)
                    .accessibilityHidden(true)
                Text(item.body).font(.appCaption).foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(item.meta).font(.appCaption).foregroundColor(.appTextSecondary)
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// readouts .lcd (Lecteur) : compteur en afficheur LCD ; sinon carte d'origine.
private struct ManualLCD: ViewModifier {
    static var isOn: Bool {
        if case .lcd = AppTheme.shared.identity.readouts { return true }
        return false
    }
    func body(content: Content) -> some View {
        if Self.isOn {
            content.padding(.vertical, 2).lcdScreen()
        } else {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .background(Color.appCard, in: RoundedRectangle(cornerRadius: .appCardRadius))
                .overlay(RoundedRectangle(cornerRadius: .appCardRadius).strokeBorder(Color.appSeparator))
        }
    }
}

/// Barre horizontale (forme, jamais du texte) : piste + remplissage proportionnel.
struct ManualBar: View {
    let fraction: Double
    var height: CGFloat = 12
    var fill: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 3).fill(Color.appRingTrack)
                RoundedRectangle(cornerRadius: height / 3).fill(fill)
                    .frame(width: geo.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: height)
    }
}
