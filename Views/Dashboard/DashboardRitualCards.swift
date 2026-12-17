import SwiftUI

// MARK: - Quick War Room Trigger Sheet

struct QuickWarRoomTriggerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedContext: TriggerContext = .stress
    @State private var intensity: Double = 5
    @State private var yielded = false
    @State private var isSaving = false
    @State private var saved = false
    @State private var triggerError: String?
    @State private var isQueued = false

    private let contexts: [TriggerContext] = [.stress, .social, .boredom, .pain, .celebration, .exhaustion]

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()

                VStack(spacing: 24) {
                    // Context picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CONTEXTE")
                            .font(.appCaption.weight(.bold))
                            .foregroundColor(Color.appTextSecondary)
                            .tracking(0.8)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(contexts, id: \.rawValue) { ctx in
                                Button {
                                    withAnimation(.spring(response: 0.25)) { selectedContext = ctx }
                                } label: {
                                    Text(ctx.label)
                                        .font(.appCaption.weight(selectedContext == ctx ? .bold : .regular))
                                        .foregroundColor(selectedContext == ctx ? Color.onDanger : Color.appOnSurface)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(selectedContext == ctx ? Color.appDanger : Color.appSurfaceInset)
                                        .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Intensity
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("INTENSITÉ")
                                .font(.appCaption.weight(.bold))
                                .foregroundColor(Color.appTextSecondary)
                                .tracking(0.8)
                            Spacer()
                            Text("\(Int(intensity))/10")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundColor(intensity >= 7 ? Color.appDanger : Color.appTextPrimary)
                        }
                        Slider(value: $intensity, in: 1...10, step: 1)
                            .tint(Color.appDanger)
                    }

                    // Yielded toggle
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("J'ai cédé")
                                .font(.appLabel.weight(.semibold))
                                .foregroundColor(.appTextPrimary)
                            Text("Cochez si vous avez succombé à la tentation.")
                                .font(.appCaption)
                                .foregroundColor(Color.appTextSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $yielded)
                            .tint(Color.appToggle)
                            .labelsHidden()
                    }
                    .padding(14)
                    .background(Color.appSurfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))

                    Spacer()

                    if isQueued {
                        Text("Enregistrement en attente — hors ligne")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let msg = triggerError {
                        Text(msg)
                            .font(.appCaption)
                            .foregroundColor(.appDanger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Save
                    Button {
                        Task {
                            isSaving = true
                            triggerError = nil
                            isQueued = false
                            defer { Task { @MainActor in isSaving = false } }
                            do {
                                _ = try await APIService.shared.logTrigger(
                                    context: selectedContext,
                                    intensity: Int(intensity),
                                    yielded: yielded,
                                    contextNote: nil,
                                    heldWith: []
                                )
                                // Succès serveur UNIQUEMENT : état "saved" + dismiss.
                                await MainActor.run { saved = true }
                                try? await Task.sleep(nanoseconds: 600_000_000)
                                await MainActor.run { dismiss() }
                            } catch APIError.queuedOffline {
                                // En file : on dismiss après notification brève.
                                await MainActor.run { isQueued = true }
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                await MainActor.run { dismiss() }
                            } catch APIError.serverError(_, let msg) {
                                await MainActor.run {
                                    triggerError = msg.isEmpty ? "Erreur serveur" : msg
                                }
                            } catch {
                                await MainActor.run {
                                    triggerError = "Erreur réseau — réessaie"
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving {
                                ProgressView().tint(.onDanger)
                            } else if saved {
                                Image(systemName: "checkmark")
                            } else {
                                Image(systemName: "bolt.fill")
                                Text("Logger la tentation")
                                    .font(.appBody.weight(.bold))
                            }
                        }
                        .foregroundColor(.onDanger)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(Color.appDanger)
                        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving || saved)
                }
                .padding(20)
            }
            .themeNavigationTitle("Tentation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                        .font(.appLabel.weight(.regular))
                        .foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Color.appBg)
    }
}

// MARK: - Quick Battle Sheet (War Room victory / defeat)

struct QuickBattleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saved = false
    @State private var message: String?
    @State private var queued = false
    var onConfirmed: (String?) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                VStack(spacing: 28) {
                    Text("Comment s'est terminée la journée ?")
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)

                    HStack(spacing: 16) {
                        battleButton(
                            label: "VICTOIRE",
                            icon: "checkmark.seal.fill",
                            color: Color.appSuccess,
                            status: .victory
                        )
                        battleButton(
                            label: "DÉFAITE",
                            icon: "xmark.seal.fill",
                            color: Color.appDanger,
                            status: .lost
                        )
                    }

                    if saved {
                        Label("Enregistré", systemImage: "checkmark")
                            .font(.appLabel)
                            .foregroundColor(Color.appSuccess)
                    }

                    if let message {
                        Text(message).font(.appCaption).foregroundColor(.appTextSecondary)
                    }
                    Spacer()
                }
                .padding(24)
            }
            .themeNavigationTitle("Résultat du jour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                        .font(.appLabel.weight(.regular))
                        .foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Color.appBg)
    }

    @ViewBuilder
    private func battleButton(label: String, icon: String, color: Color, status: BattleStatus) -> some View {
        Button {
            guard !isSaving, !saved else { return }
            isSaving = true
            Task {
                let store = WarRoomProgressStore.shared
                if store.progress == nil { await store.refresh() }
                let before = store.progress
                let date = DateFormatter.isoDate.string(from: Date())
                do {
                    _ = try await APIService.shared.upsertBattle(date: date, status: status)
                    saved = true
                    let feedback = await store.confirmedVictory(date: date, status: status, before: before)
                    onConfirmed(feedback)
                    dismiss()
                } catch APIError.queuedOffline {
                    queued = true
                    message = "En attente de synchronisation. La victoire sera comptée après confirmation."
                } catch {
                    message = error.localizedDescription
                }
                isSaving = false
            }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 32))
                    .foregroundColor(color)
                Text(label)
                    .font(.appCaption.weight(.black))
                    .foregroundColor(color)
                    .tracking(0.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(color.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: .appCardRadius)
                    .stroke(color.opacity(0.3), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        }
        .buttonStyle(.plain)
        .disabled(isSaving || saved || queued)
    }
}


