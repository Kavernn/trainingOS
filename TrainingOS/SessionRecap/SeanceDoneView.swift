import SwiftUI

// MARK: - Lot 4 — onglet Séance, séance du jour terminée
// Présentation seule. Le récap vient de SessionRecapBuilder.build(saved:) (données enregistrées) ;
// « Demain » de TomorrowPlan.resolve. Une donnée absente = bloc masqué, jamais de valeur de secours.

/// Données de récupération du jour, telles qu'enregistrées (dashboard + recovery_log).
struct SeanceDoneRecovery {
    let totals: NutritionTotals?
    let settings: NutritionSettings?
    let targetCalories: Int?
    let hrv: Double?

    var proteinConsumed: Double? { totals?.proteines }
    var proteinTarget: Double? { settings?.proteines.flatMap { $0 > 0 ? $0 : nil } }
    /// Ligne protéines : seulement avec une cible, ou une consommation enregistrée.
    var showsProtein: Bool { proteinConsumed != nil && (proteinTarget != nil || (proteinConsumed ?? 0) > 0) }
    var isEmpty: Bool { !showsProtein && hrv == nil }
}

struct SeanceDoneContent<Continuation: View>: View {
    let sessionName: String
    let date: String
    let recap: SessionRecap?
    let unlogged: [(String, String)]
    let recovery: SeanceDoneRecovery
    let tomorrow: TomorrowPlan?
    let tomorrowExercises: [(String, String)]
    let comment: String?
    let resetDisabled: Bool
    let resetQueued: Bool
    let resetError: String?
    let onFinishRemaining: () -> Void
    let onOpenRecap: () -> Void
    let onEdit: (String) -> Void
    let onExtra: () -> Void
    let onReset: () -> Void
    @ViewBuilder let continuation: Continuation

