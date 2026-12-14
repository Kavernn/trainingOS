import SwiftUI

struct CreateVariantSheet: View {
    let originalName: String
    /// exercises.id de la source (programme_data.inventory_ids). nil → création impossible, dit.
    let sourceId: String?
    /// Noms du catalogue : bouton désactivé si le nom est déjà pris (le serveur refuse aussi, 409).
    let existingNames: [String]
    let originalMuscles: [String]
    let originalPattern: String
    let originalScheme: String
    let originalCategory: String
    let onCreated: (String) -> Void   // called with the new exercise name after catalogue save

    @State private var variantName: String
    @State private var selectedType: String
    @State private var showPreview = false
    @State private var isSaving = false
    @State private var errorMessage: String? = nil
    @Environment(\.dismiss) private var dismiss

    /// Clés weight_type canoniques (champ d'équipement unique) ; le serveur en déduit `type`.
    private let availableTypes = ["barbell", "dumbbell", "machine", "cable_single", "cable_double", "bodyweight"]
    private func typeLabel(_ t: String) -> String {
        switch t {
        case "barbell":      return "Barre"
        case "dumbbell":     return "Haltères"
        case "bodyweight":   return "Poids corps"
        case "cable_single": return "Câble"
        case "cable_double": return "Câble ×2"
        default:             return "Machine"
        }
    }

