import SwiftUI

struct ArsenalView: View {
    @ObservedObject var vm: WarRoomViewModel
    @Binding var showAdd: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header

                if vm.arsenal.isEmpty {
                    emptyState
                } else {
                    let grouped = Dictionary(grouping: vm.arsenal, by: \.category)
                    ForEach(ArsenalCategory.allCases, id: \.self) { cat in
                        if let items = grouped[cat], !items.isEmpty {
                            categorySection(cat, items: items)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBg)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("TON ARSENAL")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.forge)
                    .tracking(3)
                Text("Déploie une arme dès la 1ère seconde.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
            }
            Spacer()
            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.forge)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.slash")
                .font(.system(size: 32))
                .foregroundStyle(Color.appTextSecondary)
            Text("Arsenal vide — ajoute tes armes.")
                .font(.system(size: 14))
                .foregroundStyle(Color.appTextSecondary)
            Button("Ajouter") { showAdd = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.forge)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
    }

    private func categorySection(_ cat: ArsenalCategory, items: [WarRoomArsenalItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(cat.label.uppercased(), systemImage: cat.icon)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.appTextSecondary)
                .tracking(2)

            ForEach(items) { item in
                arsenalRow(item)
            }
        }
    }

    private func arsenalRow(_ item: WarRoomArsenalItem) -> some View {
        HStack(spacing: 12) {
            Text(item.label)
                .font(.appBody.weight(.medium))
                .foregroundStyle(Color.primary)

            Spacer()

            if item.useCount > 0 {
                Text("×\(item.useCount)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.appTextSecondary)
            }

            Button {
                Task { await vm.deployWeapon(item) }
            } label: {
                Text("DÉPLOYER")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.forge)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.forge.opacity(0.12), in: Capsule())
            }
        }
        .padding(14)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 12))
        .contextMenu {
            Button(role: .destructive) {
                Task { await vm.deleteWeapon(item) }
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }
}

// MARK: - Add Arsenal Sheet

struct AddArsenalView: View {
    @ObservedObject var vm: WarRoomViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var label:    String          = ""
    @State private var category: ArsenalCategory = .physical
    @State private var saving    = false
    @State private var addError: String?
    @State private var isQueued  = false

    var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Arme") {
                    TextField("Ex : Appeler Mathieu", text: $label)
                }
                .listRowBackground(Color.appCard)

                Section(themed: "Catégorie") {
                    Picker("Catégorie", selection: $category) {
                        ForEach(ArsenalCategory.allCases, id: \.self) { c in
                            Label(c.label, systemImage: c.icon).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .listRowBackground(Color.appCard)

                if isQueued {
                    Text("Ajout en attente — sera envoyé à la reconnexion")
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.appCard)
                }
                if let msg = addError {
                    Text(msg)
                        .font(.appCaption)
                        .foregroundColor(.appDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.appCard)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appBg)
            .themeNavigationTitle("Nouvelle arme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                        .foregroundStyle(Color.appTextSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ajouter") { save() }
                        .font(.appBody.weight(.semibold))
                        .foregroundStyle(Color.forge)
                        .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
    }

    private func save() {
        saving = true
        addError = nil
        isQueued = false
        Task {
            defer { saving = false }
            do {
                _ = try await APIService.shared.addArsenalItem(
                    label: label.trimmingCharacters(in: .whitespaces),
                    category: category
                )
                await vm.loadArsenal()
                dismiss()
            } catch APIError.queuedOffline {
                isQueued = true
                // Sheet reste ouverte : l'utilisateur voit "en attente" ; au rejeu
                // la mutation sera visible dans l'arsenal au prochain loadArsenal.
                // Pour ne pas bloquer le flow, on dismiss après notification brève.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await vm.loadArsenal()
                dismiss()
            } catch APIError.serverError(_, let msg) {
                addError = msg.isEmpty ? "Erreur serveur" : msg
            } catch {
                addError = "Erreur réseau — réessaie"
            }
        }
    }
}