    @State private var showAllLogged = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: .appSectionSpacing) {
                header
                if !unlogged.isEmpty {
                    FinishRemainingBlock(exercises: unlogged, onFinish: onFinishRemaining)
                }
                if let recap {
                    recapCard(recap)
                    loggedSection(recap.exercises)
                } else {
                    Text("Données non disponibles")
                        .font(.appLabel)
                        .foregroundColor(.appTextSecondary)
                }
                continuation
                if !recovery.isEmpty { recoverySection }
                if let tomorrow { tomorrowCard(tomorrow) }
                extraButton
                if let comment, !comment.isEmpty { commentSection(comment) }
                resetSection
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.appMicro.weight(.bold))
            .tracking(2)
            .foregroundColor(.appTextSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: 1. En-tête

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SÉANCE · \(RecapFormat.dayLabel(date).uppercased())")
                .font(.appCaption.weight(.semibold))
                .tracking(1.5)
                .foregroundColor(.appTextSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.appTitle)
                    .foregroundColor(.forge)
                    .accessibilityHidden(true)
                Text("\(SessionNameFormat.display(sessionName)), faite")
                    .font(.appTitle)
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 3. Ton récap

    private struct Figure: Identifiable {
        let id: String
        let value: String
        let label: String
    }

    private func figures(_ recap: SessionRecap) -> [Figure] {
        var out = [Figure(id: "records", value: "\(recap.records.count)",
                          label: recap.records.count > 1 ? "RECORDS" : "RECORD")]
        if let d = recap.volumeDeltaPct {
            let r = Int(d.rounded())
            out.append(Figure(id: "volume", value: r == 0 ? "=" : "\(r > 0 ? "+" : "−")\(abs(r)) %",
                              label: recap.volumeDeltaOnCommonExercises ? "VOLUME · EX. COMMUNS" : "VOLUME"))
        }
        if let duration = recap.durationMin {
            out.append(Figure(id: "duration", value: "\(Int(duration)) min", label: "DURÉE"))
        }
        return out
    }

    private func recapCard(_ recap: SessionRecap) -> some View {
        Button(action: onOpenRecap) {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("TON RÉCAP")
                if let title = recap.verdictTitle {
                    Text(title)
                        .font(.appHeadline)
                        .foregroundColor(.appTextPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 12) {
                    ForEach(figures(recap)) { figure in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(figure.value)
                                .font(.appCardMetric)
                                .foregroundColor(.appTextPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .monospacedDigit()
                            Text(figure.label)
                                .font(.appMicro.weight(.semibold))
                                .tracking(1)
                                .foregroundColor(.appTextSecondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack {
                    Spacer()
                    Text("Revoir ›")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.forge)
                }
            }
            .padding(.appCardInsetH)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
            .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.forge, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: .appCardRadius))
        }
        .buttonStyle(SpringButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre le récap de la séance")
    }

    // MARK: 4. Ce que tu as loggué

    private func loggedSection(_ lines: [RecapExerciseLine]) -> some View {
        let visible = showAllLogged ? lines : Array(lines.prefix(4))
        return VStack(alignment: .leading, spacing: .appCardSpacing) {
            sectionTitle("CE QUE TU AS LOGGUÉ")
            VStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.element.name) { index, line in
                    if index > 0 { Divider().background(Color.appSeparatorSubtle) }
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.name)
                                .font(.appLabel.weight(.semibold))
                                .foregroundColor(.appTextPrimary)
                            Text(RecapFormat.sets(line.todaySets, tracking: line.tracking))
                                .font(.appCaption)
                                .foregroundColor(.appTextSecondary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        Button { onEdit(line.name) } label: {
                            Image(systemName: "pencil")
                                .font(.appBody)
                                .foregroundColor(.appTextSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Modifier \(line.name)")
                    }
                    .padding(.leading, .appCardInsetH)
                    .padding(.vertical, 4)
                }
                if lines.count > 4 && !showAllLogged {
                    Divider().background(Color.appSeparatorSubtle)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showAllLogged = true }
                    } label: {
                        let n = lines.count - 4
                        Text("+ \(n) autre\(n > 1 ? "s" : "") exercice\(n > 1 ? "s" : "")")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.forge)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        }
    }

    // MARK: 5. Récupération ce soir

    private var recoverySection: some View {
        VStack(alignment: .leading, spacing: .appCardSpacing) {
            sectionTitle("RÉCUPÉRATION CE SOIR")
            VStack(alignment: .leading, spacing: 10) {
                if recovery.showsProtein, let consumed = recovery.proteinConsumed {
                    recoveryRow(label: "Protéines du jour",
                                value: recovery.proteinTarget.map { "\(Int(consumed)) / \(Int($0)) g" } ?? "\(Int(consumed)) g")
                }
                if let hrv = recovery.hrv {
                    recoveryRow(label: "HRV du matin", value: "\(Int(hrv.rounded())) ms")
                }
            }
            .padding(.appCardInsetH)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
            // Règle de conseil existante (onglet Nutrition) ; elle ne s'affiche que si une cible protéines existe.
            if recovery.showsProtein {
                NutritionActionMessage(totals: recovery.totals, settings: recovery.settings,
                                       targetCalories: recovery.targetCalories,
                                       hasEntries: (recovery.totals?.calories ?? 0) > 0 || (recovery.proteinConsumed ?? 0) > 0)
            }
        }
    }

    private func recoveryRow(label: String, value: String) -> some View {
        HStack {
            Text(label).font(.appLabel).foregroundColor(.appTextSecondary)
            Spacer()
            Text(value).font(.appLabel.weight(.bold)).foregroundColor(.appTextPrimary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 6. Demain

    @ViewBuilder
    private func tomorrowCard(_ plan: TomorrowPlan) -> some View {
        if case .session(let name, _) = plan.kind {
            NavigationLink {
                TomorrowSessionDetail(name: name, exercises: tomorrowExercises)
            } label: { tomorrowRow(plan) }
            .buttonStyle(.plain)
            .accessibilityHint("Voir la séance de demain")
        } else {
            tomorrowRow(plan)
        }
    }

    private func tomorrowRow(_ plan: TomorrowPlan) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(plan.weekday).font(.appMicro.weight(.bold)).tracking(1).foregroundColor(.appTextSecondary)
                Text("\(plan.day)").font(.appHeadline).foregroundColor(.appTextPrimary).monospacedDigit()
            }
            .frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.appSurfaceInset))
            VStack(alignment: .leading, spacing: 2) {
                Text("DEMAIN").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.appTextSecondary)
                switch plan.kind {
                case .session(let name, let count):
                    Text(SessionNameFormat.display(name)).font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                    Text("\(count) exercice\(count > 1 ? "s" : "")").font(.appCaption).foregroundColor(.appTextSecondary)
                case .rest:
                    Text("Repos").font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                }
            }
            Spacer()
            if case .session = plan.kind {
                Image(systemName: "chevron.right")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextSecondary)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .padding(.appCardInsetH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        .contentShape(RoundedRectangle(cornerRadius: .appCardRadius))
        .accessibilityElement(children: .combine)
    }

    // MARK: 7. Actions conservées

    private var extraButton: some View {
        Button(action: onExtra) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle").font(.appBody)
                Text("Faire une séance supplémentaire").font(.appBody.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.appSurfaceInset)
            .foregroundColor(.appTextSecondary)
            .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.appSeparator, lineWidth: .appHairline))
            .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        }
        .buttonStyle(SpringButtonStyle())
    }

    private func commentSection(_ comment: String) -> some View {
        VStack(alignment: .leading, spacing: .appCardSpacing) {
            sectionTitle("NOTE")
            Text(comment)
                .font(.appBody)
                .italic()
                .foregroundColor(.appTextPrimary)
                .padding(.appCardInsetH)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        }
    }

    private var resetSection: some View {
        VStack(spacing: 6) {
            Button(action: onReset) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.counterclockwise").font(.appBody)
                    Text("Réinitialiser la séance").font(.appBody.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.statusRed.opacity(0.08))
                .foregroundColor(.statusRed)
                .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.statusRed.opacity(0.24), lineWidth: .appHairline))
                .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
            }
            .buttonStyle(SpringButtonStyle())
            .disabled(resetDisabled)

            if resetQueued {
                Text("Suppression en attente — sera envoyée à la reconnexion")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let resetError {
                Text(resetError)
                    .font(.appCaption)
                    .foregroundColor(.appDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
    }
}

// MARK: - Bloc « N exercices non loggués » (inchangé fonctionnellement, extrait de SeanceView)

struct FinishRemainingBlock: View {
    let exercises: [(String, String)]
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.appLabel)
                    .foregroundColor(.statusYellow)
                Text("\(exercises.count) exercice\(exercises.count > 1 ? "s" : "") non loggé\(exercises.count > 1 ? "s" : "")")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(exercises.prefix(3), id: \.0) { exercise in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.statusYellow.opacity(0.4))
                            .frame(width: 4, height: 4)
                        Text(exercise.0)
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                    }
                }
                if exercises.count > 3 {
                    Text("+ \(exercises.count - 3) autre\(exercises.count - 3 > 1 ? "s" : "")…")
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                }
            }
            Button(action: onFinish) {
                Text("Finir la séance")
                    .font(.appBody.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.statusYellow.opacity(0.18))
                    .foregroundColor(.statusYellow)
                    .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: .appCardRadius)
                            .stroke(Color.statusYellow.opacity(0.35), lineWidth: .appHairline)
                    )
            }
            .buttonStyle(SpringButtonStyle())
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .background(Color.statusYellow.opacity(0.07))
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(Color.statusYellow.opacity(0.2), lineWidth: .appHairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
    }
}