    static func isNameTaken(_ name: String, in names: [String]) -> Bool {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return names.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == key }
    }
    private var trimmedName: String { variantName.trimmingCharacters(in: .whitespaces) }
    private var nameTaken: Bool { Self.isNameTaken(trimmedName, in: existingNames) }
    private var canPreview: Bool { !trimmedName.isEmpty && !nameTaken && sourceId != nil }

    init(originalName: String, sourceId: String?, existingNames: [String],
         originalMuscles: [String], originalPattern: String,
         originalScheme: String, originalCategory: String, onCreated: @escaping (String) -> Void) {
        self.originalName     = originalName
        self.sourceId         = sourceId
        self.existingNames    = existingNames
        self.originalMuscles  = originalMuscles
        self.originalPattern  = originalPattern
        self.originalScheme   = originalScheme
        self.originalCategory = originalCategory
        self.onCreated        = onCreated
        // Default variant name: prefix first token of type
        _variantName  = State(initialValue: originalName)
        _selectedType = State(initialValue: "barbell")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if showPreview {
                    previewView
                } else {
                    formView
                }
            }
            .themeNavigationTitle(showPreview ? "Confirmer la variante" : "Nouvelle variante")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if showPreview {
                        Button("Modifier") { showPreview = false }
                            .foregroundColor(Color.appTextSecondary)
                    } else {
                        Button("Annuler") { dismiss() }
                            .foregroundColor(Color.appTextSecondary)
                    }
                }
            }
        }
    }

    // MARK: - Form

    private var formView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Name field
                fieldBlock(label: "NOM") {
                    TextField("Nom de l'exercice", text: $variantName)
                        .foregroundColor(.appTextPrimary)
                        .font(.appBody)
                }
                if nameTaken {
                    Text("Un exercice porte déjà ce nom — choisis-en un autre.")
                        .font(.appLabel).foregroundColor(.statusRed)
                }
                if sourceId == nil {
                    Text("Exercice source introuvable au catalogue — variante impossible.")
                        .font(.appLabel).foregroundColor(.statusRed)
                }

                // Type picker
                fieldBlock(label: "TYPE D'ÉQUIPEMENT") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(availableTypes, id: \.self) { t in
                                Button {
                                    selectedType = t
                                } label: {
                                    Text(typeLabel(t))
                                        .font(.appLabel.weight(.semibold))
                                        .foregroundColor(selectedType == t ? Color.onAccent : Color.appTextSecondary)
                                        .padding(.horizontal, 14).padding(.vertical, 8)
                                        .background(selectedType == t ? Color.forge : Color.appSurfaceInset)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Read-only fields
                fieldBlock(label: "MUSCLES CIBLÉS") {
                    Text(originalMuscles.isEmpty ? "—" : originalMuscles.joined(separator: ", "))
                        .foregroundColor(Color.appTextSecondary)
                        .font(.system(size: 14))
                }
                fieldBlock(label: "MOUVEMENT") {
                    Text(originalPattern.isEmpty ? "—" : originalPattern)
                        .foregroundColor(Color.appTextSecondary)
                        .font(.system(size: 14))
                }
                fieldBlock(label: "SCHÈME") {
                    Text(originalScheme.isEmpty ? "—" : originalScheme)
                        .foregroundColor(Color.appTextSecondary)
                        .font(.system(size: 14))
                }

                // Prévisualiser
                Button {
                    withAnimation { showPreview = true }
                } label: {
                    Text("Prévisualiser")
                        .font(.appBody.weight(.bold))
                        .foregroundColor(canPreview ? Color.onAccent : Color.appTextDisabled)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(canPreview ? Color.forge : Color.clear)
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(canPreview ? Color.clear : Color.appTextDisabled, lineWidth: 1.5))   // Désactivé : contour, jamais une couleur plus pâle.
                        .cornerRadius(14)
                }
                .buttonStyle(.plain)
                .disabled(!canPreview)
                .padding(.top, 8)
            }
            .padding(20)
        }
        .dismissKeyboardOnTap()
    }

    // MARK: - Preview / Confirmation

    private var previewView: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    // Fiche
                    VStack(alignment: .leading, spacing: 14) {
                        Text(variantName)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.appTextPrimary)

                        Divider().background(Color.appSeparatorStrong)

                        infoRow(icon: "dumbbell.fill",     label: "Équipement", value: typeLabel(selectedType))
                        infoRow(icon: "figure.strengthtraining.traditional", label: "Muscles",
                                value: originalMuscles.isEmpty ? "—" : originalMuscles.joined(separator: ", "))
                        infoRow(icon: "arrow.up.right",    label: "Mouvement",  value: originalPattern.isEmpty ? "—" : originalPattern)
                        infoRow(icon: "list.number",       label: "Schème",     value: originalScheme.isEmpty ? "—" : originalScheme)
                        infoRow(icon: "tag",               label: "Catégorie",  value: originalCategory.isEmpty ? "—" : originalCategory)
                    }
                    .padding(20)
                    .background(Color.appSurfaceInset)
                    .cornerRadius(16)

                    if let err = errorMessage {
                        Text(err)
                            .font(.appLabel)
                            .foregroundColor(.statusRed)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(20)
            }

            // Confirm button
            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 8) {
                    if isSaving {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Color.onAccent))
                            .scaleEffect(0.85)
                    }
                    Text(isSaving ? "Enregistrement…" : "Confirmer et ajouter au catalogue")
                        .font(.appBody.weight(.bold))
                        .foregroundColor(Color.onAccent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.forge)
                .cornerRadius(14)
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .padding(20)
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func fieldBlock<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.appCaption.weight(.bold))
                .tracking(1)
                .foregroundColor(Color.appTextSecondary)
            content()
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.appSurfaceInset)
                .cornerRadius(10)
        }
    }

    @ViewBuilder
    private func infoRow(icon: String, label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.appLabel)
                .foregroundColor(Color.forge)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.appCaption.weight(.bold))
                    .tracking(0.5)
                    .foregroundColor(Color.appTextSecondary)
                Text(value)
                    .font(.system(size: 14))
                    .foregroundColor(.appTextPrimary)
            }
            Spacer()
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        guard let sourceId else {
            isSaving = false
            errorMessage = "Exercice source introuvable au catalogue — variante impossible."
            return
        }
        do {
            let saved = try await APIService.shared.createExerciseVariant(
                sourceId: sourceId, name: trimmedName, equipment: selectedType)
            await MainActor.run {
                isSaving = false
                onCreated(saved)
                dismiss()
            }
        } catch {
            // 404 / 409 / 422 : message du serveur affiché tel quel (APIError.serverError).
            await MainActor.run {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
