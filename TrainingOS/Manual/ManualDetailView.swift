import SwiftUI

/// Détail d'un énoncé (M3) : GET /api/manual/<key>, textes affichés tels que rédigés par le serveur.
struct ManualDetailView: View {
    let key: String
    @State private var state = Loadable<ManualDetail>()
    @State private var showNewEvent = false

    var body: some View {
        ScrollView {
            Group {
                if let detail = state.value {
                    ManualDetailContent(detail: detail, staleError: state.error?.message,
                                        addEvent: { showNewEvent = true })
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
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNewEvent) {
            LifeEventSheet(onSaved: { Task { await load() } })
        }
        .task { await load() }
    }

    private func load() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.manualDetailCacheKey(key), as: ManualDetail.self)
        await state.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchManualDetail(key: key, forceRefresh: true)
        }
    }
}

/// Contenu sans état (rendu aussi par la galerie).
struct ManualDetailContent: View {
    let detail: ManualDetail
    var staleError: String? = nil
    var addEvent: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: .appCardSpacing) {
            VStack(alignment: .leading, spacing: 8) {
                ManualClassBadge(title: detail.classTitle, tentative: detail.cls == "to_confirm")
                Text(detail.title)
                    .font(.appTitle)
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let staleError {
                    Text(staleError).font(.appCaption).foregroundColor(.appDanger)
                }
            }
            .padding(.bottom, 6)

            if let comparison = detail.comparison {
                card(comparison.title) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(comparison.rows.enumerated()), id: \.element.id) { index, row in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.label).font(.appLabel).foregroundColor(.appTextPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Text(row.value).font(.appLabel.weight(.bold)).foregroundColor(.appTextPrimary)
                                }
                                ManualBar(fraction: row.fraction, fill: index == 0 ? .forge : .appSeparatorStrong)
                                    .accessibilityHidden(true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let stats = detail.statsLine {
                            Text(stats).font(.appCaption).foregroundColor(.appTextSecondary)
                        }
                    }
                }
            }

            card("Constat") {
                Text(detail.body).font(.appBody).foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let method = detail.method {
                card("Méthode") {
                    Text(method).font(.appLabel).foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            card("Historique") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(detail.historyLines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(line.date).font(.appLabel).foregroundColor(.appTextSecondary)
                                .frame(width: 64, alignment: .leading)
                            Text(line.text).font(.appLabel).foregroundColor(.appTextPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(detail.retireNote).font(.appCaption).foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            card("Événements sur la période") {
                VStack(alignment: .leading, spacing: 10) {
                    if detail.events.isEmpty {
                        Text(detail.eventsEmpty).font(.appLabel).foregroundColor(.appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(detail.events) { event in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.display.title).font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                                Text(event.display.dates).font(.appCaption).foregroundColor(.appTextSecondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    PrimaryButton(title: "Noter un événement", icon: "plus", style: .outlined, size: .medium,
                                  action: addEvent)
                }
            }
        }
    }

    @ViewBuilder
    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            content()
                .padding(.horizontal, .appCardInsetH)
                .padding(.vertical, .appCardInsetV)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(windowTitle: title)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                AppSectionHeader(title)
                content()
            }
            .padding(.horizontal, .appCardInsetH)
            .padding(.vertical, .appCardInsetV)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: .appCardRadius))
            .overlay(RoundedRectangle(cornerRadius: .appCardRadius).strokeBorder(Color.appSeparator))
        }
    }
}

/// Classe de l'énoncé, en contour (pointillés = à confirmer) : distinguée par la forme, pas par une couleur.
struct ManualClassBadge: View {
    let title: String
    let tentative: Bool

    var body: some View {
        Text(title)
            .font(.appCaption.weight(.bold))
            .tracking(1)
            .textCase(.uppercase)
            .foregroundColor(.appTextPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                RoundedRectangle(cornerRadius: .appPillRadius)
                    .strokeBorder(Color.appSeparatorStrong, style: StrokeStyle(lineWidth: 1, dash: tentative ? [4, 3] : []))
            )
    }
}
