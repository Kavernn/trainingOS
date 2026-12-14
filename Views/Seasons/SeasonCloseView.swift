import SwiftUI
import Combine

struct SeasonCloseView: View {
    let season: Season
    let onSealed: () -> Void

    @State private var step: CloseStep = .capture
    @State private var report: SeasonReport?
    @State private var customTitle = ""
    @State private var personalNote = ""
    @State private var editingTitle = false
    @State private var isSaving = false
    @State private var appeared = false
    @State private var closeError: String?

    private var closeErrorBinding: Binding<Bool> {
        Binding(get: { closeError != nil },
                set: { if !$0 { closeError = nil } })
    }

    var body: some View {
        ZStack {
            Color.appBg.ignoresSafeArea()
            switch step {
            case .capture:  captureView
            case .report:   reportStep
            case .title:    titleStep
            case .note:     noteStep
            case .seal:     sealStep
            }
        }
        .animation(.easeInOut(duration: 0.5), value: step)
        .task { await performClose() }
        .alert("Erreur", isPresented: closeErrorBinding) {
            Button("Réessayer") { Task { await performClose() } }
            Button("Annuler", role: .cancel) { onSealed() }
        } message: {
            Text(closeError ?? "")
        }
    }

    // MARK: - Capture

    private var captureView: some View {
        VStack(spacing: 24) {
            Spacer()
            ProgressView().tint(Color.forge).scaleEffect(1.4)
            Text("Capture de ta saison en cours…")
                .font(.system(size: 14, weight: .light, design: .monospaced))
                .foregroundStyle(Color.appTextSecondary)
                .tracking(1)
            Spacer()
        }
    }

    // MARK: - Report

    private var reportStep: some View {
        NavigationStack {
            Group {
                if let r = report {
                    SeasonReportView(report: r)
                } else {
                    ProgressView().tint(Color.forge)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Continuer") {
                        if let r = report { customTitle = r.title }
                        withAnimation { step = .title }
                    }
                    .foregroundStyle(Color.forge)
                    .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Title reveal

    private var titleStep: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 24) {
                if editingTitle {
                    TextField("Titre de la saison", text: $customTitle)
                        .font(.system(size: 22, weight: .black, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(arcColor)
                        .padding(.horizontal, 32)
                        .submitLabel(.done)
                        .onSubmit { editingTitle = false }
                } else {
                    Text(customTitle.isEmpty ? report?.title ?? "" : customTitle)
                        .font(.system(size: 22, weight: .black, design: .monospaced))
                        .foregroundStyle(arcColor)
                        .tracking(1)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Button(editingTitle ? "Valider" : "Changer le titre") {
                    editingTitle.toggle()
                }
                .font(.appLabel)
                .foregroundStyle(Color.appTextSecondary)
            }
            Spacer()
            Button("Continuer") {
                withAnimation { step = .note }
            }
            .font(.appBody.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 32)
            .padding(.vertical, 14)
            .background(Color.appCard, in: Capsule())
            .padding(.bottom, 52)
        }
    }

    // MARK: - Personal note

    private var noteStep: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 20) {
                Text("Un mot pour toi-même dans 2 ans.")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)

                ZStack(alignment: .topLeading) {
                    if personalNote.isEmpty {
                        Text("Optionnel…")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(Color.appTextSecondary)
                            .padding(.horizontal, 4).padding(.top, 8)
                    }
                    TextEditor(text: $personalNote)
                        .font(.system(size: 16, weight: .light))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100, maxHeight: 160)
                        .tint(Color.forge)
                        .onChange(of: personalNote) { _, v in
                            if v.count > 280 { personalNote = String(v.prefix(280)) }
                        }
                }
                .padding(.horizontal, 32)

                Text("\(personalNote.count)/280")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.appTextSecondary)
            }
            Spacer()
            Button("Sceller cette saison") {
                Task { await saveSeal() }
            }
            .disabled(isSaving)
            .font(.system(size: 15, weight: .bold, design: .monospaced))
            .foregroundStyle(Color.primary)
            .tracking(2)
            .padding(.horizontal, 32)
            .padding(.vertical, 14)
            .background(Color.forge.opacity(0.15), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.forge.opacity(0.4), lineWidth: 1))
            .padding(.bottom, 52)
        }
    }

    // MARK: - Seal

    private var sealStep: some View {
        VStack(spacing: 32) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 60))
                .foregroundStyle(arcColor)
            VStack(spacing: 8) {
                Text("SCELLÉE")
                    .font(.system(size: 22, weight: .black, design: .monospaced))
                    .foregroundStyle(arcColor)
                    .tracking(4)
                Text(customTitle.isEmpty ? report?.title ?? "" : customTitle)
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Spacer()
            Button("Fermer") { onSealed() }
                .font(.appBody.weight(.semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 32)
                .padding(.vertical, 14)
                .background(Color.appCard, in: Capsule())
                .padding(.bottom, 52)
        }
    }

    // MARK: - Actions

    private func performClose() async {
        do {
            let r = try await APIService.shared.closeSeason(id: season.id)
            await MainActor.run {
                report = r
                if let r { customTitle = r.title }
                withAnimation { step = .report }
            }
        } catch {
            await MainActor.run {
                closeError = "La saison n'a pas pu être fermée — vérifie ta connexion et réessaie."
            }
        }
    }

    private func saveSeal() async {
        guard let r = report else { return }
        isSaving = true
        closeError = nil
        defer { Task { @MainActor in isSaving = false } }

        var fields: [String: Any] = [:]
        let finalTitle = customTitle.trimmingCharacters(in: .whitespaces)
        if !finalTitle.isEmpty && finalTitle != r.title {
            fields["custom_title"] = finalTitle
        }
        if !personalNote.trimmingCharacters(in: .whitespaces).isEmpty {
            fields["personal_note"] = personalNote
        }

        if !fields.isEmpty {
            do {
                _ = try await APIService.shared.updateSeason(id: r.season.id, fields: fields)
            } catch APIError.serverError(_, let msg) {
                await MainActor.run {
                    closeError = msg.isEmpty ? "La saison n'a pas pu être scellée — réessaie." : msg
                }
                return
            } catch {
                await MainActor.run {
                    closeError = "La saison n'a pas pu être scellée — vérifie ta connexion et réessaie."
                }
                return
            }
        }
        // Succès serveur (ou pas de champ à sauver) UNIQUEMENT :
        // haptic + passage à l'étape .seal.
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        await MainActor.run { withAnimation { step = .seal } }
    }

    private var arcColor: Color {
        switch report?.arc {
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

private enum CloseStep { case capture, report, title, note, seal }