// MARK: - Evening Reminders Store (UserDefaults)

enum EveningRemindersStore {
    private static let key = "eveningReminders.items"

    static func get() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ items: [String]) {
        UserDefaults.standard.set(items, forKey: key)
    }

    static func add(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var items = get()
        items.append(trimmed)
        save(items)
    }

    static func remove(at index: Int) {
        var items = get()
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        save(items)
    }
}

// MARK: - MorningMoodPromptCard (invitation matinale à logger l'humeur, ~6h-14h si isDue)

struct MorningMoodPromptCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .font(.appLabel)
                        .foregroundColor(Color.statusYellow)
                    if !AppTheme.shared.identity.hasWindowBar {
                        Text("Humeur du matin")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(Color.appOnSurface)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appTextSecondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Comment tu te sens ce matin ?")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appOnSurface)
                    Text("30 secondes pour poser ton mood.")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(windowTitle: "Humeur du matin")
            .overlay(
                RoundedRectangle(cornerRadius: .appCardRadius)
                    .stroke(Color.statusYellow.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - EveningSleepCard (aide-mémoire bienveillant, après 20h)

struct EveningSleepCard: View {
    @State private var showSheet = false

    static let sleepTips: [(title: String, body: String)] = [
        ("Baisse les lumières",
         "Une heure avant de dormir, tamise les lumières vives. La lumière forte retarde la mélatonine, l'hormone qui prépare ton corps au sommeil."),
        ("Éloigne les écrans",
         "La lumière bleue des écrans trompe ton cerveau et le maintient en éveil. Si tu peux, pose le téléphone 30 minutes avant le lit, ou passe en mode nuit."),
        ("Garde la chambre fraîche",
         "Ton corps s'endort plus facilement quand il refroidit légèrement. Une pièce autour de 18-19°C aide la transition vers le sommeil profond."),
        ("Même heure, chaque soir",
         "La régularité compte autant que la durée. Te coucher et te lever à des heures stables cale ton horloge interne."),
        ("Laisse retomber la pression",
         "Le sommeil n'arrive pas sur commande. Quelques minutes de calme — respiration lente, lecture légère — signalent à ton corps qu'il peut lâcher prise."),
        ("La caféine reste longtemps",
         "Un café de fin d'après-midi peut encore agir au coucher. Si ton sommeil est fragile, coupe tôt dans la journée."),
    ]

    // Rotation stable : 1 conseil par jour calendaire (aperçu sur la carte)
    private var todayTip: (title: String, body: String) {
        let day = Calendar.mtl.ordinality(of: .day, in: .year, for: DisplayClock.now) ?? 1
        return Self.sleepTips[(day - 1) % Self.sleepTips.count]
    }

    var body: some View {
        Button { showSheet = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "moon.stars.fill")
                        .font(.appLabel)
                        .foregroundColor(Color.statusPurple)
                    if !AppTheme.shared.identity.hasWindowBar {
                        Text("Routine du soir")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(Color.appOnSurface)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appTextSecondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(todayTip.title)
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.appOnSurface)
                    Text(todayTip.body)
                        .font(.appCaption)
                        .foregroundColor(Color.appTextSecondary)
                        .lineLimitUnlessAccessibility(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(windowTitle: "Routine du soir")
            .overlay(
                RoundedRectangle(cornerRadius: .appCardRadius)
                    .stroke(Color.statusPurple.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showSheet) {
            EveningSleepSheet()
        }
    }
}

// MARK: - EveningSleepSheet (détail ouvrable : conseils + rappels perso + réveil)

struct EveningSleepSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reminders: [String] = EveningRemindersStore.get()
    @State private var newReminder: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    sleepTipsSection
                    remindersSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(Color.appBg)
            .themeNavigationTitle("Routine du soir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundColor(Color.forge)
                }
            }
        }
    }

    private var sleepTipsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("QUELQUES REPÈRES POUR UNE BONNE NUIT")
                .font(.appMicro.weight(.bold))
                .tracking(1.5)
                .foregroundColor(Color.appTextSecondary)
            ForEach(EveningSleepCard.sleepTips, id: \.title) { tip in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tip.title)
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(Color.appOnSurface)
                    Text(tip.body)
                        .font(.appCaption)
                        .foregroundColor(Color.appOnSurface)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MES RAPPELS")
                .font(.appMicro.weight(.bold))
                .tracking(1.5)
                .foregroundColor(Color.appTextSecondary)

            if reminders.isEmpty {
                Text("Ajoute un rappel personnel pour le soir.")
                    .font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
                    .italic()
            } else {
                ForEach(Array(reminders.enumerated()), id: \.offset) { idx, item in
                    HStack(spacing: 10) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 5))
                            .foregroundColor(Color.statusPurple)
                        Text(item)
                            .font(.appCaption)
                            .foregroundColor(Color.appOnSurface)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button {
                            EveningRemindersStore.remove(at: idx)
                            reminders = EveningRemindersStore.get()
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.appCaption)
                                .foregroundColor(Color.statusRed)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                }
            }

            HStack(spacing: 8) {
                TextField("Nouveau rappel…", text: $newReminder)
                    .font(.appCaption)
                    .padding(8)
                    .background(Color.appCard)
                    .cornerRadius(.appPillRadius)
                    .submitLabel(.done)
                    .onSubmit { addReminder() }
                Button { addReminder() } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.appBody)
                        .foregroundColor(canAddReminder ? Color.forge : Color.appTextSecondary)
                }
                .buttonStyle(.plain)
                .disabled(!canAddReminder)
            }
            .padding(.top, 6)
        }
    }

    private var canAddReminder: Bool {
        !newReminder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func addReminder() {
        guard canAddReminder else { return }
        EveningRemindersStore.add(newReminder)
        newReminder = ""
        reminders = EveningRemindersStore.get()
    }

}
