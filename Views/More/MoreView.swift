import SwiftUI
import Combine

struct MoreView: View {
    @ObservedObject private var api      = APIService.shared
    @ObservedObject private var appState = AppState.shared
    private var appTheme = AppTheme.shared
    @State private var showRitual = false
    @State private var showNutritionDirect = false

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground(color: Color.forge)

                List {
                    Section {
                        NavigationLink(destination: ProfileView()) {
                            HStack(spacing: 14) {
                                profileAvatar
                                    .frame(width: 52, height: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(api.dashboard?.profile.name ?? "Profil")
                                        .font(.appBody.weight(.semibold))
                                        .foregroundColor(.appTextPrimary)
                                    Text("Voir le profil")
                                        .font(.appCaption)
                                        .foregroundColor(.appTextSecondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .listRowBackground(glassRowBG(.statusPurple))
                    .listRowSeparatorTint(Color.appSeparator)

                    Section(themed: "Quotidien") {
                        // RitualView a son propre NavigationStack — fullScreenCover évite la collision
                        Button {
                            showRitual = true
                        } label: {
                            moreRowLabel(icon: "flame.fill", color: Color.appDanger,
                                         title: "Engagements", subtitle: nil)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .fullScreenCover(isPresented: $showRitual) {
                            RitualView()
                        }
                        MoreRow(icon: "fork.knife",      color: Color.forge, title: "Nutrition")    { NutritionView() }
                    }
                    .listRowBackground(glassRowBG(Color.appDanger))
                    .listRowSeparatorTint(Color.appSeparator)

                    Section(themed: "Entraînement") {
                        MoreRow(icon: "shippingbox.fill", color: .gray,   title: "Catalogue")    { CatalogueView() }
                        MoreRow(icon: "calendar",              color: .statusCyan,              title: "Historique") { HistoriqueView() }
                        MoreRow(icon: "chart.bar.fill",        color: .statusBlue,              title: "Stats")      { StatsView() }
                        MoreRow(icon: "note.text",             color: .statusBlue,              title: "Notes")      { NotesView() }
                        MoreRow(icon: "timer",                 color: Color.forge,                  title: "Timer")      { TimerView() }
                        MoreRow(icon: "mappin.and.ellipse",    color: Color.appWarning,     title: "Gym Finder") { GymFinderView() }
                    }
                    .listRowBackground(glassRowBG(.statusBlue))
                    .listRowSeparatorTint(Color.appSeparator)

                    Section(themed: "Corps & Santé") {
                        MoreRow(icon: "book.closed.fill",      color: .statusPurple,  title: "Manuel",
                                subtitle: "Ce que tes données disent de toi")             { ManualView() }
                        MoreRow(icon: "scalemass.fill",         color: .appSuccess,    title: "Composition")           { BodyCompView() }
                        MoreRow(icon: "figure.run",             color: .statusCyan,    title: "Cardio")                { CardioView() }
                        MoreRow(icon: "wallet.pass.fill",       color: Color.forge,    title: "Budget & Finances")     { BudgetView() }
                        MoreRow(icon: "brain.fill",            color: .statusCyan,    title: "Mental & Âme",
                                subtitle: "Mesures · Pratique · The Void")                { MentalAmeView() }
                    }
                    .listRowBackground(glassRowBG(.appSuccess))
                    .listRowSeparatorTint(Color.appSeparator)

                    Section(themed: "Esprit & Identité") {
                        MoreRow(icon: "lock.shield.fill",     color: Color.forge,                   title: "War Room",   subtitle: "Résistance aux habitudes difficiles") { WarRoomGateView() }
                        MoreRow(icon: "star.fill",            color: .statusYellow,                 title: "XP & Niveau")   { XPView() }
                    }
                    .listRowBackground(glassRowBG(.statusPurple))
                    .listRowSeparatorTint(Color.appSeparator)

                    Section(themed: "Réglages") {
                        MoreRow(icon: "gearshape.fill",   color: .statusPurple, title: "Paramètres",
                                subtitle: "Affichage, entraînement, santé et notifications") { SettingsView() }
                    }
                    .listRowBackground(glassRowBG(.gray))
                    .listRowSeparatorTint(Color.appSeparator)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .themeNavigationTitle("Plus")
            .navigationBarTitleDisplayMode(.large)
            .fullScreenCover(isPresented: $showNutritionDirect) { NutritionView() }
        }
    }

    private var profileAvatar: some View {
        ProfileAvatarView(profile: api.dashboard?.profile, size: 52)
    }

    private func glassRowBG(_ color: Color) -> some View {
        Color.appCard
    }

    // Label identique à MoreRow mais sans NavigationLink (pour les vues avec NavigationStack propre)
    @ViewBuilder
    private func moreRowLabel(icon: String, color: Color, title: String, subtitle: String?) -> some View {
        HStack(spacing: 14) {
            MoreIconTile(color: color) {
                Image(systemName: icon)
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.appBody.weight(.medium)).foregroundColor(.appTextPrimary)
                if let sub = subtitle {
                    Text(sub).font(.appCaption).foregroundColor(.appTextSecondary)
                }
            }
        }
        .padding(.vertical, 5)
    }
}

/// Tuile d'icône des rangées Plus / Paramètres. listStyle .playlist (Lecteur) : écran encastré (fond inset, biseau
/// enfoncé), icône à sa couleur. Sinon : dégradé de la couleur, ombre (d'origine).
struct MoreIconTile<Icon: View>: View {
    let color: Color
    /// Alignement de l'icône dans la tuile d'origine (MoreRow : haut droite, celui de son ZStack d'avant).
    var alignment: Alignment = .center
    @ViewBuilder let icon: Icon

    var body: some View {
        if AppTheme.shared.identity.listStyle.isPlaylist {
            let radius = AppTheme.shared.identity.fieldRadius
            icon
                .frame(width: 36, height: 36)
                .background(Color.appSurfaceInset, in: RoundedRectangle(cornerRadius: radius))
                .overlay { ThemeBevelView(bevel: AppTheme.shared.identity.button.bevel, pressed: true, cornerRadius: radius) }
        } else {
            ZStack(alignment: alignment) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(LinearGradient(colors: [color.opacity(0.25), color.opacity(0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 36, height: 36)
                    .shadow(color: color.opacity(0.2), radius: 4, y: 2)
                icon
            }
        }
    }
}

struct MoreRow<Destination: View>: View {
    let icon: String
    let color: Color
    let title: String
    var subtitle: String? = nil
    var badge: Bool = false
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 14) {
                ZStack(alignment: .topTrailing) {
                    MoreIconTile(color: color, alignment: .topTrailing) {
                        Image(systemName: icon)
                            .font(.appBody.weight(.semibold))
                            .foregroundColor(color)
                    }
                    if badge {
                        Circle()
                            .fill(Color.forge)
                            .frame(width: 9, height: 9)
                            .offset(x: 3, y: -3)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.appBody.weight(.medium))
                        .foregroundColor(.appTextPrimary)
                    if let sub = subtitle {
                        Text(sub)
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                    }
                }
                if badge {
                    Spacer()
                    Text("À faire")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.forge.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
            .padding(.vertical, 5)
        }
    }
}
