import SwiftUI

/// Source unique de la clé et de la valeur par défaut du repos automatique.
/// Toute lecture via @AppStorage passe par ces deux constantes.
enum AutoRestPreference {
    static let key = "auto_start_rest_timer"
    static let defaultValue = true
}

/// Écran Focus Effort/Repos (étape 4) : source unique de la clé et du défaut. Désactivé par défaut ;
/// la liste reste le repli complet.
enum FocusModePreference {
    static let key = "focus_mode_enabled"
    static let defaultValue = false
}

/// Focus ne s'applique qu'aux exercices à reps (v1) ; les autres restent en liste.
enum FocusEligibility {
    static func isEligible(trackingType: String) -> Bool { trackingType == "reps" }
}

struct TrainingSettingsView: View {
    @AppStorage(AutoRestPreference.key) private var autoStartTimer = AutoRestPreference.defaultValue
    @AppStorage(FocusModePreference.key) private var focusMode = FocusModePreference.defaultValue
    @AppStorage("show_rir_column")       private var showRIRColumn  = false
    @AppStorage("increment_upper_kg")    private var upperKg: Double = 1.25
    @AppStorage("increment_lower_kg")    private var lowerKg: Double = 2.5
    @AppStorage("increment_upper_lbs")   private var upperLbs: Double = 2.5
    @AppStorage("increment_lower_lbs")   private var lowerLbs: Double = 5.0
    @AppStorage("warmup_pct_1")          private var warmupPct1: Int = 40
    @AppStorage("warmup_pct_2")          private var warmupPct2: Int = 60
    @AppStorage("warmup_pct_3")          private var warmupPct3: Int = 80
    @ObservedObject private var units = UnitSettings.shared

    var body: some View {
        ZStack {
            AmbientBackground(color: Color.forge)

            List {
                Section(themed: "Séances") {
                    Toggle(isOn: $autoStartTimer) {
                        settingsLabel(icon: "timer", color: Color.forge,
                                      title: "Repos automatique entre les séries",
                                      subtitle: "Lance le repos à la fin de chaque série, sauf la dernière de l'exercice")
                    }
                    .tint(Color.appToggle)
                    Toggle(isOn: $focusMode) {
                        settingsLabel(icon: "scope", color: Color.forge,
                                      title: "Mode Focus (expérimental)",
                                      subtitle: "Un exercice à la fois en grands chiffres pendant la séance")
                    }
                    .tint(Color.appToggle)
                    Toggle(isOn: $showRIRColumn) {
                        settingsLabel(icon: "gauge.medium", color: Color.forge,
                                      title: "Afficher la colonne RIR",
                                      subtitle: "Reps In Reserve dans la carte d'exercice")
                    }
                    .tint(Color.appToggle)
                }
                .listRowBackground(Color.appCard)
                .listRowSeparatorTint(Color.appSeparator)

                Section(themed: "Progression") {
                    if units.isKg {
                        stepperRow(icon: "arrow.up", color: .statusBlue,
                                   title: "Incrément upper body",
                                   subtitle: "Épaules, pecs, dos, bras",
                                   value: $upperKg,
                                   step: 0.25, range: 0.25...5.0,
                                   unit: "kg")
                        stepperRow(icon: "arrow.up.circle", color: .teal,
                                   title: "Incrément lower body",
                                   subtitle: "Squat, soulevé de terre, leg press",
                                   value: $lowerKg,
                                   step: 0.5, range: 0.5...10.0,
                                   unit: "kg")
                    } else {
                        stepperRow(icon: "arrow.up", color: .statusBlue,
                                   title: "Incrément upper body",
                                   subtitle: "Épaules, pecs, dos, bras",
                                   value: $upperLbs,
                                   step: 0.5, range: 0.5...10.0,
                                   unit: "lbs")
                        stepperRow(icon: "arrow.up.circle", color: .teal,
                                   title: "Incrément lower body",
                                   subtitle: "Squat, soulevé de terre, leg press",
                                   value: $lowerLbs,
                                   step: 1.0, range: 1.0...20.0,
                                   unit: "lbs")
                    }
                }
                .listRowBackground(Color.appCard)
                .listRowSeparatorTint(Color.appSeparator)

                Section(themed: "Échauffement") {
                    warmupRow(label: "Set 1", pct: $warmupPct1, range: 10...70)
                    warmupRow(label: "Set 2", pct: $warmupPct2, range: 20...85)
                    warmupRow(label: "Set 3", pct: $warmupPct3, range: 40...95)
                    Text("Appliqués sur le poids de travail actuel pour générer les sets d'échauffement.")
                        .font(.system(size: 12))
                        .foregroundColor(.appTextSecondary)
                        .listRowBackground(Color.clear)
                }
                .listRowBackground(Color.appCard)
                .listRowSeparatorTint(Color.appSeparator)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .themeNavigationTitle("Entraînement")
        .navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder
    private func settingsLabel(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [color.opacity(0.25), color.opacity(0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.appBody.weight(.medium)).foregroundColor(.appTextPrimary)
                Text(subtitle).font(.appCaption).foregroundColor(.appTextSecondary)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func stepperRow(icon: String, color: Color, title: String, subtitle: String,
                             value: Binding<Double>, step: Double, range: ClosedRange<Double>, unit: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [color.opacity(0.25), color.opacity(0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.appBody.weight(.medium)).foregroundColor(.appTextPrimary)
                Text(subtitle).font(.appCaption).foregroundColor(.appTextSecondary)
            }
            Spacer()
            Stepper(
                value: value,
                in: range,
                step: step
            ) {
                Text(value.wrappedValue.truncatingRemainder(dividingBy: 1) == 0
                     ? "\(Int(value.wrappedValue)) \(unit)"
                     : String(format: "%.2g \(unit)", value.wrappedValue))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.appTextPrimary)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func warmupRow(label: String, pct: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(label)
                .font(.appBody.weight(.medium))
                .foregroundColor(.appTextPrimary)
                .frame(width: 40, alignment: .leading)
            Slider(value: Binding(
                get: { Double(pct.wrappedValue) },
                set: { pct.wrappedValue = Int($0) }
            ), in: Double(range.lowerBound)...Double(range.upperBound), step: 5)
            .tint(Color.forge)
            Text("\(pct.wrappedValue)%")
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.forge)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }
}