// MARK: - Coup de main (maquette War Room : « Respire. Choisis une arme. »)

/// Déployer une arme programme « Tu as tenu ? » à +10 min (NotificationService.WarRoomHold) ;
/// la réponse (ici ou depuis la notification) note la tentation liée à l'arme, déclencheur facultatif.
struct CoupDeMainView: View {
    @ObservedObject var vm: WarRoomViewModel
    var loads = true
    @State private var deployingId: String?
    @State private var trigger: TriggerContext?
    @State private var answering = false

    static let triggers: [TriggerContext] = [.boredom, .celebration, .stress, .exhaustion, .custom]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appCardSpacing + 4) {
                Text("Respire. Choisis une arme.")
                    .font(.appTitle)
                    .foregroundStyle(Color.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if vm.arsenal.isEmpty {
                    Text("Arsenal vide : ajoute tes armes dans l’onglet Arsenal.")
                        .font(.appBody)
                        .foregroundStyle(Color.appTextSecondary)
                } else {
                    ForEach(vm.arsenal) { item in weaponButton(item) }
                }

                if let pending = vm.holdPending { holdCard(pending) }

                Text("Une notification te pose la question 10 minutes après le déploiement : la tentation est notée sans que tu aies à y penser.")
                    .font(.appCaption)
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.appPagePadding)
        }
        .background(Color.appBg)
        .themeNavigationTitle("Coup de main")
        .navigationBarTitleDisplayMode(.inline)
        .task { if loads { await vm.loadArsenal() } }
    }

    private func weaponButton(_ item: WarRoomArsenalItem) -> some View {
        let selected = vm.holdPending?.weaponLabel == item.label
        return Button {
            Task {
                deployingId = item.id
                await vm.deployWeapon(item)
                deployingId = nil
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label)
                    .font(.appHeadline)
                    .foregroundStyle(Color.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.subtitle ?? item.category.label)
                    .font(.appCaption)
                    .foregroundStyle(selected ? Color.accentOnSurface : Color.appTextSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(16)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selected ? Color.forge : Color.appSeparator, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(deployingId != nil)
        .accessibilityHint("Déploie l’arme ; on te demandera dans 10 minutes si tu as tenu")
    }

    private func holdCard(_ pending: NotificationService.WarRoomHold.Pending) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ARME DÉPLOYÉE · \(pending.weaponLabel.uppercased())")
                .font(.appLabel.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Tu as tenu ?")
                .font(.appHeadline)
                .foregroundStyle(Color.appTextPrimary)
            HStack(spacing: 10) {
                PrimaryButton(title: "J’ai tenu", size: .medium, isLoading: answering) { answer(held: true) }
                PrimaryButton(title: "J’ai cédé", style: .outlined, size: .medium, isDisabled: answering) { answer(held: false) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Qu’est-ce qui l’a déclenché ? (facultatif)")
                    .font(.appCaption)
                    .foregroundStyle(Color.appTextSecondary)
                WarRoomChipFlow(items: Self.triggers, selected: $trigger)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func answer(held: Bool) {
        Task {
            answering = true
            await vm.answerHold(held: held, context: trigger)
            trigger = nil
            answering = false
        }
    }
}

/// Puces de déclencheur, retour à la ligne (jamais de débordement horizontal).
struct WarRoomChipFlow: View {
    let items: [TriggerContext]
    @Binding var selected: TriggerContext?

    var body: some View {
        WarRoomFlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let on = selected == item
                Button { selected = on ? nil : item } label: {
                    Text(item.label)
                        .font(.appLabel)
                        .foregroundStyle(on ? Color.onAccent : Color.appTextPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(on ? Color.forge : Color.appCard))
                        .overlay(Capsule().strokeBorder(on ? Color.forge : Color.appSeparator, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Disposition en lignes (Layout natif) : les éléments passent à la ligne suivante.
struct WarRoomFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            row = max(row, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