// MARK: - Séance de demain (lecture du programme)

struct TomorrowSessionDetail: View {
    let name: String
    let exercises: [(String, String)]

    var body: some View {
        List {
            ForEach(exercises, id: \.0) { exercise, scheme in
                HStack {
                    Text(exercise).font(.appLabel).foregroundColor(.appTextPrimary)
                    Spacer()
                    Text(scheme).font(.appCaption).foregroundColor(.appTextSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle(SessionNameFormat.display(name))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Aperçus (données d'exemple, aucun réseau)

private enum SeanceDonePreview {
    static var recap: SessionRecap {
        func s(_ w: Double, _ r: Int) -> RecapSet { RecapSet(weight: w, reps: r, rir: 2) }
        let exercises = [
            RecapExerciseInput(name: "Lat Pulldown", tracking: "reps", isBonus: false, todaySets: [s(160, 10), s(160, 9)],
                               history: [RecapHistoryEntry(date: "2026-11-22", sets: [s(150, 10), s(150, 10)])],
                               primaryMuscle: "Grand dorsal"),
            RecapExerciseInput(name: "Cable Row", tracking: "reps", isBonus: false, todaySets: [s(150, 10), s(150, 8)],
                               history: [RecapHistoryEntry(date: "2026-11-22", sets: [s(150, 10), s(150, 8)])],
                               primaryMuscle: "Haut du dos"),
            RecapExerciseInput(name: "Deadhang", tracking: "time", isBonus: false,
                               todaySets: [RecapSet(weight: 0, reps: 60, rir: nil)], history: [], primaryMuscle: nil),
            RecapExerciseInput(name: "Farmer's Carry", tracking: "carry", isBonus: false,
                               todaySets: [RecapSet(weight: 225, reps: 0, rir: nil, distance: 40)], history: [],
                               primaryMuscle: "Avant-bras"),
            RecapExerciseInput(name: "Rope Hammer Curl", tracking: "reps", isBonus: false, todaySets: [s(60, 12)],
                               history: [], primaryMuscle: "Brachial")
        ]
        return SessionRecapBuilder.build(SessionRecapInput(
            sessionName: "Dimanche Pull B", date: "2026-11-29",
            programExercises: exercises.map(\.name), exercises: exercises, durationMin: 52, sessionRPE: nil,
            pastSessionMeta: [:]))
    }

    static let recovery = SeanceDoneRecovery(
        totals: NutritionTotals(calories: 1850, proteines: 142),
        settings: NutritionSettings(calories: nil, proteines: 180),
        targetCalories: 2600, hrv: 61)
    static let noRecovery = SeanceDoneRecovery(totals: nil, settings: nil, targetCalories: nil, hrv: nil)
    static let tomorrow = TomorrowPlan(kind: .session(name: "Legs", exerciseCount: 6), weekday: "LUN", day: 30)
    static let tomorrowExercises = [("Squat", "5x5"), ("RDL", "3x8")]

    static func content(unlogged: [(String, String)] = [], recovery: SeanceDoneRecovery = recovery,
                        tomorrow: TomorrowPlan? = tomorrow) -> some View {
        NavigationStack {
            SeanceDoneContent(
                sessionName: "Dimanche Pull B", date: "2026-11-29", recap: recap, unlogged: unlogged,
                recovery: recovery, tomorrow: tomorrow, tomorrowExercises: tomorrowExercises,
                comment: nil, resetDisabled: false, resetQueued: false, resetError: nil,
                onFinishRemaining: {}, onOpenRecap: {}, onEdit: { _ in }, onExtra: {}, onReset: {}
            ) { EmptyView() }
            .background(Color.appBg.ignoresSafeArea())
        }
    }
}

#Preview("Séance terminée · complète") { SeanceDonePreview.content() }

#Preview("Séance terminée · incomplète") {
    SeanceDonePreview.content(unlogged: [("Face Pull", "3x15"), ("Shrug", "3x12")])
}

#Preview("Séance terminée · sans récupération") { SeanceDonePreview.content(recovery: SeanceDonePreview.noRecovery) }

#Preview("Séance terminée · sans demain") { SeanceDonePreview.content(tomorrow: nil) }
