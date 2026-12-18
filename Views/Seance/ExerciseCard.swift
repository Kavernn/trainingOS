import SwiftUI
import Charts
import AVFoundation
import UserNotifications

/// Read-only list projection; mixed supersets stay active until every member is handled.
enum ActiveExercisePresentation: Int {
    case pending, logged, skipped

    static func unit(_ members: [Self]) -> Self {
        if members.contains(.pending) { return .pending }
        return members.contains(.skipped) ? .skipped : .logged
    }

    static func ordered<Item>(_ items: [Item], state: (Item) -> Self) -> [Item] {
        [.pending, .logged, .skipped].flatMap { group in items.filter { state($0) == group } }
    }
}

// MARK: - Exercise Card

// MARK: - Focus Effort (4.3 rendu ; 4.4a « Série terminée » + undo, exercice seul)
extension ExerciseCard {
    /// Valeur affichée en Focus : saisie (pleine) ou proposée (contour pointillé). Toujours pleine couleur.
    fileprivate struct FocusValue { let text: String; let proposed: Bool }

    fileprivate var focusSetIndex: Int { min(evm.currentSetIndex, max(0, evm.sets.count - 1)) }

    /// « cible 6–10 » : même fourchette que les reps proposées (ExerciseCalculator.repRange).
    fileprivate var focusRepsTarget: String? {
        ExerciseCalculator.repRange(scheme: scheme, prescription: prescription)
            .map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
    }

    /// Charge de la série courante en saisie (par côté si l'équipement l'exige) : saisie, sinon proposée.
    fileprivate var focusWeightInput: (value: String, proposed: Bool)? {
        let i = focusSetIndex
        guard evm.sets.indices.contains(i) else { return nil }
        if !evm.sets[i].weight.isEmpty { return (evm.sets[i].weight, false) }
        return evm.proposedWeightInput(for: i).map { ($0, true) }
    }

    fileprivate var focusReps: FocusValue? {
        let i = focusSetIndex
        guard evm.sets.indices.contains(i) else { return nil }
        if !evm.sets[i].reps.isEmpty { return FocusValue(text: evm.sets[i].reps, proposed: false) }
        return evm.proposedReps(for: i).map { FocusValue(text: "\($0)", proposed: true) }
    }

    /// Charge TOTALE affichée (règle « sans suffixe = total ») ; nil si aucune.
    fileprivate var focusTotalLbs: Double? {
        guard let input = focusWeightInput,
              let v = Double(input.value.replacingOccurrences(of: ",", with: ".")) else { return nil }
        return evm.totalWeight(for: units.toStorage(v))
    }

    /// Ce qui manque pour « Série terminée » (saisie sur place avec les +/−, 4.4b).
    fileprivate var focusMissing: String? {
        if focusReps == nil { return "Saisis les reps avec plus ou moins" }
        if focusWeightInput == nil && evm.equipmentType != "bodyweight" { return "Saisis la charge avec plus ou moins" }
        return nil
    }

    /// Lest facultatif au poids du corps : pas de +/− sur la charge (le total affiché n'aurait pas de sens).
    fileprivate var focusWeightSteppable: Bool { evm.equipmentType != "bodyweight" }

    /// +/− Focus (4.4b) : même règle que StepperInput (ExerciseStepperEditor.stepped) — pas weightIncrement,
    /// saisie par côté pour barre/haltères/câbles ; part de la valeur proposée, qui devient saisie.
    /// Minimum : charge 0 (saisie par côté → total = barre seule pour une barre), reps 1.
    private func focusStep(reps: Bool, _ direction: Int) {
        let i = focusSetIndex
        guard evm.sets.indices.contains(i), allowAction() else { return }
        if reps {
            evm.sets[i].reps = ExerciseStepperEditor.stepped(evm.sets[i].reps, direction: direction, increment: 1,
                minimum: 1, placeholder: Double(evm.proposedReps(for: i) ?? 0), isInteger: true)
        } else {
            let proposed = evm.proposedWeightInput(for: i).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } ?? 0
            evm.sets[i].weight = ExerciseStepperEditor.stepped(evm.sets[i].weight, direction: direction,
                increment: weightIncrement, minimum: 0, placeholder: proposed, isInteger: false)
        }
        triggerImpact(style: .light)
    }

    /// Libellé du pas : « 5/côté » quand la saisie est par côté (règle E point 1).
    private var focusWeightStepLabel: String {
        "\(ExerciseStepperEditor.formatted(weightIncrement, isInteger: false))\(perSideSuffix ?? "")"
    }

    /// Bouton +/− Focus : cible ≥ 64 pt.
    private func focusStepButton(plus: Bool, caption: String?, accessibility: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: plus ? "plus" : "minus").font(.system(size: 26, weight: .bold))
                if let caption { Text(caption).font(.appCaption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .foregroundColor(.appTextPrimary)
            .frame(width: 64, height: 64)
            .background(Color.appSurfaceInset)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(SpringButtonStyle(scale: 0.9))
        .accessibilityLabel(accessibility)
    }

    @ViewBuilder fileprivate var focusEffortContent: some View {
        let total = focusTotalLbs
        let weightProposed = focusWeightInput?.proposed ?? false
        let reps = focusReps
        VStack(spacing: 4) {
            Spacer(minLength: 16)
            VStack(spacing: 4) {
            HStack(spacing: 8) {
                if focusWeightSteppable {
                    focusStepButton(plus: false, caption: focusWeightStepLabel,
                                    accessibility: "Retirer \(focusWeightStepLabel) à la charge") { focusStep(reps: false, -1) }
                }
                Group {
                    if let total {
                        Text(units.inputStr(total)).appFocusStyle()
                    } else {
                        Text(evm.equipmentType == "bodyweight" ? "PDC" : "—").appFocusStyle()
                    }
                }
                .foregroundColor(.appTextPrimary)
                .modifier(FocusProposedOutline(active: total != nil && weightProposed))
                .frame(maxWidth: .infinity)
                if focusWeightSteppable {
                    focusStepButton(plus: true, caption: focusWeightStepLabel,
                                    accessibility: "Ajouter \(focusWeightStepLabel) à la charge") { focusStep(reps: false, 1) }
                }
            }
            Text(total.map(focusUnitLine) ?? (evm.equipmentType == "bodyweight" ? "Poids du corps" : "Charge à saisir"))
                .font(.appHeadline).foregroundColor(Color.appTextSecondary)
            // Groupe compact et centré : × petit collé au nombre ; reps en 64 pt sous la charge (96 pt).
            HStack(spacing: 8) {
                focusStepButton(plus: false, caption: nil, accessibility: "Une répétition de moins") { focusStep(reps: true, -1) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("×")
                        .font(.appFocusFamily(size: 36))
                        .foregroundColor(Color.appTextSecondary)
                    Text(reps?.text ?? "—")
                        .font(.appFocusFamily(size: 64))
                        .foregroundColor(.appTextPrimary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .modifier(FocusProposedOutline(active: reps?.proposed ?? false))
                .frame(maxWidth: .infinity)
                focusStepButton(plus: true, caption: nil, accessibility: "Une répétition de plus") { focusStep(reps: true, 1) }
            }
            .padding(.top, 8)
            }
            .modifier(FocusLCDScreen())
            if let target = focusRepsTarget {
                Text(["cible \(target)", rirLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.appLabel).foregroundColor(Color.appTextSecondary)
            }
            if let last = evm.lastTimeSet(at: focusSetIndex) {      // 4.7 : rien si la série n'existait pas
                Text("Dernière fois : \(focusLoadText(last.totalLbs)) × \(last.reps)")
                    .font(.appHeadline).foregroundColor(Color.appTextSecondary)
                    .padding(.top, 4)
            }
            // Écart ≥ 48 pt entre les +/− et « Série terminée » : pas d'appui accidentel.
            Spacer(minLength: 48)
            if let error = evm.logError {
                Text(error).font(.appCaption).foregroundColor(Color.appDanger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            setStateRefusalBanner
            setUndoButton
            pairUndoButton
            focusCancelEditButton
            focusCompleteButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
    }

    /// « Série terminée » (≥ 88 pt, zone du pouce) : complète la série avec les valeurs AFFICHÉES puis
    /// passe par advanceSet (anti-rebond, done persisté, repos, undo 4.2 ; dernière série → doLog).
    @ViewBuilder private var focusCompleteButton: some View {
        let missing = focusMissing
        Button(action: focusCompleteSet) {
            Text(FocusTransportButton.title("Série terminée", enabled: missing == nil))
                .font(.appFocusFamily(size: 24))                   // option A : jamais la monospace du thème
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 88)
                .modifier(FocusTransportButton(enabled: missing == nil))
        }
        .buttonStyle(SpringButtonStyle(scale: 0.95))
        .disabled(missing != nil)
        .accessibilityLabel("Série terminée, série \(focusSetIndex + 1) sur \(evm.sets.count)")
        .accessibilityHint(missing ?? "")
    }

    fileprivate func focusCompleteSet() {
        let i = focusSetIndex
        guard focusMissing == nil, allowAction(), let before = evm.fillDisplayedValues(at: i) else { return }
        let wasLogged = evm.isLogged || logResult != nil
        let wasEditing = evm.isEditing
        advanceSet()
        // Avancée = série faite, 1er log, ou mise à jour acceptée (4.6 : markLogAccepted remet isEditing à false).
        let advanced = (evm.sets.indices.contains(i) && evm.sets[i].done) || (!wasLogged && (evm.isLogged || logResult != nil))
            || (wasEditing && !evm.isEditing)
        // Avancée refusée (anti-rebond, journée invalidée, log bloqué) : rien n'a été validé → valeurs d'avant.
        if !advanced, evm.sets.indices.contains(i) {
            evm.sets[i].weight = before.weight
            evm.sets[i].reps = before.reps
        }
    }

    /// 4.4c : exercice loggé (pas sauté) → Transition à la place de l'Effort ; 4.6 : en modification → Effort.
    fileprivate var focusShowsTransition: Bool { !evm.isSkipped && !evm.isEditing && (evm.isLogged || logResult != nil) }

    // MARK: Transition (4.6) — Modifier, + Ajouter une série, RIR de la dernière série

    /// Séries ENREGISTRÉES : source unique de la Transition (lignes, « RIR S… », flush), jamais le brouillon evm.sets.
    private var focusLoggedSets: [[String: Any]] { logResult?.sets ?? [] }

    /// RIR de la dernière série tel que loggé (nil si non saisi).
    private var focusLoggedLastRIR: Int? { focusLoggedSets.last?["rir"] as? Int }

    /// Série du brouillon qui a produit la dernière série enregistrée — même filtre que le payload
    /// (reps vides écartées, sauf charge fixe) : c'est par elle que la mise à jour du log repasse.
    private var focusLastLoggedDraftIndex: Int? {
        guard !focusLoggedSets.isEmpty else { return nil }
        return evm.sets.indices.last { evm.equipmentType == "fixed_weight" || !evm.sets[$0].reps.isEmpty }
    }

    /// Tuiles RIR de la Transition : choix en attente (focusTransitionRIR), sinon la valeur loggée.
    /// Rien n'est écrit dans evm.sets avant la sortie → aucun brouillon pour un exercice loggé.
    private var focusTransitionRIRBinding: Binding<Int?> {
        Binding(get: { focusTransitionRIR ?? focusLoggedLastRIR },
                set: { focusTransitionRIR = .some($0) })
    }

    /// Sortie de la Transition (Suivant, Liste, récap, disparition, arrière-plan) : UNE mise à jour du log si le RIR
    /// de la dernière série a changé, par le même chemin que « Mettre à jour l'exercice » (isEditing + persistLog).
    /// Idempotent : après la mise à jour, valeur loggée = valeur choisie → plus rien à envoyer.
    fileprivate func flushTransitionRIR() {
        guard presentation == .focus, focusShowsTransition, let chosen = focusTransitionRIR,
              chosen != focusLoggedLastRIR, let last = focusLastLoggedDraftIndex, mayEdit else { return }
        undoTask?.cancel(); showUndo = false          // la fenêtre d'undo bloquerait doLog ; la mise à jour la clôt
        evm.sets[last].rir = chosen
        evm.isEditing = true
        if persistLog() { focusTransitionRIR = nil } else { evm.isEditing = false }
    }

    /// « Modifier » (dernière série) ou « + Ajouter une série » : même ajout que la liste (`evm.sets.append`,
    /// max 12), puis Effort de cette série ; la dernière « Série terminée » refait le log en mise à jour.
    private func focusEdit(addSet: Bool) {
        guard allowAction(), !evm.sets.isEmpty else { return }
        if addSet && evm.sets.count >= 12 { return }
        evm.beginEdit()                               // copie séries + clé du brouillon AVANT l'ajout (mécanisme partagé)
        if addSet { evm.sets.append(SetInput()) }
        undoTask?.cancel(); showUndo = false          // sinon doLog refuse la mise à jour pendant l'undo
        focusTransitionRIR = nil
        evm.setBySetMode = true
        evm.currentSetIndex = evm.sets.count - 1
    }

    /// « Annuler la modification » : retour à la Transition, AUCUN envoi, état d'avant « Modifier » restauré.
    fileprivate func focusCancelEdit() {
        guard allowAction() else { return }
        evm.cancelEdit()
    }

    @ViewBuilder fileprivate var focusCancelEditButton: some View {
        if evm.canCancelEdit {
            Button(action: focusCancelEdit) {
                Label("Annuler la modification", systemImage: "xmark")
                    .font(.appLabel.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(Color.appTextSecondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func focusSecondaryButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.appLabel.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundColor(.appTextPrimary)
                .background(Color.appSurfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(SpringButtonStyle(scale: 0.95))
    }

    /// Séries enregistrées, charge TOTALE (« 90 × 11 ») — valeurs du log (poids stocké = total), rien d'inventé.
    private var focusLoggedLines: [String] {
        focusLoggedSets.compactMap { s in
            guard let reps = s["reps"] as? String else { return nil }
            let total = (s["weight"] as? NSNumber)?.doubleValue ?? 0
            if evm.equipmentType == "bodyweight" && total == 0 { return "PDC × \(reps)" }
            return "\(units.inputStr(total)) × \(reps)"
        }
    }

    /// Transition minimale (4.4c ; complète en 4.6) : récap, undo du log (8 s), sortie MANUELLE.
    @ViewBuilder fileprivate var focusTransitionContent: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 16)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundColor(Color.appSuccess)
                .accessibilityHidden(true)
            Text("\(name) enregistré")
                .font(.appFocusFamily(size: 24)).foregroundColor(.appTextPrimary)   // option A
                .multilineTextAlignment(.center)
            Text(focusLoggedLines.joined(separator: " · "))
                .font(.appFocusFamily(size: 22)).foregroundColor(Color.appTextSecondary)
                .multilineTextAlignment(.center)
            if !focusLoggedSets.isEmpty {
                Text("RIR S\(focusLoggedSets.count)").font(.appLabel.weight(.semibold)).foregroundColor(Color.appTextSecondary)
                    .padding(.top, 8)
                RPEHelper.RIRTiles(rir: focusTransitionRIRBinding, showLabels: true, allowsDeselect: true)
                    .accessibilityLabel("RIR de la série \(focusLoggedSets.count)")
            }
            HStack(spacing: 8) {
                focusSecondaryButton("Modifier", systemImage: "pencil") { focusEdit(addSet: false) }
                if evm.sets.count < 12 {
                    focusSecondaryButton("Ajouter une série", systemImage: "plus") { focusEdit(addSet: true) }
                }
            }
            .padding(.top, 8)
            // Undo sous le récap, ≥ 48 pt au-dessus de « Suivant » (geste le plus probable).
            if showUndo { logUndoButton }
            Spacer(minLength: 48)
            if let focusContinue {
                Button(action: focusContinue.action) {
                    Text(FocusTransportButton.title(focusContinue.label, enabled: true))
                        .font(.appFocusFamily(size: 24))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .modifier(FocusTransportButton(enabled: true))
                }
                .buttonStyle(SpringButtonStyle(scale: 0.95))
                .accessibilityLabel(focusContinue.label)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
    }

    // MARK: Repos (4.5) — exercice seul, et B d'une paire entre deux tours (6c)

    /// Série affichée pendant le repos (celle qui vient d'être faite), nil = pas d'état Repos.
    /// Minuteur visible et lancé pour CET exercice : sa fermeture (GO, Passer, fermeture auto) rend l'Effort S(n+1).
    fileprivate func focusRestSetIndex(_ timer: RestTimerManager) -> Int? {
        let i = evm.currentSetIndex - 1
        guard focusRestAllowed, !focusShowsTransition, timer.isVisible, timer.exerciseName == name,
              evm.sets.indices.contains(i), evm.sets[i].done else { return nil }
        return i
    }

    /// Correction de S(n) : même binding que la ligne de série de la liste (setText → brouillon).
    private func focusRestStep(at i: Int, reps: Bool, _ direction: Int) {
        guard evm.sets.indices.contains(i), mayEdit else { return }
        let field = setText(i, reps ? \.reps : \.weight)
        field.wrappedValue = reps
            ? ExerciseStepperEditor.stepped(field.wrappedValue, direction: direction, increment: 1,
                                            minimum: 1, placeholder: 0, isInteger: true)
            : ExerciseStepperEditor.stepped(field.wrappedValue, direction: direction,
                                            increment: weightIncrement, minimum: 0, placeholder: 0, isInteger: false)
        triggerImpact(style: .light)
    }

    /// Charge TOTALE d'une saisie (par côté si l'équipement l'exige), nil si vide.
    private func focusTotal(_ input: String) -> Double? {
        Double(input.replacingOccurrences(of: ",", with: ".")).map { evm.totalWeight(for: units.toStorage($0)) }
    }

    @ViewBuilder fileprivate func focusRestContent(_ i: Int, timer: RestTimerManager) -> some View {
        let done = evm.sets[i]
        let total = focusTotal(done.weight)
        VStack(spacing: 4) {
            Spacer(minLength: 8)
            // Décompte lu à distance (téléphone au sol) : même calcul que FloatingRestTimerCard.
            TimelineView(.periodic(from: timer.startDate ?? .now, by: 1)) { ctx in
                let elapsed = timer.isRunning ? max(0, ctx.date.timeIntervalSince(timer.startDate ?? .now))
                                              : Double(timer.totalSeconds - timer.remaining)
                let remaining = max(0, timer.totalSeconds - Int(elapsed))
                Text("\(remaining / 60):\(String(format: "%02d", remaining % 60))")
                    .appFocusStyle()
                    .foregroundColor(.appTextPrimary)
                    .accessibilityLabel("Repos, \(remaining) secondes")
            }
            .modifier(FocusLCDScreen())
            if focusRestIsDefault {
                Text("repos par défaut").font(.appLabel).foregroundColor(Color.appTextSecondary)
            }
            Text("Repos · S\(i + 1) faite").font(.appHeadline).foregroundColor(Color.appTextSecondary)
            // Série faite : affichage plein (déjà enregistrée), 64 pt, corrigeable.
            HStack(spacing: 8) {
                if focusWeightSteppable {
                    focusStepButton(plus: false, caption: focusWeightStepLabel,
                                    accessibility: "Retirer \(focusWeightStepLabel) à la charge de la série \(i + 1)") { focusRestStep(at: i, reps: false, -1) }
                }
                Text(total.map { units.inputStr($0) } ?? "PDC")
                    .font(.appFocusFamily(size: 64)).foregroundColor(.appTextPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                if focusWeightSteppable {
                    focusStepButton(plus: true, caption: focusWeightStepLabel,
                                    accessibility: "Ajouter \(focusWeightStepLabel) à la charge de la série \(i + 1)") { focusRestStep(at: i, reps: false, 1) }
                }
            }
            .padding(.top, 8)
            HStack(spacing: 8) {
                focusStepButton(plus: false, caption: nil, accessibility: "Une répétition de moins à la série \(i + 1)") { focusRestStep(at: i, reps: true, -1) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("×").font(.appFocusFamily(size: 36)).foregroundColor(Color.appTextSecondary)
                    Text(done.reps).font(.appFocusFamily(size: 64)).foregroundColor(.appTextPrimary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                focusStepButton(plus: true, caption: nil, accessibility: "Une répétition de plus à la série \(i + 1)") { focusRestStep(at: i, reps: true, 1) }
            }
            if let last = evm.lastTimeSet(at: i), let reps = Int(done.reps) {   // 4.7 : progression vs la dernière fois
                let verdict = FocusProgress.verdict(current: (total ?? 0, reps), last: (last.totalLbs, last.reps),
                                                    weight: { units.inputStr($0) }, unit: units.label)
                Text(verdict)
                    .font(.appHeadline).foregroundColor(.appTextPrimary)
                    .accessibilityLabel("Par rapport à la dernière fois : \(verdict)")
            }
            // RIR de S(n) : mêmes tuiles que la liste, vides par défaut, re-tap = désélection.
            RPEHelper.RIRTiles(rir: controlled($evm.sets[i].rir), showLabels: true, allowsDeselect: true)
                .padding(.top, 8)
                .accessibilityLabel("RIR de la série \(i + 1)")
            if focusSetIndex != i, !pairPartnerPending, let next = focusReps {   // paire : le partenaire passe avant
                Text("Ensuite : S\(focusSetIndex + 1) ·\(focusTotalLbs.map { units.inputStr($0) } ?? "PDC") × \(next.text)")
                    .font(.appHeadline).foregroundColor(Color.appTextSecondary)
                    .padding(.top, 4)
            }
            Spacer(minLength: 16)
            setStateRefusalBanner
            setUndoButton                       // undo 4.2 : arrête le repos de cette avancée → Effort S(n)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
        #if DEBUG
        .onAppear { FocusSwitch.debugRestShown = (name, focusRestIsDefault) }
        #endif
    }

    /// Charge TOTALE affichée comme dans l'Effort ; poids du corps sans lest → « PDC ».
    private func focusLoadText(_ totalLbs: Double) -> String {
        evm.equipmentType == "bodyweight" && totalLbs == 0 ? "PDC" : units.inputStr(totalLbs)
    }

    /// « lbs · 80/côté » sous le total (règle E point 1 : par côté toujours suffixé).
    private func focusUnitLine(_ totalLbs: Double) -> String {
        let full = totalWithPerSide(totalLbs)                   // « 205 lbs · 80/côté »
        return full.split(separator: " ", maxSplits: 1).dropFirst().joined()   // « lbs · 80/côté »
    }
}

/// Focus, séance en afficheur (ThemeIdentity.sessionDisplay .lcdPlayer, Lecteur) : chiffres de la série dans un écran
/// LCD encastré (lcdScreen). Police des chiffres inchangée (option A). Sinon contenu inchangé.
private struct FocusLCDScreen: ViewModifier {
    func body(content: Content) -> some View {
        if AppTheme.shared.identity.sessionDisplay == .lcdPlayer {
            // Marge de l'écran prise sur celle de la carte (16 pt) : les chiffres gardent leur largeur d'origine.
            content.lcdScreen().padding(.horizontal, -8)
        } else {
            content
        }
    }
}

/// Bouton principal du Focus (Série terminée, Suivant). .lcdPlayer : bouton de transport du thème (remplissage,
/// encre, biseau, préfixe ▶) ; sinon accent plein. Désactivé : fond inset, encre secondaire (les deux).
private struct FocusTransportButton: ViewModifier {
    let enabled: Bool

    static var isTransport: Bool { AppTheme.shared.identity.sessionDisplay == .lcdPlayer }

    /// Libellé : préfixe du thème (« ▶ ») en transport actif ; sinon tel quel.
    static func title(_ title: String, enabled: Bool) -> String {
        guard isTransport, enabled else { return title }
        return AppTheme.shared.identity.button.labelPrefix + title
    }

    func body(content: Content) -> some View {
        let button = AppTheme.shared.identity.button
        if Self.isTransport && enabled {
            let radius = button.radius ?? 16
            content
                .foregroundColor(button.ink ?? Color.onAccent)
                .background(fill(button.fill))
                .overlay { ThemeBevelView(bevel: button.bevel, pressed: false, cornerRadius: radius) }
                .clipShape(RoundedRectangle(cornerRadius: radius))
        } else {
            content
                .foregroundColor(enabled ? Color.onAccent : Color.appTextSecondary)
                .background(enabled ? Color.forge : Color.appSurfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    @ViewBuilder private func fill(_ fill: ThemeButton.Fill) -> some View {
        switch fill {
        case .accent: Color.forge
        case .color(let color): color
        case .gradient(let g): g.linear
        }
    }
}

/// Valeur proposée (pas encore saisie) : contour pointillé, chiffre en pleine couleur (décision point A).
private struct FocusProposedOutline: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.appTextSecondary, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityValue(active ? "proposé" : "")
    }
}

/// 4.7 : progression d'une série par rapport à la même série la dernière fois. Pur, testable.
/// Charge identique (même texte affiché) → verdict reps seul ; charge différente → les deux écarts, jamais les reps seules.
enum FocusProgress {
    static func repsDelta(_ d: Int) -> String {
        d == 0 ? "=" : "\(d > 0 ? "+" : "−")\(abs(d)) rep\(abs(d) > 1 ? "s" : "")"
    }

    /// `weight` : texte affiché d'une charge totale (« 205 ») ; `unit` : « lbs » / « kg ».
    static func verdict(current: (total: Double, reps: Int), last: (total: Double, reps: Int),
                        weight: (Double) -> String, unit: String) -> String {
        let reps = repsDelta(current.reps - last.reps)
        guard weight(current.total) != weight(last.total) else { return reps }
        let diff = current.total - last.total
        let load = "\(diff > 0 ? "+" : "−")\(weight(abs(diff))) \(unit)"
        return "\(load) · \(reps == "=" ? "= reps" : reps)"
    }
}

/// Undo d'une avancée de série intermédiaire (4.2). Pur : testable sans vue.
struct SetAdvanceUndo: Equatable {
    let fromIndex: Int          // série qui vient d'être terminée (S2 → fromIndex 1)
    let restRun: UUID?          // run du repos lancé PAR CETTE avancée, sinon nil

    /// nil = undo périmé (l'index a bougé depuis) → ignoré.
    func resolve(currentIndex: Int, activeRun: UUID?) -> (index: Int, stopsRest: Bool)? {
        guard currentIndex == fromIndex + 1 else { return nil }
        return (fromIndex, restRun != nil && restRun == activeRun)
    }
}

/// 4.4d (C) : dernière action d'un membre de superset, annulable depuis l'écran du partenaire.
/// Série : même undo que l'undo local. Log : séries capturées au log (le brouillon est effacé par le log)
/// et repos de la paire lancé par ce log.
enum FocusPairUndoKind {
    case set(SetAdvanceUndo)
    case log(sets: [SetInput], restRun: UUID?)
}
struct FocusPairUndo {
    let exercise: String
    let kind: FocusPairUndoKind
    let label: String
}

/// Mode d'affichage d'une carte d'exercice (étape 4). `.list` = rendu actuel, inchangé.
/// 4.3 : bascule liste ↔ Focus sans écriture en attente. Clavier fermé, brouillons écrits,
/// puis seulement la bascule : la nouvelle carte se charge toujours depuis un brouillon complet.
enum FocusSwitch {
    static let flushDrafts = Notification.Name("trainingos.focusSwitch.flushDrafts")
    #if DEBUG
    /// Seam de test : même action que le bouton « Modifier la séance ».
    static let debugToggleEditMode = Notification.Name("trainingos.focusSwitch.debugToggleEditMode")
    /// Seam de test : action principale de la carte Focus affichée (« Série terminée » ou sortie de Transition).
    static let debugFocusPrimaryAction = Notification.Name("trainingos.focusSwitch.debugFocusPrimaryAction")
    /// Seam de test (4.4d) : même action que le bouton d'undo croisé de la carte Focus affichée.
    static let debugFocusPairUndo = Notification.Name("trainingos.focusSwitch.debugFocusPairUndo")
    /// Seam de test (4.5) : Repos affiché — object Int = tuile RIR touchée ; "reps+" / "reps-" = reps de S(n) ; "undo".
    static let debugFocusRest = Notification.Name("trainingos.focusSwitch.debugFocusRest")
    /// Seam de test (4.6) : Transition affichée — object Int = tuile RIR ; "edit" = Modifier ; "add" = Ajouter une série ; "cancelEdit" = Annuler la modification.
    static let debugFocusTransition = Notification.Name("trainingos.focusSwitch.debugFocusTransition")
    /// Seam de test (4.6) : même action que le bouton « Liste » du chrome Focus.
    static let debugShowList = Notification.Name("trainingos.focusSwitch.debugShowList")
    /// Seam de test : même action que « Annuler le log » de la carte (liste ou Transition) ; object = nom de l'exercice.
    static let debugLogUndo = Notification.Name("trainingos.focusSwitch.debugLogUndo")
    /// Seam de test : dernière progression « S n/N » publiée vers le chrome (exercice, index, nombre de séries).
    nonisolated(unsafe) static var debugSetProgress: (name: String, index: Int, count: Int)?
    /// Seam de test (6c) : dernier état Repos affiché (exercice, mention « repos par défaut »).
    nonisolated(unsafe) static var debugRestShown: (name: String, isDefault: Bool)?
    #endif

    @MainActor static func perform(_ change: () -> Void) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        NotificationCenter.default.post(name: flushDrafts, object: nil)
        change()
    }
}

/// 4.4c : sortie manuelle de la Transition Focus (fournie par le parent : libellé + action).
struct FocusContinue {
    let label: String
    let action: () -> Void
}

enum ExerciseCardPresentation: Equatable { case list, focus }

struct ExerciseCard: View {
    let name: String
    let scheme: String
    let weightData: WeightData?
    var equipmentType: String = "machine"
    var trackingType: String = "reps"
    var isUnilateral: Bool = false
    var bodyWeight: Double = 0
    var isSecondSession: Bool = false
    var isBonusSession: Bool = false
    /// Exercice bonus du programme (is_optional) : badge, hors progression de séance.
    var isBonus: Bool = false
    /// RIR cible de l'exercice de séance (« RIR 1–2 »), nil si aucun.
    var rirLabel: String? = nil
    var restSeconds: Int? = nil
    var prescription: ExercisePrescription? = nil
    var suggestion: ProgressionSuggestion? = nil
    var hint: String? = nil
    @Binding var logResult: ExerciseLogResult?
    private var recoveredInitialState: ExerciseRecoveryHydration?
    private var restoredLogUnreadable = false
    var onLogged: (() -> Void)? = nil
    private let onSkippedChanged: ((Bool) -> Void)?
    private let onSetChange: ((Int, Int) -> Void)?
    /// Lot 0 : première vraie saisie de la carte (même garde que l'écriture du brouillon).
    private let onFirstInput: (() -> Void)?
    private let onSubmitLogCandidate: ((ExerciseLogResult?) -> LocalPersistenceResult)?
    private let onPersistenceRefused: ((LocalPersistenceResult) -> Void)?
    private let requiresAcceptance: Bool
    private let allowsManualRest: Bool
    private let onDraftPersisted: (() -> Void)?
    // Expand/collapse (controlled by parent)
    var isExpanded: Bool = false
    var isFocused: Bool = false
    var onToggle: () -> Void = {}
    var nextExerciseName: String? = nil
    var isReplaced: Bool = false
    var originalName: String? = nil
    var onSwap: (() -> Void)? = nil
    var movementPattern: String = ""
    var topAccessory: AnyView? = nil
    var showsReorderHandle: Bool = false
    // Mode check-only (trackingType="mobility") : état géré par le parent
    // (parent, restauré depuis le draft de carte). Ignorés si !isCheckOnly.
    var isChecked: Bool = false
    var onCheckToggle: (() -> Void)? = nil
    /// Étape 4 : même carte, même logique, même evm ; seul le rendu change (.focus = écran Effort/Repos).
    /// Le rendu Focus vivra dans une extension de CE fichier (accès aux membres private).
    var presentation: ExerciseCardPresentation = .list
    var focusContinue: FocusContinue? = nil
    /// 4.4d : le partenaire de superset reste à faire → chaque série passe la main (le parent garde l'undo),
    /// et le log de cet exercice lance le repos de la paire (repos entre deux tours, exception à Build G).
    var pairPartnerPending: Bool = false
    /// 4.4d : série terminée (ou log) quand pairPartnerPending — le parent bascule sur le partenaire.
    var onSetCompleted: ((FocusPairUndoKind) -> Void)? = nil
    /// 4.4d : undo de la dernière action du partenaire (libellé + action du parent).
    var pairUndo: FocusContinue? = nil
    /// 4.4d : undo du partenaire à appliquer au montage (Focus revenu ici) ; consumed() une fois appliqué.
    var pendingPairUndo: (kind: FocusPairUndoKind, consumed: () -> Void)? = nil
    /// 4.5 : état Repos en Focus — exercice seul, ou B d'une paire (6c : repos de fin de tour ; A n'a jamais de repos).
    var focusRestAllowed: Bool = false
    /// 6c : durée du repos de paire absente du programme → 120 s par défaut, mention « repos par défaut ».
    var focusRestIsDefault: Bool = false

    @StateObject private var evm: ExerciseViewModel
    @StateObject private var editorController: ExerciseEditorPreparationController
    private let preparesEditors: Bool
    private let sourceRegistration: DayComposerCardRegistration?
    @ObservedObject private var units = UnitSettings.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("exo_notes_data")          private var exoNotesData: String = "{}"
    @AppStorage(AutoRestPreference.key)    private var autoStartTimer = AutoRestPreference.defaultValue
    @AppStorage("show_rir_column")         private var showRIRColumn = false
    @AppStorage("increment_upper_kg")      private var incrementUpperKg: Double = 1.25
    @AppStorage("increment_lower_kg")      private var incrementLowerKg: Double = 2.5
    @AppStorage("increment_upper_lbs")     private var incrementUpperLbs: Double = 2.5
    @AppStorage("increment_lower_lbs")     private var incrementLowerLbs: Double = 5.0
    @State private var confirmSkip = false
    @State private var lastSetAdvanceAt = Date.distantPast
    // Undo de la dernière avancée de série intermédiaire (4.2) — même code en liste et en Focus.
    @State private var setUndo: SetAdvanceUndo?
    /// 6c : B en Repos, partenaire à faire → la main passe au partenaire à la fermeture du repos (GO, Passer, fin).
    @State private var pairHandOffAfterRest: SetAdvanceUndo?
    @State private var setUndoTask: Task<Void, Never>?
    /// Refus d'écriture d'une avancée / undo (4.3) — message actionnable, pas une erreur brute.
    @State private var setStateRefusal: LocalPersistenceResult?
    @State private var confirmSwapAfterLog = false
    @State private var showAdvanced = false
    @State private var showPlateCalculator = false
    @State private var noteExpanded = false
    // Hold-to-log
    @State private var logFlash = false
    // Undo window
    @State private var showUndo = false
    /// 4.6 : RIR de la dernière série choisi en Transition, pas encore envoyé (nil = aucun choix en attente).
    @State private var focusTransitionRIR: Int?? = nil
    /// Log retiré par CETTE carte (removeLog) : le onChange(logResult == nil) n'a rien à nettoyer.
    @State private var selfRemovedLog = false
    @State private var undoCountdown = 8
    @State private var undoTask: Task<Void, Never>?
    // Draft saved indicator
    @State private var showSaved = false
    // Previous session note dismissal
    @State private var hidePreviousNote = false

    init(name: String, scheme: String, weightData: WeightData?,
         equipmentType: String = "machine", trackingType: String = "reps",
         isUnilateral: Bool = false,
         bodyWeight: Double = 0, isSecondSession: Bool = false, isBonusSession: Bool = false, isBonus: Bool = false, rirLabel: String? = nil,
         restSeconds: Int? = nil, prescription: ExercisePrescription? = nil,
         suggestion: ProgressionSuggestion? = nil, hint: String? = nil,
         logResult: Binding<ExerciseLogResult?>, onLogged: (() -> Void)? = nil,
         isExpanded: Bool = false, isFocused: Bool = false, onToggle: @escaping () -> Void = {},
         nextExerciseName: String? = nil,
         isReplaced: Bool = false, originalName: String? = nil,
         onSwap: (() -> Void)? = nil,
         movementPattern: String = "",
         topAccessory: AnyView? = nil,
         showsReorderHandle: Bool = false,
         isChecked: Bool = false,
         onCheckToggle: (() -> Void)? = nil,
         sessionDate: String = "", recoveredInitialState: ExerciseRecoveryHydration? = nil,
         restoredLogUnreadable: Bool = false,
         reconstructionMetadata: ExerciseReconstructionMetadata? = nil,
         draftAuthorization: DayComposerProvenanceStore.Authorization? = nil,
         validateLocalPersistence: (() -> LocalPersistenceResult)? = nil,
         onSubmitLogCandidate: ((ExerciseLogResult?) -> LocalPersistenceResult)? = nil,
         onPersistenceRefused: ((LocalPersistenceResult) -> Void)? = nil,
         allowsManualRest: Bool = true,
         onDraftPersisted: (() -> Void)? = nil,
         editorPreparation: ExerciseEditorPreparationController? = nil,
         sourceRegistration: DayComposerCardRegistration? = nil,
         onSkippedChanged: ((Bool) -> Void)? = nil,
         onSetChange: ((Int, Int) -> Void)? = nil,
         onFirstInput: (() -> Void)? = nil,
         occurrenceKey: String? = nil,
         presentation: ExerciseCardPresentation = .list,
         focusContinue: FocusContinue? = nil,
         pairPartnerPending: Bool = false,
         onSetCompleted: ((FocusPairUndoKind) -> Void)? = nil,
         pairUndo: FocusContinue? = nil,
         pendingPairUndo: (kind: FocusPairUndoKind, consumed: () -> Void)? = nil,
         focusRestAllowed: Bool = false,
         focusRestIsDefault: Bool = false) {
        self.presentation = presentation
        self.focusRestAllowed = focusRestAllowed
        self.focusRestIsDefault = focusRestIsDefault
        self.focusContinue = focusContinue
        self.pairPartnerPending = pairPartnerPending
        self.onSetCompleted = onSetCompleted
        self.pairUndo = pairUndo
        self.pendingPairUndo = pendingPairUndo
        self.onSkippedChanged = onSkippedChanged
        self.onSetChange = onSetChange
        self.onFirstInput = onFirstInput
        self.sourceRegistration = sourceRegistration
        self.preparesEditors = editorPreparation != nil || sourceRegistration != nil
        _editorController = StateObject(wrappedValue: editorPreparation ?? ExerciseEditorPreparationController())
        self.allowsManualRest = allowsManualRest
        self.onDraftPersisted = onDraftPersisted
        self.onSubmitLogCandidate = onSubmitLogCandidate
        self.onPersistenceRefused = onPersistenceRefused
        self.requiresAcceptance = draftAuthorization != nil || onSubmitLogCandidate != nil
        self.recoveredInitialState = recoveredInitialState
        self.restoredLogUnreadable = restoredLogUnreadable
        self.name            = name
        self.scheme          = scheme
        self.weightData      = weightData
        self.equipmentType   = equipmentType
        self.trackingType    = trackingType
        self.isUnilateral    = isUnilateral
        self.isBonusSession  = isBonusSession
        self.isBonus         = isBonus
        self.rirLabel        = rirLabel
        self.isSecondSession = isSecondSession
        self.isBonusSession  = isBonusSession
        self.restSeconds     = restSeconds
        self.prescription    = prescription
        self.suggestion      = suggestion
        self.hint            = hint
        self._logResult      = logResult
        self.onLogged        = onLogged
        self.isExpanded      = isExpanded
        self.isFocused       = isFocused
        self.onToggle        = onToggle
        self.nextExerciseName = nextExerciseName
        self.isReplaced      = isReplaced
        self.originalName    = originalName
        self.onSwap          = onSwap
        self.movementPattern = movementPattern
        self.topAccessory    = topAccessory
        self.showsReorderHandle = showsReorderHandle
        self.isChecked       = isChecked
        self.onCheckToggle   = onCheckToggle
        _evm = StateObject(wrappedValue: ExerciseViewModel(
            name: name, scheme: scheme, weightData: weightData,
            equipmentType: equipmentType, trackingType: trackingType,
            isUnilateral: isUnilateral,
            bodyWeight: bodyWeight, isSecondSession: isSecondSession,
            isBonusSession: isBonusSession, restSeconds: restSeconds,
            prescription: prescription, suggestion: suggestion,
            sessionDate: sessionDate, reconstructionMetadata: reconstructionMetadata,
            draftAuthorization: draftAuthorization,
            // Authorized cards require the parent's live gate as well as their
            // immutable token (a local lock need not invalidate the store).
            validateLocalPersistence: draftAuthorization == nil ? validateLocalPersistence
                : (validateLocalPersistence ?? { .failed }), occurrenceKey: occurrenceKey))
    }

    #if DEBUG
    /// Isolated real-card fixture: deliberately expanded parent, accepted skipped owner.
    static func landminePresentationFixture(state: String) -> ExerciseCard {
        let owner = ExerciseViewModel(name: "Meadows Row", scheme: "1x8", weightData: nil,
            equipmentType: "landmine", sessionDate: "landmine-presentation-fixture")
        owner.initializeRecovery(.init(sets: [SetInput(weight: "70", reps: "8")], note: "", painZone: "", barWeight: 45))
        let result = state == "logged" ? owner.buildLogCandidate(alreadyLoggedViaBinding: false) : nil
        if state == "skipped" { owner.setSkipped(true) }
        var card = ExerciseCard(name: "Meadows Row", scheme: "1x8", weightData: nil,
            equipmentType: "landmine", logResult: .constant(result), isExpanded: state == "expanded")
        card._evm = StateObject(wrappedValue: owner)
        return card
    }

    static func skippedPresentationFixture() -> ExerciseCard {
        let owner = ExerciseViewModel(name: "Exercice B", scheme: "3×8", weightData: nil,
                                      sessionDate: "skipped-presentation-fixture")
        owner.initializeRecovery(.init(sets: [SetInput(weight: "80", reps: "8")],
                                       note: "Saisie conservée", painZone: ""))
        owner.setSkipped(true)
        var card = ExerciseCard(name: "Exercice B", scheme: "3×8", weightData: nil,
                                logResult: .constant(nil), isExpanded: true)
        card._evm = StateObject(wrappedValue: owner)
        return card
    }
    #endif

    // MARK: - View-layer computed

    private var mayEdit: Bool { !preparesEditors || editorController.gate.allowsOrdinaryMutation }

    private func allowAction() -> Bool {
        guard mayEdit else { return false }
        if preparesEditors { editorController.didMutatePrivateState() }
        return true
    }

    private func controlled<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: {
            let value = $0
            if preparesEditors {
                editorController.gate.performOrdinaryMutation { binding.wrappedValue = value }
            } else { binding.wrappedValue = value }
        })
    }

    private func setText(_ index: Int, _ keyPath: WritableKeyPath<SetInput, String>) -> Binding<String> {
        let id = evm.sets[index].id
        return Binding(get: {
            guard evm.sets.indices.contains(index), evm.sets[index].id == id else { return "" }
            return evm.sets[index][keyPath: keyPath]
        }, set: { value in
            guard evm.sets.indices.contains(index), evm.sets[index].id == id else { return }
            if preparesEditors {
                editorController.gate.performOrdinaryMutation { evm.sets[index][keyPath: keyPath] = value }
            } else { evm.sets[index][keyPath: keyPath] = value }
        })
    }

    private func stepperContext(_ index: Int, field: String,
                                keyPath: WritableKeyPath<SetInput, String>,
                                minimum: @escaping () -> Double = { 0 },
                                isInteger: Bool = false) -> ExerciseStepperPreparationContext? {
        guard preparesEditors, evm.sets.indices.contains(index) else { return nil }
        let id = evm.sets[index].id
        return ExerciseStepperPreparationContext(controller: editorController,
            identity: "stepper.\(index).\(id).\(field)", writeNormalized: { value in
                // Do not write through a stale index after set removal/replacement.
                // SetInput IDs can be repeated by the historical Array(repeating:) initializer.
                guard evm.sets.indices.contains(index), evm.sets[index].id == id else { return }
                evm.sets[index][keyPath: keyPath] = value
            }, isAvailable: { evm.sets.indices.contains(index) && evm.sets[index].id == id },
            normalization: { ExerciseStepperEditor.normalized($0, minimum: minimum(), isInteger: isInteger) })
    }

    private func changeEquipment(_ value: String) {
        guard mayEdit else { return }
        if preparesEditors { editorController.setEquipment(value) }
        else { evm.switchEquipment(to: value) }
    }

    private func deliverDuration(_ index: Int, side: Side, duration: Int) -> Bool {
        guard mayEdit, evm.sets.indices.contains(index) else { return false }
        if isUnilateral {
            switch side {
            case .left: evm.sets[index].durationLeft = duration
            case .right: evm.sets[index].durationRight = duration
            }
        } else { evm.sets[index].duration = duration }
        return true
    }

    private var isTimeBased: Bool { trackingType == "time" }

    // time (Deadhang/planks/Copenhagen), reps, carry (Farmer's) et protocol (Bloc pelvien) ne
    // sont PAS ici → loggables.
    private var isNonLoggable: Bool {
        ["cardio", "interval"].contains(trackingType)
    }

    // Classic mobility remains a parent-owned reminder. Day Composer uses the
    // existing accepted-result lifecycle with an explicit binary completion.
    private var isCheckOnly: Bool { trackingType == "mobility" && !requiresAcceptance }

    private var hasSetLevelAction: Bool {
        switch trackingType {
        case "reps": return evm.setBySetMode
        case "carry", "plyo": return evm.setBySetMode
        default: return false
        }
    }

    private var weightIncrement: Double {
        let isLower = ["squat", "hinge"].contains(movementPattern.lowercased())
        if units.isKg { return isLower ? incrementLowerKg : incrementUpperKg }
        return isLower ? incrementLowerLbs : incrementUpperLbs
    }

    private var isSkippedCompact: Bool { evm.isSkipped && !evm.isLogged && logResult == nil }
    private var cardExpanded: Bool { isExpanded && !isSkippedCompact }

    private func changeSkipped(_ skipped: Bool) {
        guard allowAction(), evm.setSkipped(skipped, alreadyLoggedViaBinding: logResult != nil) else { return }
        onSkippedChanged?(evm.isSkipped)
        triggerImpact(style: .light)
    }

    private var alreadyLogged: Bool {
        if requiresAcceptance && evm.cleanupPending { return false }
        return evm.isLogged || logResult != nil || evm.isSkipped
    }

    /// Presentation-only projection of the parent-owned current exercise state.
    private var isCurrentHero: Bool { isFocused && isExpanded && !alreadyLogged }

    /// Presentation-only compact state for an exercise waiting in the queue.
    private var isUpcomingCompact: Bool { !alreadyLogged && !isExpanded && !isCurrentHero }

    /// Presentation-only compact state for an exercise already completed.
    private var isCompletedCompact: Bool { isSkippedCompact || (alreadyLogged && !isExpanded) }

    private func adjustAllWeights(_ direction: Int) {
        guard mayEdit else { return }
        for i in evm.sets.indices {
            let base = evm.sets[i].weight.isEmpty
                ? (Double(evm.perSetHint(for: i).replacingOccurrences(of: ",", with: ".")) ?? 0)
                : (Double(evm.sets[i].weight.replacingOccurrences(of: ",", with: ".")) ?? 0)
            let newVal = max(0, base + Double(direction) * weightIncrement)
            evm.sets[i].weight = UnitSettings.decimalString(newVal)
        }
        triggerImpact(style: .medium)
    }

    private var borderColor: Color {
        if isSkippedCompact { return Color.appDanger.opacity(0.6) }
        if isCompletedCompact { return Color.appSeparatorSubtle }
        if alreadyLogged { return Color.appSuccess.opacity(0.42) }
        if isCurrentHero  { return Color.forge.opacity(0.58) }
        if isFocused     { return Color.forge.opacity(0.30) }
        if isExpanded    { return Color.forge.opacity(0.12) }
        if isUpcomingCompact { return Color.appSeparator }
        return Color.appOnSurface.opacity(0.07)
    }

    private var exoNote: String {
        (try? JSONDecoder().decode([String: String].self, from: Data(exoNotesData.utf8)))?[name] ?? ""
    }
    private func saveExoNote(_ note: String) {
        guard mayEdit else { return }
        var notes = (try? JSONDecoder().decode([String: String].self, from: Data(exoNotesData.utf8))) ?? [:]
        if note.isEmpty { notes.removeValue(forKey: name) } else { notes[name] = note }
        if let d = try? JSONEncoder().encode(notes), let s = String(data: d, encoding: .utf8) {
            if preparesEditors { editorController.didMutatePrivateState() }
            exoNotesData = s
        }
    }

    private var hasNote: Bool { !exoNote.isEmpty || !evm.sessionNote.isEmpty }

    private var noteIconButton: some View {
        Button {
            guard allowAction() else { return }
            triggerImpact(style: .light)
            if !isExpanded { onToggle() }
            withAnimation(.easeInOut(duration: 0.2)) { showAdvanced = true }
        } label: {
            Image(systemName: hasNote ? "note.text" : "note.text.badge.plus")
                .font(.appLabel)
                .foregroundColor(hasNote ? Color.forge : Color.appTextSecondary)
        }
        .buttonStyle(.plain)
    }

    private var equipmentLabel: String {
        evm.equipmentType.isEmpty ? "Machine" : EquipmentLabel.text(evm.equipmentType)
    }

    private var weightColumnLabel: String {
        switch evm.equipmentType {
        case "landmine":     return "PLAQUES (\(units.label.uppercased()))"
        case "barbell", "trap_bar", "smith", "plate_machine":
                             return "POIDS PAR CÔTÉ (\(units.label.uppercased()))"
        case "dumbbell":     return "POIDS PAR HALTÈRE (\(units.label.uppercased()))"
        case "cable_double": return "POIDS PAR CÂBLE (\(units.label.uppercased()))"
        case "bodyweight":   return "LEST (\(units.label.uppercased()))"
        case "ez_bar":       return "POIDS TOTAL (\(units.label.uppercased()))"
        case "press":        return "CHARGE MACHINE (\(units.label.uppercased()))"
        case "fixed_weight": return "POIDS FIXE (\(units.label.uppercased()))"
        default:             return "POIDS (\(units.label.uppercased()))"
        }
    }

    private func equipmentIcon(_ type: String) -> String {
        switch type {
        case "landmine", "barbell", "ez_bar", "trap_bar", "smith": return "minus.circle.fill"
        case "plate_machine":            return "square.stack.3d.up.fill"
        case "dumbbell_single":          return "dumbbell"
        case "dumbbell":                 return "dumbbell.fill"
        case "bodyweight":               return "figure.walk"
        case "cable_single":             return "arrow.up.and.down.circle"
        case "cable_double":             return "arrow.left.and.right.circle"
        case "press":                    return "arrow.down.to.line.compact"
        case "fixed_weight":             return "scalemass.fill"
        default:                         return "gearshape.fill"
        }
    }

    private func rpeColor(_ v: Double) -> Color { RPEHelper.color(for: v) }

    private func doLog() {
        guard mayEdit else { return }
        guard !showUndo, !logFlash else { return }
        guard persistLog() else { return }
        if !requiresAcceptance { onLogged?() }
        triggerNotificationFeedback(.success)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        undoCountdown = 8
        undoTask?.cancel()
        undoTask = Task { @MainActor in
            // Laisser le flash vert (logFlash) visible avant de swap vers le banner undo
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { showUndo = true }
            for i in stride(from: 7, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                undoCountdown = i
            }
            withAnimation(.easeOut(duration: 0.3)) { showUndo = false }
        }
        if requiresAcceptance {
            flashAcceptedLog()
            onLogged?() // Parent may advance only after persistence AND cleanup.
        }
    }

    /// Écriture du log, création ou mise à jour (isEditing) — partagée par doLog (« Logger » / « Mettre à jour
    /// l'exercice ») et la mise à jour du RIR de la dernière série en Transition Focus (4.6).
    private func persistLog() -> Bool {
        let loggedEquipment = evm.equipmentType
        if requiresAcceptance {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            guard let onSubmitLogCandidate else {
                evm.recordPersistenceResult(.failed)
                return false
            }
            guard evm.submitLog(alreadyLoggedViaBinding: logResult != nil, submit: onSubmitLogCandidate) == .accepted else { return false }
        } else if let result = evm.logExercise(alreadyLoggedViaBinding: logResult != nil) {
            logResult = result
        } else { return false }
        if preparesEditors { editorController.acceptedEquipmentLog(loggedEquipment) }
        return true
    }

    private func flashAcceptedLog() {
        withAnimation(.easeInOut(duration: 0.12)) { logFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeOut(duration: 0.2)) { logFlash = false }
        }
    }

    private func removeLog(undo: Bool = false) -> Bool {
        guard mayEdit else { return false }
        if requiresAcceptance {
            guard let onSubmitLogCandidate else {
                evm.recordPersistenceResult(.failed)
                return false
            }
            guard evm.removeAcceptedLog(submit: onSubmitLogCandidate) == .accepted else { return false }
            if preparesEditors { editorController.removedEquipmentLog() }
            return true
        }
        // Retrait fait ICI : le onChange(logResult == nil) ne doit pas refaire resetAfterClear (il effacerait
        // le brouillon que l'undo croisé 4.4d vient de restaurer). Drapeau levé seulement si le nil est
        // effectivement écrit (sinon aucun onChange ne viendrait le baisser).
        if logResult != nil {
            selfRemovedLog = true
            logResult = nil
            if logResult != nil { selfRemovedLog = false }
        }
        if undo { evm.undoLog() } else { evm.resetAfterClear() }
        if preparesEditors { editorController.removedEquipmentLog() }
        return true
    }

    // MARK: - Set rows

    @ViewBuilder private func setRows() -> some View {
        VStack(spacing: 4) {
            // Header — bascule horizontal → vertical si le contenu ne rentre pas.
            // Spacer retiré (causait un décalage avec les rangées sans Spacer).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    setHeaderWeightLabels()
                    setHeaderRepsLabels()
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) { setHeaderWeightLabels(); Spacer() }
                    HStack(spacing: 4) {
                        Color.clear.frame(width: 28, height: 1)
                        setHeaderRepsLabels()
                        Spacer()
                    }
                }
            }
            Rectangle()
                .fill(Color.appSeparatorSubtle)
                .frame(height: 0.5)
                .padding(.vertical, 4)
            ForEach(evm.sets.indices, id: \.self) { i in
                let isActive = evm.setBySetMode && i == evm.currentSetIndex
                let isDone   = evm.setBySetMode && i < evm.currentSetIndex
                if evm.hasMixedEquipment {
                    Text("S\(i + 1) · \(EquipmentLabel.text(evm.equipment(of: evm.sets[i])))")
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.appTextSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ViewThatFits(in: .horizontal) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 12) {
                            setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                            setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                            setRowPrescriptionIcon(i: i)
                            setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                        }
                    }
                    HStack(spacing: 4) {
                        setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                        setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                        setRowPrescriptionIcon(i: i)
                        Spacer()
                        setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                    }
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                            Spacer()
                        }
                        HStack(spacing: 4) {
                            // 44 en actif = chevron(12) + spacing(4) + S1(28) ; 28 sinon
                            Color.clear.frame(width: isActive ? 44 : 28, height: 1)
                            setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                            setRowPrescriptionIcon(i: i)
                            Spacer()
                            setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                        }
                    }
                }
                .padding(isActive ? 4 : 0)
                .background(isActive ? Color.forge.opacity(0.12) : Color.clear)
                .cornerRadius(8)
                .animation(.easeInOut(duration: 0.2), value: evm.currentSetIndex)
                .accessibilityElement(children: .contain)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40)
                        .onEnded { v in
                            guard isActive else { return }
                            guard v.translation.width > 60, abs(v.translation.height) < 50 else { return }
                            advanceSet()
                        }
                )
            }
            if !evm.repsStr.isEmpty {
                HStack {
                    Text("→ \(evm.repsStr)").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Spacer()
                }
                .padding(.top, 4)
            }
            overloadHintLine()
            setBySetLogButton
        }
    }

    // MARK: - Progressive Overload hint (client-only comparison vs last session)

    @ViewBuilder private func overloadHintLine() -> some View {
        if evm.overloadEnabled {
            let reached  = evm.overloadReached
            let progress = overloadProgress
            let barColor = reached ? Color.appSuccess : Color.forge
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if reached {
                        Image(systemName: "checkmark")
                            .font(.appCaption.weight(.bold))
                            .foregroundColor(Color.appSuccess)
                    }
                    Text(overloadLabel)
                        .font(.appCaption)
                        .foregroundColor(reached ? Color.appSuccess : Color.appTextSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer()
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.appSurfaceInset)
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(0, geo.size.width * progress))
                            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: progress)
                    }
                }
                .frame(height: 3)
            }
            .padding(.top, 4)
        }
    }

    private var overloadProgress: Double {
        var best = 0.0
        if let t = evm.overloadTargetReps, t > 0 {
            best = max(best, Double(evm.overloadCurrentReps) / Double(t + 1))
        }
        if let t = evm.overloadTargetVolumeLbs, t > 0 {
            best = max(best, evm.overloadCurrentVolumeLbs / t)
        }
        // La barre n'atteint 100% qu'au dépassement STRICT (cohérent avec
        // le check) : à l'égalité exacte volume, on plafonne juste sous.
        return evm.overloadReached ? 1.0 : min(best, 0.97)
    }

    /// Message de surcharge progressive (E point 4) — voir OverloadMessage.
    private var overloadLabel: String {
        let u = UnitSettings.shared
        return OverloadMessage.text(
            targetReps: evm.overloadTargetReps, currentReps: evm.overloadCurrentReps,
            targetVolume: evm.overloadTargetVolumeLbs.map(u.display),
            currentVolume: u.display(evm.overloadCurrentVolumeLbs),
            reached: evm.overloadReached, unit: u.label)
    }

    @ViewBuilder private func setHeaderWeightLabels() -> some View {
        let headerColor = Color.appTextSecondary
        Text("SET")
            .font(.appLabel).fontWeight(.bold).tracking(1).foregroundColor(headerColor)
            .frame(width: 28, alignment: .leading)
        Text(weightColumnLabel)
            .font(.appLabel).fontWeight(.bold).tracking(1).foregroundColor(headerColor)
        if ExerciseCalculator.doubledEquipment.contains(evm.equipmentType) {
            let activeIdx = evm.setBySetMode ? evm.currentSetIndex : 0
            if evm.sets.indices.contains(activeIdx) {
                let rawVal = Double(evm.sets[activeIdx].weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                let totalLbs = evm.totalWeight(for: units.toStorage(rawVal))
                if totalLbs > 0 {
                    Text("= \(units.format(totalLbs, decimals: 0))")
                        .font(.appMicro).fontWeight(.medium)
                        .foregroundColor(Color.appTextSecondary)
                }
            }
        }
        if evm.equipmentType != "bodyweight" {
            HStack(spacing: 4) {
                Button { adjustAllWeights(-1) } label: {
                    Image(systemName: "minus")
                        .font(.appMicro).fontWeight(.bold)
                        .frame(width: 22, height: 18)
                        .foregroundColor(Color.appTextSecondary)
                        .background(Color.appSurfaceInset)
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
                Button { adjustAllWeights(1) } label: {
                    Image(systemName: "plus")
                        .font(.appMicro).fontWeight(.bold)
                        .frame(width: 22, height: 18)
                        .foregroundColor(Color.forge)
                        .background(Color.forge.opacity(0.1))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
        if evm.equipmentType == "barbell" {
            Button {
                triggerImpact(style: .light)
                showPlateCalculator = true
            } label: {
                Image(systemName: "scalemass.fill")
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.forge)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.forge.opacity(0.12))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func setHeaderRepsLabels() -> some View {
        let headerColor = Color.appTextSecondary
        let repsLabel = evm.equipmentType == "fixed_weight" ? "REPS (OPT.)" : "REPS"
        Text(repsLabel)
            .font(.appLabel).fontWeight(.bold).tracking(1).foregroundColor(headerColor)
            .frame(width: evm.setBySetMode ? 132 : 140, alignment: .center)
        // W-C2 — hide RIR column for time-based exercises
        if showRIRColumn && !isTimeBased {
            HStack(spacing: 4) {
                VStack(spacing: 1) { // ponytail: micro-align, hors échelle volontaire
                    // « avant échec » retiré : se cassait lettre par lettre dans 70 pt ; le bouton info l'explique.
                    Text("RIR")
                        .font(.appCaption).fontWeight(.bold).tracking(1).foregroundColor(Color.appTextSecondary)
                }
                CardInfoButton(title: "RPE & RIR", entries: InfoEntry.rpeRirEntries)
            }
            .frame(width: 70, alignment: .center)
        }
    }

    @ViewBuilder private func setRowWeightSide(i: Int, isActive: Bool, isDone: Bool) -> some View {
        if isActive {
            Image(systemName: "chevron.right.2")
                .font(.appMicro).fontWeight(.semibold)
                .foregroundColor(Color.forge)
                .frame(width: 12)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
        Text("S\(i + 1)")
            .font(isActive ? .appBody : .appCaption).fontWeight(.bold)
            .foregroundColor(isDone ? Color.appSuccess : isActive ? Color.forge : Color.appTextSecondary)
            .frame(minWidth: 28)
            .onLongPressGesture(minimumDuration: 0.35) {
                guard allowAction() else { return }
                guard i > 0 else { return }
                evm.sets[i].weight = evm.sets[i - 1].weight
                evm.sets[i].reps   = evm.sets[i - 1].reps
                triggerImpact(style: .medium)
            }
            .accessibilityLabel("Série \(i + 1) sur \(evm.sets.count)")
            .accessibilityValue(isDone ? "Terminée" : isActive ? "Active" : "Non validée")
        StepperInput(
            valueStr: setText(i, \.weight),
            increment: weightIncrement,
            minimum: 0,
            placeholder: Double(evm.perSetHint(for: i)
                .replacingOccurrences(of: ",", with: ".")) ?? 0,
            isDisabled: evm.setBySetMode && !isActive && !isDone,
            autoFocus: false,
            isCompact: evm.setBySetMode,
            accessibilityTitle: weightColumnLabel
                .replacingOccurrences(of: " (\(units.label.uppercased()))", with: "")
                .localizedCapitalized,
            accessibilityUnit: units.isKg ? "kilogrammes" : "livres",
            editorPreparation: stepperContext(i, field: "weight", keyPath: \.weight)
        )
        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : (evm.setBySetMode ? 152 : 140))
    }

    /// Règle unique d'affichage du poids (E point 1) : un nombre SANS suffixe est toujours le TOTAL
    /// (historique, PR, e1RM) ; le poids par côté n'apparaît qu'avec un suffixe explicite.
    private var perSideSuffix: String? {
        switch evm.equipmentType {
        case "barbell", "trap_bar", "smith", "plate_machine": return "/côté"
        case "dumbbell":     return "/haltère"
        case "cable_double": return "/câble"
        default:             return nil
        }
    }
    /// « 205 lbs · 80/côté » (total d'abord) ; total seul hors barre/haltères/câbles.
    private func totalWithPerSide(_ totalLbs: Double) -> String {
        guard let suffix = perSideSuffix else { return units.format(totalLbs, decimals: 0) }
        let side = ExerciseCalculator.inputHint(currentWeight: totalLbs, equipmentType: evm.equipmentType, barWeight: evm.barWeight)
        return "\(units.format(totalLbs, decimals: 0)) · \(units.inputStr(side))\(suffix)"
    }

    /// Prescription de CETTE séance du programme, sinon son schéma ; même source que le nombre de
    /// séries (ExerciseCalculator.setsCount). Schéma absent ou illisible → erreur visible, jamais de valeur inventée.
    static let unreadableSchemeMessage = "Schéma absent ou illisible — corrige la séance dans Programme"
    private var displayedScheme: String {
        evm.schemeUnreadable ? Self.unreadableSchemeMessage : (prescription?.label ?? scheme)
    }

    /// Placeholder reps (E point 3) : valeur de la même série la dernière fois ; sinon (série ajoutée
    /// par la progression) bas de la fourchette prescrite ; sinon dernière valeur connue ; 1 en dernier recours.
    private func repsPlaceholder(for i: Int) -> Double {
        Double(evm.proposedReps(for: i) ?? 1)                  // règle unique : ExerciseViewModel.proposedReps
    }

    @ViewBuilder private func setRowRepsSide(i: Int, isActive: Bool, isDone: Bool) -> some View {
        StepperInput(
            valueStr: setText(i, \.reps),
            increment: 1,
            minimum: evm.equipmentType == "fixed_weight" ? 0 : 1,
            placeholder: repsPlaceholder(for: i),
            isInteger: true,
            isDisabled: evm.setBySetMode && !isActive && !isDone,
            isCompact: evm.setBySetMode,
            accessibilityTitle: trackingType == "plyo" ? "Sauts" : "Répétitions",
            editorPreparation: stepperContext(i, field: "reps", keyPath: \.reps,
                minimum: { evm.equipmentType == "fixed_weight" ? 0 : 1 }, isInteger: true)
        )
        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : (evm.setBySetMode ? 152 : 140))
        // W-C2 — hide RIR tiles for time-based exercises
        if showRIRColumn && !isTimeBased {
            RPEHelper.RIRTiles(
                rir: controlled($evm.sets[i].rir),
                disabled: evm.setBySetMode && !isActive && !isDone
            )
            .frame(width: 70)
            .accessibilityRepresentation {
                HStack {
                    ForEach(RPEHelper.options) { option in
                        Button("RIR, \(option.shortLabel) : \(option.label)") {
                            guard allowAction() else { return }
                            evm.sets[i].rir = option.rir
                            triggerImpact(style: .light)
                        }
                        .accessibilityAddTraits(evm.sets[i].rir.map { min($0, 4) } == option.rir ? .isSelected : [])
                        .disabled(evm.setBySetMode && !isActive && !isDone)
                    }
                }
            }
        }
    }

    @ViewBuilder private func setRowDistanceSide(i: Int, isActive: Bool, isDone: Bool) -> some View {
        HStack(spacing: 4) {
            StepperInput(
                valueStr: setText(i, \.distance),
                increment: 5,
                minimum: 0,
                placeholder: Double(ExerciseCalculator.distanceTarget(scheme: scheme) ?? 0),
                isInteger: true,
                isDisabled: evm.setBySetMode && !isActive && !isDone,
                isCompact: evm.setBySetMode,
                accessibilityTitle: "Distance",
                accessibilityUnit: "mètres",
                editorPreparation: stepperContext(i, field: "distance", keyPath: \.distance, isInteger: true)
            )
            .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 100)
            Text("m").font(.appCaption).foregroundColor(Color.appTextSecondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func setRowPrescriptionIcon(i: Int) -> some View {
        if let p = prescription, !evm.sets[i].reps.isEmpty, let entered = Int(evm.sets[i].reps) {
            Image(systemName: entered >= p.repMin ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.appLabel)
                .foregroundColor(entered >= p.repMin ? Color.appSuccess : Color.appTextSecondary)
                .transition(.opacity)
                .accessibilityLabel(entered >= p.repMin ? "Cible de répétitions atteinte" : "Cible de répétitions non atteinte")
        }
    }

    @ViewBuilder private func setRowActionButton(i: Int, isActive: Bool, isDone: Bool) -> some View {
        if isDone {
            Image(systemName: "checkmark.circle.fill")
                .font(.appHeadline).foregroundColor(Color.appSuccess)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var setCompletionButton: some View {
        let isLastSet = evm.currentSetIndex >= evm.sets.count - 1
        let label = isLastSet
            ? (evm.isEditing ? "Mettre à jour l’exercice" : "Logger l’exercice")
            : "Terminer la série \(evm.currentSetIndex + 1)"
        Button {
            advanceSet()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isLastSet ? "checkmark.circle.fill" : "checkmark")
                    .accessibilityHidden(true)
                Text(label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(dynamicTypeSize.isAccessibilitySize ? .body.weight(.bold) : .appBody.weight(.bold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundColor(Color.onAccent)
            .background(Color.forge)
            .cornerRadius(8)
        }
        .accessibilityLabel(label)
        .buttonStyle(SpringButtonStyle(scale: 0.88))
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// Seul déclencheur automatique du repos : fin d'une série INTERMÉDIAIRE (advanceSet).
    /// Jamais au log de l'exercice / dernière série (doLog) : transition vers l'exercice
    /// suivant (Build G). Gardes d'origine inchangées :
    /// réglage `auto_start_rest_timer`, repos > 0, hors mobilité. Superset : le 1er
    /// membre reçoit restSeconds == nil (WorkoutActiveView forceNoRest, DayComposer
    /// firstInPair) → le repos ne part qu'après B.
    /// Renvoie true s'il a démarré un repos (son run est retenu pour l'undo, 4.2).
    @discardableResult
    private func startAutoRestIfEnabled() -> Bool {
        guard trackingType != "mobility", autoStartTimer, let secs = restSeconds, secs > 0 else { return false }
        RestTimerManager.shared.start(seconds: secs, exerciseName: name)
        return true
    }

    /// Avancée de série commune au bouton « Terminer la série N » et au swipe.
    /// Anti-rebond partagé : un double tap (ou swipe + tap) ne saute plus une série.
    private func advanceSet() {
        let now = Date()
        // Fenêtre de 0,8 s : un double tap involontaire est < 0,5 s, une vraie série dure des dizaines de secondes.
        guard now.timeIntervalSince(lastSetAdvanceAt) >= 0.8, allowAction() else { return }
        lastSetAdvanceAt = now
        withAnimation {
            triggerImpact(style: .medium)
            if evm.currentSetIndex < evm.sets.count - 1 {
                let from = evm.currentSetIndex
                // 4.3 : done persisté AVANT d'avancer ; refus → l'avancée n'a pas lieu.
                let write = evm.markSet(from, done: true)
                guard write == .accepted else { if write != .skippedRetired { setStateRefusal = write }; return }
                setStateRefusal = nil
                evm.currentSetIndex += 1
                let started = startAutoRestIfEnabled()
                let undo = SetAdvanceUndo(fromIndex: from, restRun: started ? RestTimerManager.shared.runID : nil)
                // 6c : B lance le repos de fin de tour → Repos ici (undo local), main au partenaire à sa fermeture.
                if started, presentation == .focus, focusRestAllowed, pairPartnerPending, onSetCompleted != nil {
                    armSetUndo(undo)
                    pairHandOffAfterRest = undo
                    return
                }
                // 4.4d : paire en cours → l'undo suit l'écran (affiché chez le partenaire).
                // Sans partenaire à faire, le parent efface seulement l'undo croisé périmé.
                if !(pairPartnerPending && onSetCompleted != nil) { armSetUndo(undo) }
                onSetCompleted?(.set(undo))
            } else {
                clearSetUndo()   // dernière série : l'undo du log (doLog) prend le relais
                let snapshot = evm.sets
                evm.setBySetMode = false
                let wasLogged = evm.isLogged || logResult != nil
                doLog()
                // 4.4d : log avant la fin réelle de la paire → repos de la paire (B ; A n'a pas de repos), puis main au partenaire.
                if pairPartnerPending, let onSetCompleted, !wasLogged, evm.isLogged || logResult != nil {
                    let started = startAutoRestIfEnabled()
                    onSetCompleted(.log(sets: snapshot, restRun: started ? RestTimerManager.shared.runID : nil))
                }
            }
        }
    }

    /// Une seule fenêtre d'undo : celle de la dernière avancée (~8 s).
    private func armSetUndo(_ undo: SetAdvanceUndo) {
        setUndo = undo
        setUndoTask?.cancel()
        setUndoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { setUndo = nil }
        }
    }

    private func clearSetUndo() {
        setUndoTask?.cancel(); setUndoTask = nil
        setUndo = nil
    }

    /// Recule d'une série ; valeurs conservées ; arrête SEULEMENT le repos lancé par cette avancée.
    /// Pas soumis à l'anti-rebond (0,8 s) et le réinitialise : la série suivante n'est pas bloquée.
    private func undoSetAdvance() {
        guard let undo = setUndo, allowAction() else { return }
        defer { clearSetUndo() }
        guard let r = undo.resolve(currentIndex: evm.currentSetIndex,
                                   activeRun: RestTimerManager.shared.runID) else { return }
        // 4.3 : la série redevient « non faite » (persisté) ; refus → undo non appliqué.
        let write = evm.markSet(r.index, done: false)
        guard write == .accepted else { if write != .skippedRetired { setStateRefusal = write }; return }
        setStateRefusal = nil
        pairHandOffAfterRest = nil              // 6c : undo pendant le Repos de B → on reste sur B
        if r.stopsRest { RestTimerManager.shared.dismiss() }
        withAnimation { evm.currentSetIndex = r.index }
        lastSetAdvanceAt = .distantPast
        triggerImpact(style: .light)
    }

    /// 4.4d (C) : undo du partenaire, appliqué par la carte remontée — mêmes chemins que les undos locaux.
    /// Série : resolve + markSet + arrêt du repos de CETTE avancée. Log : removeLog(undo:), puis séries
    /// capturées au log restaurées (le log a effacé le brouillon), dernière série à refaire, repos du log arrêté.
    private func applyPendingPairUndo() {
        guard let pending = pendingPairUndo else { return }
        defer { pending.consumed() }
        switch pending.kind {
        case .set(let undo):
            setUndo = undo
            undoSetAdvance()
        case .log(let sets, let restRun):
            guard removeLog(undo: true) else { return }
            if restRun != nil && restRun == RestTimerManager.shared.runID { RestTimerManager.shared.dismiss() }
            evm.sets = sets
            evm.setBySetMode = true
            evm.currentSetIndex = max(0, sets.count - 1)
            let write = evm.saveDraft()
            if write != .accepted && write != .skippedRetired { setStateRefusal = write }
            triggerImpact(style: .light)
        }
    }

    /// 4.4d : undo de la dernière action du partenaire (même style que l'undo de série).
    @ViewBuilder private var pairUndoButton: some View {
        if let pairUndo {
            Button(action: pairUndo.action) {
                Label(pairUndo.label, systemImage: "arrow.uturn.backward")
                    .font(.appLabel.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(Color.appTextSecondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transition(.opacity)
        }
    }

    /// Message actionnable : ce qui s'est passé et quoi faire (4.3).
    @ViewBuilder private var setStateRefusalBanner: some View {
        if let refusal = setStateRefusal {
            Text(refusal == .rejectedContext
                 ? "Série non validée : la journée a changé (minuit passé ou plan modifié). Tes séries déjà enregistrées sont conservées ; celle-ci reste affichée mais n’est pas enregistrée. Note-la avant de fermer."
                 : "Série non validée : enregistrement local impossible. Ta saisie reste à l’écran. Réessaie « Terminer la série ».")
                .font(.appCaption)
                .foregroundColor(Color.appDanger)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isStaticText)
        }
    }

    @ViewBuilder private var setUndoButton: some View {
        if let undo = setUndo {
            Button(action: undoSetAdvance) {
                Label("Annuler · S\(undo.fromIndex + 1)", systemImage: "arrow.uturn.backward")
                    .font(.appLabel.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(Color.appTextSecondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Annuler la série \(undo.fromIndex + 1)")
            .transition(.opacity)
        }
    }

    @ViewBuilder private var setBySetLogButton: some View {
        if evm.setBySetMode {
            setCompletionButton
            setStateRefusalBanner
            setUndoButton
        }
    }

    @ViewBuilder private func timeSetRows() -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach([15, 30, 45, 60, 90, 120], id: \.self) { secs in
                    Button { guard allowAction() else { return }; for i in evm.sets.indices { evm.sets[i].duration = secs } } label: {
                        Text(evm.formatDuration(secs))
                            .font(.appCaption).fontWeight(.semibold)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Color.gray.opacity(0.15))
                            .foregroundColor(Color.appTextSecondary)
                            .cornerRadius(8)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            HStack {
                Text("SET").font(.appMicro).fontWeight(.bold).tracking(1).foregroundColor(Color.appTextSecondary).frame(width: 28, alignment: .leading)
                Text("DURÉE").font(.appMicro).fontWeight(.bold).tracking(1).foregroundColor(Color.appTextSecondary)
                Spacer()
            }
            ForEach(evm.sets.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    Text("S\(i + 1)").font(.appCaption).fontWeight(.bold).foregroundColor(Color.appTextSecondary).frame(width: 28)
                    Button { guard allowAction() else { return }; if evm.sets[i].duration > 5 { evm.sets[i].duration -= 5 } } label: {
                        Image(systemName: "minus.circle.fill").themeTitle(size: 22).font(.appTitle).foregroundColor(Color.appTextSecondary)
                    }.buttonStyle(.plain)
                    Text(evm.formatDuration(evm.sets[i].duration))
                        .font(.appHeadline).fontWeight(.bold).foregroundColor(.appTextPrimary)
                        .frame(minWidth: 64, alignment: .center)
                        .padding(.vertical, 8).padding(.horizontal, 12)
                        .background(Color.appSurfaceInset).cornerRadius(8)
                    Button { guard allowAction() else { return }; evm.sets[i].duration += 5 } label: {
                        Image(systemName: "plus.circle.fill").themeTitle(size: 22).font(.appTitle).foregroundColor(Color.appTextSecondary)
                    }.buttonStyle(.plain)
                    Spacer()
                }
            }
            HStack {
                Text("→ \(evm.sets.map { evm.formatDuration($0.duration) }.joined(separator: ", "))")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
                Spacer()
            }.padding(.top, 4)
        }
    }

    @ViewBuilder private func stubNotLoggableView() -> some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.badge.exclamationmark")
            Text("Saisie bientôt disponible")
                .font(.appCaption)
                .foregroundColor(Color.appTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    @ViewBuilder private func carrySetRows() -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                setHeaderWeightLabels()
                Text("Distance").font(.appCaption).foregroundColor(Color.appTextSecondary)
                Spacer()
            }
            ForEach(evm.sets.indices, id: \.self) { i in
                let isActive = evm.setBySetMode && i == evm.currentSetIndex
                let isDone   = evm.setBySetMode && i < evm.currentSetIndex
                (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 4))) {
                    setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                    setRowDistanceSide(i: i, isActive: isActive, isDone: isDone)
                    Spacer()
                    setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                }
                .accessibilityElement(children: .contain)
            }
            setBySetLogButton
        }
    }

    // ponytail: parallèle à carrySetRows. 3 colonnes de saisie (poids, reps,
    // hauteur/distance). Label 3e colonne résolu par exo via plyoMetricLabel.
    // Poids optionnel comme carry (Vince peut laisser vide en BW pur).
    // ViewThatFits header+row copié de setRows (L243-282) : 3 steppers débordent
    // sur écran étroit → repli 2 lignes (poids en haut, reps+hauteur en bas
    // décalés sous le stepper weight).
    @ViewBuilder private func plyoSetRows() -> some View {
        VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    setHeaderWeightLabels()
                    setHeaderRepsLabels()
                    Text(ExerciseCalculator.plyoMetricLabel(for: name))
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) { setHeaderWeightLabels(); Spacer() }
                    HStack(spacing: 4) {
                        Color.clear.frame(width: 28, height: 1)
                        setHeaderRepsLabels()
                        Text(ExerciseCalculator.plyoMetricLabel(for: name))
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                        Spacer()
                    }
                }
            }
            ForEach(evm.sets.indices, id: \.self) { i in
                let isActive = evm.setBySetMode && i == evm.currentSetIndex
                let isDone   = evm.setBySetMode && i < evm.currentSetIndex
                ViewThatFits(in: .horizontal) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 12) {
                            setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                            setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                            setRowIntensitySide(i: i, isActive: isActive, isDone: isDone)
                            setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                        }
                    }
                    HStack(spacing: 4) {
                        setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                        setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                        setRowIntensitySide(i: i, isActive: isActive, isDone: isDone)
                        Spacer()
                        setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                    }
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            setRowWeightSide(i: i, isActive: isActive, isDone: isDone)
                            Spacer()
                        }
                        HStack(spacing: 4) {
                            Color.clear.frame(width: isActive ? 44 : 28, height: 1)
                            setRowRepsSide(i: i, isActive: isActive, isDone: isDone)
                            setRowIntensitySide(i: i, isActive: isActive, isDone: isDone)
                            Spacer()
                            setRowActionButton(i: i, isActive: isActive, isDone: isDone)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
            setBySetLogButton
        }
    }

    @ViewBuilder private func setRowIntensitySide(i: Int, isActive: Bool, isDone: Bool) -> some View {
        let isHorizontal = ExerciseCalculator.plyoUnitLabel(for: name) == "m"
        HStack(spacing: 4) {
            StepperInput(
                valueStr: setText(i, \.intensity),
                increment: isHorizontal ? 1 : 5,
                minimum: 0,
                placeholder: 0,
                isInteger: !isHorizontal,
                isDisabled: evm.setBySetMode && !isActive && !isDone,
                isCompact: evm.setBySetMode,
                accessibilityTitle: ExerciseCalculator.plyoMetricLabel(for: name)
                    .replacingOccurrences(of: " (\(ExerciseCalculator.plyoUnitLabel(for: name)))", with: ""),
                accessibilityUnit: isHorizontal ? "mètres" : "centimètres",
                editorPreparation: stepperContext(i, field: "intensity", keyPath: \.intensity, isInteger: !isHorizontal)
            )
            .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 100)
            Text(ExerciseCalculator.plyoUnitLabel(for: name))
                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func protocolCard() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let h = hint, !h.isEmpty {
                Text(h)
                    .font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // ponytail: bouton Fait binaire. Toggle local ; le POST /api/log part via .doLog()
            // (bouton Logger global). Backend dérive protocol_completed=True via tracking_type.
            Button {
                triggerImpact(style: .medium)
                guard allowAction() else { return }
                if evm.sets.isEmpty { evm.sets = [SetInput()] }
                evm.sets[0].protocolCompleted.toggle()
            } label: {
                let done = evm.sets.first?.protocolCompleted == true
                HStack(spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                    Text(done ? "Fait" : "Marquer comme fait")
                        .font(.appBody).fontWeight(.semibold)
                    Spacer()
                }
                .padding(.vertical, 16).padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .background((done ? Color.appSuccess : Color.forge).opacity(0.12))
                .foregroundColor(done ? Color.appSuccess : Color.forge)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var avgTotalRow: some View {
        switch evm.equipmentType {
        case let e where ExerciseCalculator.doubledEquipment.contains(e):
            if let avg = evm.avgWeight {
                let avgLbs = units.toStorage(avg)
                let total  = evm.totalWeight(for: avgLbs)
                HStack {
                    Text("MOY. → TOTAL")
                        .font(.appMicro).fontWeight(.bold).tracking(1).foregroundColor(Color.appTextSecondary)
                    Spacer()
                    // Par côté explicite → total sans suffixe (E point 1)
                    Text("\(perSideSuffix.map { "\(units.inputStr(avgLbs))\($0)" } ?? units.format(avgLbs)) → \(units.format(total, decimals: 0))")
                        .font(.appLabel).fontWeight(.black).foregroundColor(Color.forge)
                }
                .padding(.top, 4)
            }
        case "bodyweight":
            if bodyWeight > 0 {
                HStack {
                    Text("TOTAL")
                        .font(.appMicro).fontWeight(.bold).tracking(1).foregroundColor(Color.appTextSecondary)
                    Spacer()
                    Text(units.format(bodyWeight))
                        .font(.appLabel).fontWeight(.black).foregroundColor(Color.forge)
                }
                .padding(.top, 4)
            }
        default:
            EmptyView()
        }
    }

    // MARK: - Body

    var body: some View {
        Group {
            if isCheckOnly {
                checkOnlyCard
            } else {
                fullCard
            }
        }
        .disabled(!mayEdit)
    }

    // Mode mobility : nom + rappel + case à cocher. Tap = toggle du set géré
    // par le parent (WorkoutSeanceView.mobilityChecked). Ni expand, ni log, ni
    // note, ni undo — juste un rappel qui avance la barre de progression.
    @ViewBuilder private var checkOnlyCard: some View {
        Button(action: { guard allowAction() else { return }; onCheckToggle?(); triggerImpact(style: .light) }) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isChecked ? Color.appSuccess.opacity(0.14) : Color.gray.opacity(0.11))
                        .frame(width: 34, height: 34)
                    Image(systemName: isChecked ? "checkmark" : "figure.flexibility")
                        .font(.appLabel).fontWeight(.semibold)
                        .foregroundColor(isChecked ? Color.appSuccess : Color.appTextSecondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.appHeadline).fontWeight(.bold)
                        .foregroundColor(.appTextPrimary)
                    Text(displayedScheme).font(.appCaption).foregroundColor(Color.appTextSecondary)
                    if let h = hint, !h.isEmpty {
                        Text(h)
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(cornerRadius: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isChecked ? Color.appSuccess.opacity(0.42) : Color.appOnSurface.opacity(0.07),
                        lineWidth: isChecked ? 1 : 0)
        )
        .opacity(isChecked ? 0.72 : 1.0)
        .animation(.easeInOut(duration: 0.25), value: isChecked)
    }

    @ViewBuilder private var mobilityContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline)
            Text(isSecondSession ? "Soir" : "Matin").font(.caption)
            Text("Prescrit : \(scheme)")
            persistenceIssueBanner
            Button {
                guard allowAction() else { return }
                if alreadyLogged { _ = removeLog(undo: true) }
                else {
                    evm.sets[0].protocolCompleted = true
                    doLog()
                }
            } label: {
                Label(alreadyLogged ? "Mobilité faite" : "Marquer comme faite",
                      systemImage: alreadyLogged ? "checkmark.circle.fill" : "circle")
            }
            .frame(minHeight: 44)
            Text("Checklist facultative · ne compte pas dans la complétion.").font(.caption)

        }.padding(16)
    }

    @ViewBuilder private var fullCard: some View {
        VStack(alignment: .leading, spacing: 0) {

            if presentation == .focus {
                FocusEffortSection(card: self)        // étape 4 : même carte, même evm, autre rendu
            } else if trackingType == "mobility" && requiresAcceptance {
                mobilityContent
            } else {
                // Bandeau accessoire (bouton déplacement matin↔soir/bonus, étape 4).
                // Intégré au flux pour ne pas chevaucher headerTrailing (poids/reps).
                if let topAccessory, !isSkippedCompact {
                    HStack { Spacer(); topAccessory }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                // MARK: Header — always visible, tap to expand/collapse
                headerButton
                if isSkippedCompact {
                    Button { changeSkipped(false) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward")
                            Text("Reprendre l'exercice")
                        }
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(Color.appDanger)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.appDanger.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.appDanger.opacity(0.4), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .accessibilityLabel("Reprendre \(name), exercice sauté")
                }
                persistenceIssueBanner

                // MARK: Expanded content
                if cardExpanded { ExpandedSection(card: self) }
            }
        }
        .glassCard(cornerRadius: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    borderColor,
                    lineWidth: isCurrentHero
                        ? 1.5
                        : ((isUpcomingCompact || isCompletedCompact)
                            ? .appHairline
                            : (alreadyLogged || isFocused ? 1 : 0))
                )
        )
        .overlay(alignment: .topLeading) {
            if showsReorderHandle && isUpcomingCompact {
                Image(systemName: "line.3.horizontal")
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.appTextMuted)
                    .frame(width: 44, height: 44)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: alreadyLogged)
        .onAppear {
            evm.onLocalEdit = onFirstInput
            evm.reactivate()
            evm.restoredLogUnreadable = restoredLogUnreadable
            if let recoveredInitialState {
                evm.initializeRecovery(recoveredInitialState)
            } else {
                evm.initializeSets()
            }
            if !evm.painZone.isEmpty || !exoNote.isEmpty { showAdvanced = true }
            if preparesEditors { editorController.attach(evm, requiresEnduranceInspection: isTimeBased) }
            sourceRegistration?.appear(editorController)
            onSetChange?(evm.currentSetIndex, evm.sets.count)
            applyPendingPairUndo()
        }
        .onChange(of: evm.currentSetIndex) { _, idx in
            onSetChange?(idx, evm.sets.count)
        }
        .onChange(of: evm.sets.count) { _, count in
            onSetChange?(evm.currentSetIndex, count)
        }
        .onDisappear {
            flushTransitionRIR()                     // 4.6 : sortie (fermeture, onglet) avant retrait
            clearSetUndo()
            sourceRegistration?.disappear(editorController)
            if preparesEditors { editorController.detach() }
            evm.retire()   // en dernier : la mise de côté Day Composer lit l'état d'avant
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.flushDrafts)) { _ in
            flushTransitionRIR()                     // 4.6 : Suivant, Liste, récap passent par la porte
            evm.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            flushTransitionRIR()                     // 4.6 : passage en arrière-plan
        }
        .onReceive(RestTimerManager.shared.$isVisible) { visible in
            // 6c : repos de fin de tour fermé (GO, Passer, fin) → main au partenaire, undo croisé chez lui.
            guard !visible, let undo = pairHandOffAfterRest else { return }
            pairHandOffAfterRest = nil
            onSetCompleted?(.set(undo))
        }
        .onChange(of: logResult == nil) { _, unlogged in
            if unlogged { focusTransitionRIR = nil }   // undo du log : plus de choix en attente
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugFocusPrimaryAction)) { _ in
            guard presentation == .focus else { return }
            if focusShowsTransition { focusContinue?.action() }
            else if focusRestSetIndex(RestTimerManager.shared) == nil { focusCompleteSet() }   // Repos : pas d'action principale
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugFocusRest)) { note in
            guard presentation == .focus, let i = focusRestSetIndex(RestTimerManager.shared) else { return }
            if let rir = note.object as? Int {          // même effet qu'un appui sur la tuile
                controlled($evm.sets[i].rir).wrappedValue = evm.sets[i].rir == rir ? nil : rir
            } else if let step = note.object as? String, step.hasPrefix("reps") {   // String : un Bool passerait pour un Int (NSNumber)
                focusRestStep(at: i, reps: true, step == "reps+" ? 1 : -1)
            } else if note.object as? String == "undo" {
                undoSetAdvance()                         // même action que « Annuler · S(n) »
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugLogUndo)) { note in
            if note.object as? String == name { undoLogTapped() }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugFocusTransition)) { note in
            if presentation == .focus, note.object as? String == "cancelEdit" { focusCancelEdit(); return }
            guard presentation == .focus, focusShowsTransition else { return }
            if let rir = note.object as? Int {           // même effet qu'un appui sur la tuile
                focusTransitionRIRBinding.wrappedValue = focusTransitionRIRBinding.wrappedValue == rir ? nil : rir
            } else if let action = note.object as? String {
                focusEdit(addSet: action == "add")       // "edit" = Modifier, "add" = Ajouter une série
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugFocusPairUndo)) { _ in
            guard presentation == .focus else { return }
            pairUndo?.action()
        }
        #endif
        // Pré-remplissage automatique supprimé (2026-07-13) : saisir est un
        // acte utilisateur, le placeholder gris est le hint, "Reprendre la
        // dernière séance" est la restitution explicite. Trois canaux, jamais
        // mélangés. (Crime : cards qui semblaient déjà faites à l'ouverture.)
        .onChange(of: evm.setsCount) {
            guard mayEdit else { return }
            evm.syncSetsCount()
        }
        .onChange(of: logResult == nil) { _, isNil in
            let selfRemoved = selfRemovedLog
            selfRemovedLog = false                  // baissé à CHAQUE changement (nil ou non), jamais laissé levé
            guard mayEdit else { return }
            if isNil && !requiresAcceptance && !selfRemoved {   // retrait externe : nettoyage comme avant
                evm.resetAfterClear()
                if preparesEditors { editorController.removedEquipmentLog() }
            }
        }
        .onChange(of: evm.localPersistenceIssue) { _, issue in
            if let issue {
                showSaved = false
                onPersistenceRefused?(issue)
            }
        }
        .onChange(of: evm.draftSavedAt) { _, savedAt in
            if savedAt != nil { onDraftPersisted?() }
        }
        .onChange(of: evm.isEditing) { _, editing in
            if editing {
                undoTask?.cancel(); undoTask = nil
                withAnimation(.easeOut(duration: 0.2)) { showUndo = false }
            }
        }
        .confirmationDialog("Changer l'exercice ?", isPresented: $confirmSwapAfterLog, titleVisibility: .visible) {
            Button("Changer et effacer le log", role: .destructive) {
                guard removeLog() else { return }
                triggerImpact(style: .medium)
                onSwap?()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le log de cet exercice sera effacé.")
        }
        .confirmationDialog(Text("Sauter \(name) ?"), isPresented: $confirmSkip, titleVisibility: .visible) {
            Button("Sauter cet exercice", role: .destructive) {
                changeSkipped(true)
            }
            Button("Continuer", role: .cancel) {}
        }
        .sheet(isPresented: $showPlateCalculator) { plateCalculatorSheetView }
    }

    @ViewBuilder private var headerButton: some View {
        Button(action: { guard !isSkippedCompact, allowAction() else { return }; onToggle() }) {
            HStack(alignment: isCurrentHero ? .top : .center,
                   spacing: (isUpcomingCompact || isCompletedCompact) ? 8 : 12) {
                if isUpcomingCompact {
                    Color.clear.frame(width: 28, height: 28)
                } else {
                    ZStack {
                        Circle()
                            .fill(isSkippedCompact ? Color.appDanger.opacity(0.14) : alreadyLogged
                                  ? Color.appSuccess.opacity(0.14)
                                  : isCurrentHero ? Color.forge.opacity(0.14) : Color.gray.opacity(0.11))
                            .frame(width: isCompletedCompact ? 28 : 34,
                                   height: isCompletedCompact ? 28 : 34)
                        Image(systemName: isSkippedCompact ? "forward.fill" : alreadyLogged ? "checkmark" : "dumbbell")
                            .font(isCompletedCompact ? .appMicro : .appLabel).fontWeight(.semibold)
                            .foregroundColor(isSkippedCompact ? Color.appDanger : alreadyLogged
                                             ? Color.appTextMuted
                                             : isCurrentHero ? Color.forge : Color.gray)
                    }
                }
                VStack(alignment: .leading,
                       spacing: isCurrentHero ? 6 : ((isUpcomingCompact || isCompletedCompact) ? 2 : 4)) {
                    if isCurrentHero {
                        Text("EXERCICE ACTUEL")
                            .font(.appMicro).fontWeight(.bold).tracking(1.6)
                            .foregroundColor(Color.forge)
                    }
                    HStack(spacing: 8) {
                        let titleFont: Font = isCurrentHero
                            ? .appCardMetricTitle   // police des titres (Lecteur : pas la police des chiffres)
                            : (cardExpanded ? .appTitle : ((isUpcomingCompact || isCompletedCompact) ? .appBody : .appHeadline))
                        let titleWeight: Font.Weight = cardExpanded ? .heavy : (isCompletedCompact ? .semibold : .bold)
                        // Titre du thème (casse, interlettrage) quand la police est appCardMetric ou appTitle.
                        let titleSize: CGFloat? = isCurrentHero ? AppTheme.shared.heroNumberSize - 6
                            : (cardExpanded ? AppTheme.shared.identity.titleSize ?? 22 : nil)
                        Text(name)
                            .font(titleFont)
                            .fontWeight(titleWeight)
                            .tracking((cardExpanded ? 0.3 : 0) + (titleSize ?? 0) * AppTheme.shared.identity.titleTrackingEm)
                            .textCase(titleSize == nil ? nil : AppTheme.shared.identity.titleCase)
                            .foregroundColor(isCompletedCompact ? Color.appTextSecondary : Color.appTextPrimary)
                            // Une ligne qui rétrécit plutôt qu'un mot coupé (« Pendla / y Row »).
                            .lineLimit(isCurrentHero ? 1 : nil)
                            .minimumScaleFactor(isCurrentHero ? 0.6 : 1)
                            .themeMarquee(isCurrentHero)   // Lecteur : défile au lieu de rétrécir
                            .layoutPriority(isCurrentHero ? 1 : 0)
                        if isReplaced && !isCompletedCompact {
                            Text("remplacé")
                                .font(.appMicro).fontWeight(.semibold).foregroundColor(Color.forge)
                                .padding(.horizontal, 4).padding(.vertical, 4)
                                .background(Color.forge.opacity(0.12)).clipShape(Capsule())
                        }
                        if isBonus {
                            Text("Bonus")
                                .font(.appMicro).fontWeight(.semibold).foregroundColor(Color.forge)
                                .padding(.horizontal, 4).padding(.vertical, 4)
                                .background(Color.forge.opacity(0.12)).clipShape(Capsule())
                        }
                        let hasCoaching = logResult == nil && (
                            (suggestion?.suggestionType != "maintain" && suggestion != nil) ||
                            (hint != nil && !(hint?.isEmpty ?? true))
                        )
                        if hasCoaching && !isCompletedCompact {
                            Image(systemName: "bolt.fill")
                                .font(.appMicro)
                                .foregroundColor(Color.forge)
                                .padding(4)
                                .background(Color.forge.opacity(0.15))
                                .clipShape(Circle())
                        }
                    }
                    Text(isSkippedCompact ? "Sauté" : [displayedScheme, rirLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(isCurrentHero
                              ? .appLabel
                              : ((isUpcomingCompact || isCompletedCompact) ? .appMicro : .appCaption))
                        .fontWeight(isCurrentHero ? .semibold : .regular)
                        .foregroundColor(isSkippedCompact ? Color.appDanger : isCurrentHero
                                         ? Color.appTextSecondary
                                         : ((isUpcomingCompact || isCompletedCompact) ? Color.appTextMuted : Color.gray))
                }
                Spacer()
                headerTrailing
            }
            .padding(.horizontal, 16)
            .padding(.vertical, isCompletedCompact ? 6 : (isUpcomingCompact ? 8 : 16))
        }
        .buttonStyle(.plain)
    }

    /// Résumé compact des séries loggées pour l'affichage en chip.
    /// Reps identiques → "N×R" ; reps variées → r.reps brut.
    private func loggedRepsSummary(_ r: ExerciseLogResult) -> String {
        let parts = r.reps.split(separator: ",").map(String.init)
        guard !parts.isEmpty else { return r.reps }
        let count = r.sets.count > 0 ? r.sets.count : parts.count
        if let first = parts.first, parts.allSatisfy({ $0 == first }) {
            return "\(count)×\(first)"
        }
        return r.reps
    }

    @ViewBuilder private var headerTrailing: some View {
        if isSkippedCompact {
            Image(systemName: "forward.fill").foregroundColor(Color.appDanger)
        } else if isCompletedCompact {
            HStack(spacing: 8) {
                if let r = logResult {
                    HStack(spacing: 4) {
                        if isTimeBased {
                            Text(r.reps.split(separator: ",").compactMap { Int($0) }
                                    .map { evm.formatDuration($0) }.first ?? "—")
                        } else if r.isMixedEquipment {
                            EquipmentGroupsText(result: r, alignment: .trailing)
                        } else {
                            if r.weight > 0 {
                                Text(units.format(r.weight))
                            }
                            Text(loggedRepsSummary(r))
                        }
                    }
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.appTextSecondary)
                }
                if logResult != nil {
                    Button {
                        guard allowAction() else { return }
                        evm.beginEdit()
                        if !isExpanded { onToggle() }
                    } label: {
                        Image(systemName: "pencil")
                            .font(.appCaption).fontWeight(.semibold)
                            .foregroundColor(Color.appTextMuted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.appTextMuted)
                        .frame(width: 28, height: 28)
                }
            }
        } else if alreadyLogged && !evm.isEditing, let r = logResult {
            HStack(spacing: 8) {
                noteIconButton
                ExerciseRestCountdown(name: name, timer: .shared)
                VStack(alignment: .trailing, spacing: 4) {
                    if isTimeBased {
                        Text(r.reps.split(separator: ",").compactMap { Int($0) }
                                .map { evm.formatDuration($0) }.first ?? "—")
                            .font(.appLabel).fontWeight(.black).foregroundColor(.appTextPrimary)
                    } else if r.isMixedEquipment {
                        EquipmentGroupsText(result: r, alignment: .trailing)
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    } else {
                        Text(loggedRepsSummary(r))
                            .font(.appLabel).fontWeight(.black).foregroundColor(.appTextPrimary)
                        if r.weight > 0 {
                            Text(units.format(r.weight))
                                .font(.appMicro).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
                Button {
                    guard allowAction() else { return }
                    evm.beginEdit()
                    if !isExpanded { onToggle() }
                } label: {
                    Image(systemName: "pencil.circle")
                        .themeTitle(size: 22).font(.appTitle)
                        .foregroundColor(Color.appTextSecondary)
                }
                .buttonStyle(.plain)
            }
        } else if isUpcomingCompact {
            Image(systemName: "chevron.down")
                .font(.appCaption).fontWeight(.semibold)
                .foregroundColor(Color.appTextMuted)
                .frame(width: 28, height: 28)
        } else {
            HStack(spacing: 8) {
                noteIconButton
                if !isTimeBased, evm.lastReps != "—", !evm.lastReps.isEmpty {
                    VStack(alignment: .trailing, spacing: 1) { // ponytail: micro-align, hors échelle volontaire
                        if evm.equipmentType == equipmentType, let sw = suggestion?.suggestedWeight, sw > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "bolt.fill").font(.appMicro).foregroundColor(Color.appTextSecondary)
                                Text(units.format(sw))
                                    .font(.appCaption).fontWeight(.bold).foregroundColor(Color.appTextSecondary)
                            }
                        } else if evm.inputHint > 0 {
                            Text(units.format(evm.inputHint))
                                .font(.appCaption).fontWeight(.semibold).foregroundColor(Color.appTextSecondary)
                        }
                        Text(evm.lastReps).font(.appMicro).foregroundColor(Color.appTextSecondary)
                    }
                }
                Image(systemName: "chevron.up").font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.appTextSecondary)
                    .rotationEffect(.degrees(isExpanded ? 0 : 180))
                    .animation(.easeInOut(duration: 0.22), value: isExpanded)
            }
        }
    }

    // The iOS background snapshot rebuilds this editor on the main-thread stack.
    // Calling all three builders inline accumulated their large generic values
    // until the stack guard was hit (2026-10-06 device crash reports). Nominal
    // child views let SwiftUI evaluate each body after its parent has returned.
    // The card remains the sole state owner: these values reuse its installed
    // State/StateObject/Binding storage, without creating or restoring an EVM.
    private struct ExpandedSection: View {
        let card: ExerciseCard
        var body: some View { card.expandedContent }
    }

    private struct FocusEffortSection: View {
        let card: ExerciseCard
        // Redessin au démarrage / à la fermeture du repos seulement (le décompte passe par TimelineView).
        @ObservedObject private var timer = RestTimerManager.shared
        var body: some View {
            if card.focusShowsTransition { card.focusTransitionContent }
            else if let i = card.focusRestSetIndex(timer) { card.focusRestContent(i, timer: timer) }
            else { card.focusEffortContent }
        }
    }

    private struct FormSection: View {
        let card: ExerciseCard
        var body: some View { card.formView }
    }

    private struct SetRowsSection: View {
        let card: ExerciseCard
        var body: some View { card.setRows() }
    }

    @ViewBuilder private var expandedContent: some View {
        Divider().background(Color.appSurfaceInset)
        VStack(alignment: .leading, spacing: isCurrentHero ? 20 : 16) {
            expandedTopBar
            if evm.isFirstTime && !alreadyLogged {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Text("Première fois pour cet exercice — pas d'historique encore.")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
            }
            if logResult == nil, evm.equipmentType == equipmentType, let s = suggestion, s.suggestionType != "maintain" {
                CoachingChip(suggestion: s)
            }
            if let h = hint, !h.isEmpty {
                Text(h).font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if alreadyLogged && !evm.isEditing {
                loggedStateDisplay
            } else {
                FormSection(card: self)
                    .padding(isCurrentHero ? 12 : 0)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isCurrentHero ? Color.appSeparatorStrong : Color.clear,
                                    lineWidth: .appHairline)
                    )
                    .cornerRadius(12)
            }
            historySection
            if let next = nextExerciseName {
                HStack(spacing: 4) {
                    Text("SUIVANT")
                        .font(.appMicro).fontWeight(.bold).tracking(isCurrentHero ? 1.2 : 0)
                        .foregroundColor(isCurrentHero ? Color.appTextMuted : Color.appTextSecondary)
                    Image(systemName: "arrow.right")
                        .font(.appMicro).fontWeight(.bold)
                        .foregroundColor(isCurrentHero ? Color.forge : Color.appTextSecondary)
                    Text(next)
                        .font(isCurrentHero ? .appLabel : .appCaption).fontWeight(.medium)
                        .foregroundColor(isCurrentHero ? Color.appTextSecondary : Color.appTextSecondary)
                    Spacer()
                }
                .padding(.horizontal, isCurrentHero ? 12 : 0)
                .padding(.vertical, isCurrentHero ? 10 : 0)
                .padding(.top, isCurrentHero ? 0 : 4)
                .background(isCurrentHero ? Color.appSurfaceInset : Color.clear)
                .cornerRadius(8)
            }
        }
        .padding(isCurrentHero ? 20 : 16)
        .onChange(of: evm.draftSavedAt) { _ in
            guard !evm.isLogged else { return }
            withAnimation(.easeIn(duration: 0.15)) { showSaved = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                withAnimation(.easeOut(duration: 0.4)) { showSaved = false }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showSaved {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark").font(.appMicro).fontWeight(.bold)
                    Text("Sauvegardé").font(.appMicro)
                }
                .foregroundColor(Color.appSuccess)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.appSuccess.opacity(0.08))
                .cornerRadius(8)
                .padding(12)
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder private var expandedTopBar: some View {
        HStack {
            Menu {
                if let onSwap {
                    Button {
                        if alreadyLogged {
                            confirmSwapAfterLog = true
                        } else {
                            triggerImpact(style: .light)
                            guard allowAction() else { return }
                            onSwap()
                        }
                    } label: { Label("Changer l'exercice", systemImage: "arrow.left.arrow.right") }
                }
                if !evm.isEditing && !evm.isSkipped {
                    Button(role: .destructive) { confirmSkip = true } label: {
                        Label("Sauter l'exercice", systemImage: "forward.fill")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(Color.appTextSecondary)
                    .frame(width: 44, height: 44)
                    .background(Color.appSurfaceInset).clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Plus d'actions pour \(name)")
            Spacer()
            Menu {
                Button { changeEquipment("landmine") } label: { Label("Landmine", systemImage: "minus.circle.fill") }
                Button { changeEquipment("barbell") }      label: { Label("Barre",        systemImage: "minus.circle.fill") }
                Button { changeEquipment("trap_bar") }     label: { Label("Trap bar",     systemImage: "minus.circle.fill") }
                Button { changeEquipment("smith") }        label: { Label("Smith",        systemImage: "minus.circle.fill") }
                Button { changeEquipment("ez_bar") }       label: { Label("EZ-Bar",       systemImage: "waveform") }
                Button { changeEquipment("dumbbell") }     label: { Label("Haltères",     systemImage: "dumbbell.fill") }
                Button { changeEquipment("dumbbell_single") } label: { Label("Un haltère", systemImage: "dumbbell") }
                Button { changeEquipment("machine") }      label: { Label("Machine",      systemImage: "gearshape.fill") }
                Button { changeEquipment("plate_machine") } label: { Label("Machine à plaques", systemImage: "square.stack.3d.up.fill") }
                Button { changeEquipment("cable_single") } label: { Label("Câble",        systemImage: "arrow.up.and.down.circle") }
                Button { changeEquipment("cable_double") } label: { Label("Câble ×2",     systemImage: "arrow.left.and.right.circle") }
                Button { changeEquipment("bodyweight") }   label: { Label("Poids corps",  systemImage: "figure.walk") }
                Button { changeEquipment("press") }        label: { Label("Presse",       systemImage: "arrow.down.to.line.compact") }
                Button { changeEquipment("fixed_weight") } label: { Label("Poids fixe",   systemImage: "scalemass.fill") }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: equipmentIcon(evm.equipmentType)).font(.appCaption)
                    Text(equipmentLabel).font(.appCaption).fontWeight(.semibold)
                    Image(systemName: "chevron.down").font(.appMicro).fontWeight(.semibold)
                }
                .foregroundColor(evm.equipmentType == equipmentType ? Color.appTextSecondary : Color.appTextSecondary)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(evm.equipmentType == equipmentType ? Color.appSurfaceInset : Color.clear)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var loggedStateDisplay: some View {
        if evm.isSkipped {
            HStack(spacing: 8) {
                Image(systemName: "forward.fill").font(.appLabel).foregroundColor(Color.appTextSecondary)
                Text("Sauté").font(.appLabel).foregroundColor(Color.appTextSecondary)
                Spacer()
                Button(action: { changeSkipped(false) }) {
                    Image(systemName: "arrow.counterclockwise").font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
            .background(Color.appSurfaceInset).cornerRadius(8)
        } else if let r = logResult {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    if isTimeBased {
                        HStack(spacing: 4) {
                            Image(systemName: "timer").font(.appCaption).foregroundColor(Color.appTextSecondary)
                            Text(r.reps.split(separator: ",").compactMap { Int($0) }
                                    .map { evm.formatDuration($0) }.joined(separator: ", "))
                                .font(.appLabel).fontWeight(.semibold).foregroundColor(.appTextPrimary)
                        }
                    } else if r.isMixedEquipment {
                        EquipmentGroupsText(result: r)
                            .font(.appLabel).foregroundColor(.appTextPrimary)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "scalemass.fill").font(.appCaption).foregroundColor(Color.appTextSecondary)
                            Text(units.format(r.weight)).font(.appLabel).fontWeight(.semibold).foregroundColor(.appTextPrimary)
                        }
                        Text("·").foregroundColor(Color.appTextSecondary)
                        HStack(spacing: 4) {
                            Image(systemName: "repeat").font(.appCaption).foregroundColor(Color.appTextSecondary)
                            Text(r.reps).font(.appLabel).fontWeight(.semibold).foregroundColor(.appTextPrimary)
                        }
                    }
                    if let rpe = r.rpe {
                        Text("·").foregroundColor(Color.appTextSecondary)
                        Text("RPE \(String(format: "%.1f", rpe))")
                            .font(.appLabel).fontWeight(.bold).foregroundColor(rpeColor(rpe))
                    }
                    Spacer()
                }
                // Record : séries de l'équipement de la carte seulement, contre l'historique du même équipement.
                let own = r.isMixedEquipment
                    ? r.equipmentGroups.first { $0.equipment == evm.equipmentType }?.averageWeight : r.weight
                if !isTimeBased, let own,
                   let previousBest = evm.equipmentData?.currentWeight,
                   previousBest > 0, own > previousBest {
                    HStack(spacing: 8) {
                        Text("🏆 PR!").font(.appCaption).fontWeight(.black).foregroundColor(Color.appSuccess)
                        Text("Nouveau record → \(units.format(own))").font(.appMicro).foregroundColor(Color.appSuccess)
                        Spacer()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.appSuccess.opacity(0.08)).cornerRadius(8)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
            .background(Color.appSuccess.opacity(0.08)).cornerRadius(8)
            .contextMenu {
                Button { guard allowAction() else { return }; evm.beginEdit() } label: { Label("Modifier", systemImage: "pencil") }
                Button(role: .destructive) {
                    _ = removeLog()
                } label: { Label("Réinitialiser", systemImage: "arrow.counterclockwise") }
            }
        }
    }

    @ViewBuilder private var formView: some View {
        if evm.equipmentType == "landmine" {
            Text("Plaques seules · charge sur une extrémité")
                .font(.appCaption).foregroundColor(.appTextSecondary)
        } else if evm.equipmentType == "trap_bar" {
            Text(evm.trapBarWeight.map { "Barre \(units.format($0)) · plaques par côté" }
                 ?? "Poids de la barre inconnu · à renseigner au catalogue")
                .font(.appCaption).foregroundColor(.appTextSecondary)
        }
        // Rappel note dernière séance
        if let prev = evm.weightData?.history?.first(where: { ($0.sessionNotes ?? "").isEmpty == false }),
           let prevNote = prev.sessionNotes, !hidePreviousNote {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "note.text").font(.appCaption).foregroundColor(Color.forge)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dernière séance · \(prev.date ?? "")")
                        .font(.appMicro).fontWeight(.semibold).foregroundColor(Color.forge)
                    Text(prevNote.count > 120 ? String(prevNote.prefix(120)) + "…" : prevNote)
                        .font(.appCaption).foregroundColor(Color.appOnSurface)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button { withAnimation { hidePreviousNote = true } } label: {
                    Image(systemName: "xmark").font(.appMicro).foregroundColor(Color.appTextSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.forge.opacity(0.07))
            .cornerRadius(8)
        }
        if !isTimeBased, evm.lastReps != "—", !evm.lastReps.isEmpty {
            Button {
                triggerImpact(style: .medium)
                guard allowAction() else { return }
                evm.fillFromLastSession()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise").font(.appCaption)
                    Text("Reprendre la dernière séance").font(.appCaption).fontWeight(.semibold)
                }
                .foregroundColor(Color.forge)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 8)
                .background(Color.forge.opacity(0.08)).cornerRadius(8)
            }
            .buttonStyle(.plain)
        }
        if let p = prescription {
            HStack(spacing: 8) {
                Text(p.label)
                    .font(.appCaption).fontWeight(.bold).foregroundColor(Color.appTextSecondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.gray.opacity(0.12)).cornerRadius(8)
                if let note = p.note {
                    Text(note).font(.appMicro).foregroundColor(Color.forge).lineLimit(1)
                }
                Spacer()
            }
        }
        if evm.currentWeight > 0 {
            // W-D3 — only show RECOMMANDÉ when there's a real non-zero weight
            HStack {
                Text("RECOMMANDÉ")
                    .font(.appMicro).fontWeight(.semibold).tracking(1).foregroundColor(Color.appTextSecondary)
                Spacer()
                Text(totalWithPerSide(evm.currentWeight))
                    .font(.appLabel).fontWeight(.bold).foregroundColor(Color.forge)
            }
        } else if !alreadyLogged {
            // W-D3 — first use: neutral placeholder instead of "RECOMMANDÉ 0.0"
            Text("Entre ta charge de départ")
                .font(.appCaption)
                .foregroundColor(Color.appTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !isTimeBased && !evm.warmupSets.isEmpty {
            Button {
                withAnimation { evm.showWarmup.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: evm.showWarmup ? "chevron.down" : "flame")
                        .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    Text("Échauffement (\(Int(evm.currentWeight)) \(UnitSettings.shared.label))")
                        .font(.appCaption).fontWeight(.medium).foregroundColor(Color.appTextSecondary)
                }
            }
            .buttonStyle(.plain)
            if evm.showWarmup {
                VStack(spacing: 4) {
                    ForEach(evm.warmupSets, id: \.pct) { ws in
                        HStack {
                            Text("\(ws.pct)%")
                                .font(.appMicro).fontWeight(.bold).foregroundColor(Color.appTextSecondary).frame(width: 32)
                            Text("1×5 @ \(UnitSettings.shared.format(ws.weight, decimals: 1))")
                                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
                .padding(8).background(Color.gray.opacity(0.05)).cornerRadius(8)
            }
        }
        if trackingType == "protocol" {
            protocolCard()
        } else if trackingType == "carry" {
            carrySetRows()
        } else if trackingType == "plyo" {
            plyoSetRows()
        } else if isNonLoggable {
            stubNotLoggableView()
        } else if isTimeBased {
            EnduranceTimerSection(
                sets: evm.sets,
                exerciseName: name,
                isUnilateral: isUnilateral,
                onSetCompleted: { idx, side, dur in _ = deliverDuration(idx, side: side, duration: dur) },
                preparation: preparesEditors ? editorController : nil,
                deliverPreparedCompletion: preparesEditors ? { idx, side, dur in
                    deliverDuration(idx, side: side, duration: dur)
                } : nil
            )
        } else { SetRowsSection(card: self) }
        HStack(spacing: 12) {
            Button {
                guard allowAction() else { return }
                if evm.sets.count > 1 { evm.sets.removeLast() }
            } label: {
                Image(systemName: "minus.circle").themeTitle(size: 22).font(.appTitle)
                    .foregroundColor(evm.sets.count > 1 ? Color.appDanger : Color.appTextSecondary)
            }
            .disabled(evm.sets.count <= 1).buttonStyle(.plain)
            Text("\(evm.sets.count) série\(evm.sets.count > 1 ? "s" : "")")
                .font(.appCaption).fontWeight(.medium).foregroundColor(Color.appTextSecondary)
            // W-C1 — show "Max" label and accessibility hint when set limit is reached
            Button {
                guard allowAction() else { return }
                if evm.sets.count < 12 { evm.sets.append(SetInput()) }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle").themeTitle(size: 22).font(.appTitle)
                        .foregroundColor(evm.sets.count < 12 ? Color.appSuccess : Color.appTextSecondary)
                    if evm.sets.count >= 12 {
                        Text("Max")
                            .font(.appMicro).fontWeight(.medium)
                            .foregroundColor(Color.appTextSecondary)
                    }
                }
            }
            .disabled(evm.sets.count >= 12)
            .accessibilityLabel(evm.sets.count >= 12 ? "Maximum 12 séries atteint" : "Ajouter une série")
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.top, 4)
        if !isTimeBased, evm.avgWeight != nil { avgTotalRow }
        // Note de séance — repliable, auto-dépliée si non vide, sauvegardée au log
        if noteExpanded || !evm.sessionNote.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "note").font(.appCaption)
                    .foregroundColor(evm.sessionNote.isEmpty ? Color.appTextSecondary : Color.forge)
                    .padding(.top, 1) // ponytail: micro-align, hors échelle volontaire
                TextField("Note de séance…", text: controlled($evm.sessionNote), axis: .vertical)
                    .font(.appCaption)
                    .foregroundColor(evm.sessionNote.isEmpty ? Color.appTextSecondary : Color.forge)
                    .lineLimit(1...3)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(
                evm.sessionNote.isEmpty ? Color.appSurfaceInset : Color.forge.opacity(0.15), lineWidth: 1))
        } else {
            Button {
                withAnimation { noteExpanded = true }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "note").font(.appMicro)
                    Text("Ajouter une note").font(.appMicro)
                }
                .foregroundColor(Color.appTextSecondary)
            }
            .buttonStyle(.plain)
        }
        if showAdvanced {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showAdvanced = false }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.up.circle").font(.appMicro)
                    Text("Masquer").font(.appMicro)
                }
                .foregroundColor(Color.appTextSecondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        if showAdvanced { advancedFields }
        if allowsManualRest {
            RestTimerBadge(restSeconds: restSeconds ?? 120, onTap: {
                RestTimerManager.shared.start(seconds: restSeconds ?? 120, exerciseName: name)
            })
            .padding(.top, 4)
        }
        logSection
        logStatusRow
        // W-B2 — network error banner
        if let err = evm.logError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.appLabel)
                    .foregroundColor(Color.appDanger)
                Text(err)
                    .font(.appCaption).fontWeight(.medium)
                    .foregroundColor(Color.appDanger)
                Spacer()
                Button {
                    evm.logError = nil
                } label: {
                    Image(systemName: "xmark").font(.appMicro).foregroundColor(Color.appTextSecondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appDanger.opacity(0.1))
            .cornerRadius(8)
        }
    }

    @ViewBuilder private var persistenceIssueBanner: some View {
        if let issue = evm.localPersistenceIssue {
            Text(evm.cleanupPending
                 ? "Modification du log enregistrée, mais nettoyage du brouillon non confirmé. Aucune avance automatique."
                 : (issue == .rejectedContext
                    ? "Contexte modifié. Saisie conservée à l’écran, écriture locale refusée."
                    : "Enregistrement local non confirmé. Saisie conservée à l’écran."))
                .font(.appCaption)
                .foregroundColor(Color.appDanger)
                .padding(12)
        }
    }

    @ViewBuilder private var advancedFields: some View {
        let noteBinding = Binding<String>(get: { exoNote }, set: { saveExoNote($0) })
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bandage").font(.appCaption).foregroundColor(Color.appDanger)
                TextField("Zone douloureuse (optionnel)", text: controlled($evm.painZone))
                    .font(.appCaption).foregroundColor(evm.painZone.isEmpty ? Color.appTextSecondary : Color.appDanger)
            }
            HStack(spacing: 8) {
                Image(systemName: "note.text").font(.appCaption).foregroundColor(Color.appTextSecondary)
                TextField("Notes techniques (persistantes)", text: noteBinding, axis: .vertical)
                    .font(.appCaption)
                    .foregroundColor(exoNote.isEmpty ? Color.appTextSecondary : Color.appTextSecondary)
                    .lineLimit(1...3)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder private var logStatusRow: some View {
        if let status = evm.logStatus {
            HStack(spacing: 8) {
                switch status {
                case .success(let logged):
                    Image(systemName: "arrow.up.circle.fill").foregroundColor(Color.appSuccess)
                    Text("Loggé! \(logged)")
                        .font(.appLabel).fontWeight(.semibold).foregroundColor(Color.appSuccess)
                case .loading:
                    ProgressView().tint(Color.forge).scaleEffect(0.8)
                    Text("Envoi...").font(.appLabel).fontWeight(.semibold).foregroundColor(Color.forge)
                case .error(let msg):
                    Image(systemName: "exclamationmark.circle.fill").foregroundColor(Color.appDanger)
                    Text(msg).font(.appLabel).fontWeight(.semibold).foregroundColor(Color.appDanger)
                }
            }
        }
    }

    private func friendlyHistoryDate(_ iso: String?) -> String {
        guard let iso, let d = DateFormatter.isoDate.date(from: iso) else { return iso ?? "—" }
        let days = Int(Date().timeIntervalSince(d) / 86400)
        if days <= 0 { return "aujourd’hui" }
        if days == 1 { return "hier" }
        if days < 7  { return "il y a \(days) j." }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.setLocalizedDateFormatFromTemplate("d MMM")
        return fmt.string(from: d)
    }

    @ViewBuilder private var historySection: some View {
        if let history = weightData?.history, !history.isEmpty {
            // Historique en TOTAL (valeur stockée), comme les PR et l'e1RM (E point 1).
            let sparkData: [Double] = history.reversed().compactMap(\.weight).filter { $0 > 0 }
            let defaultCount = min(3, history.count)
            let visibleEntries = evm.showHistory ? history : Array(history.prefix(defaultCount))
            VStack(spacing: 4) {
                if sparkData.count >= 3 {
                    Chart {
                        ForEach(Array(sparkData.enumerated()), id: \.offset) { i, w in
                            AreaMark(x: .value("", i), y: .value("", w))
                                .foregroundStyle(LinearGradient(
                                    colors: [Color.forge.opacity(0.35), Color.forge.opacity(0.0)],
                                    startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.catmullRom)
                            LineMark(x: .value("", i), y: .value("", w))
                                .foregroundStyle(Color.forge)
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 32)
                }
                VStack(spacing: 4) {
                    ForEach(Array(visibleEntries.enumerated()), id: \.offset) { i, entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: i == 0 ? "clock.arrow.circlepath" : "circle.fill")
                                    .font(.appMicro)
                                    .foregroundColor(Color.appTextSecondary)
                                Group {
                                    if i == 0 {
                                        Text("Dernière fois · \(friendlyHistoryDate(entry.date))")
                                            .font(.appMicro).fontWeight(.semibold).foregroundColor(Color.appTextSecondary)
                                    } else {
                                        Text(friendlyHistoryDate(entry.date))
                                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                                    }
                                }
                                if let note = entry.note, !note.isEmpty {
                                    Text(note).font(.appMicro).fontWeight(.medium)
                                        .foregroundColor(note.hasPrefix("+")
                                                         ? (i == 0 ? Color.appSuccess : Color.appSuccess.opacity(0.7))
                                                         : (i == 0 ? Color.gray : Color.gray.opacity(0.7)))
                                }
                                Spacer()
                            }
                            if let sets = entry.sets, !sets.isEmpty {
                                let repParts = (entry.reps ?? "").split(separator: ",").map(String.init)
                                ForEach(Array(sets.enumerated()), id: \.offset) { j, s in
                                    let reps = repParts.indices.contains(j) ? repParts[j] : "—"
                                    HStack(spacing: 4) {
                                        Text("S\(j + 1)")
                                            .font(.appMicro).fontWeight(.bold)
                                            .foregroundColor(Color.appTextSecondary)
                                            .frame(width: 16)
                                        Text(units.format(s.weight))
                                            .font(.appMicro).fontWeight(j == 0 && i == 0 ? .semibold : .regular)
                                            .foregroundColor(i == 0 ? Color.appTextSecondary : Color.appTextSecondary)
                                        Text("×")
                                            .font(.appMicro).foregroundColor(Color.appTextSecondary)
                                        Text(reps)
                                            .font(.appMicro).foregroundColor(i == 0 ? Color.appTextSecondary : Color.appTextSecondary)
                                    }
                                    .padding(.leading, 16)
                                }
                            } else {
                                HStack(spacing: 8) {
                                    Text("·").foregroundColor(Color.appTextSecondary).font(.appMicro)
                                    Text(units.format(entry.weight ?? 0))
                                        .font(.appMicro).fontWeight(i == 0 ? .semibold : .regular)
                                        .foregroundColor(i == 0 ? Color.appTextSecondary : Color.appTextSecondary)
                                    Text(entry.reps ?? "—").font(.appMicro).foregroundColor(i == 0 ? Color.appTextSecondary : Color.appTextSecondary)
                                }
                                .padding(.leading, 16)
                            }
                        }
                    }
                }
                if history.count > defaultCount {
                    let remaining = history.count - defaultCount
                    Button(action: { evm.showHistory.toggle() }) {
                        HStack(spacing: 6) {
                            Image(systemName: evm.showHistory ? "chevron.up" : "chevron.down")
                                .font(.appMicro).fontWeight(.bold)
                            Text(evm.showHistory
                                 ? "Masquer l’historique"
                                 : "Voir \(remaining) séance\(remaining > 1 ? "s" : "") de plus")
                                .font(.appCaption).fontWeight(.semibold)
                        }
                        .foregroundColor(Color.appTextSecondary)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 12)
                        .background(Color.appSurfaceInset)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
        }
    }

    /// Undo du log (8 s) : liste (logSection) et Transition Focus (4.4c).
    private func undoLogTapped() {
        guard removeLog(undo: true) else { return }
        // Le log ne lance plus de repos (Build G) : l'undo ne touche pas au repos en cours,
        // qu'il soit manuel ou issu de l'avant-dernière série.
        undoTask?.cancel(); undoTask = nil
        withAnimation(.easeOut(duration: 0.25)) { showUndo = false }
    }

    private var logUndoButton: some View {
        Button(action: undoLogTapped) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.appBody)
                Text("Annuler le log")
                    .font(.appBody).fontWeight(.semibold)
                Spacer()
                Text("\(undoCountdown)s")
                    .font(.appCaption).fontWeight(.medium)
                    .foregroundColor(Color.appTextSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(Color.forge.opacity(0.14))
            .foregroundColor(Color.forge)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    @ViewBuilder private var logSection: some View {
        VStack(spacing: 8) {
            if showUndo {
                logUndoButton
            } else if !isNonLoggable {
                VStack(spacing: 4) {
                    holdToLogButton
                    if let reason = evm.logBlockedReason() {
                        Text(reason)
                            .font(.appCaption)
                            .foregroundColor(Color.appTextSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: evm.canLog)
                    }
                }
            }
            if evm.isEditing {
                Button(action: { guard allowAction() else { return }; evm.cancelEdit() }) {
                    Text("Annuler")
                        .font(.appCaption).fontWeight(.medium).foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var holdToLogButton: some View {
        HoldToLogButton(
            label: evm.isEditing ? "Mettre à jour l’exercice" : "Logger l’exercice",
            icon: evm.isEditing ? "arrow.triangle.2.circlepath.circle.fill"
                : (hasSetLevelAction ? "tray.and.arrow.down" : "checkmark.circle.fill"),
            isEnabled: evm.canLog,
            logFlash: logFlash,
            isSecondary: hasSetLevelAction
        ) {
            guard evm.canLog else { return }
            doLog()
            if !requiresAcceptance { flashAcceptedLog() }
        }
    }

    @ViewBuilder private var plateCalculatorSheetView: some View {
        PlateCalculatorSheet(
            initialTotal: plateCalculatorInitialTotal,
            onApply: { perSide in
                guard allowAction() else { return }
                let perSideStr = String(format: "%.4g", perSide)
                for i in evm.sets.indices { evm.sets[i].weight = perSideStr }
            }
        )
        .presentationDetents([.medium, .large])
    }

    /// Total weight in display units, computed from current set entries or fallback to last known weight.
    private var plateCalculatorInitialTotal: Double {
        let units = UnitSettings.shared
        // Use average of non-empty weight fields if available
        if let avg = evm.avgWeight, avg > 0 {
            let totalLbs = evm.totalWeight(for: units.toStorage(avg))
            return units.display(totalLbs)
        }
        // Fallback: last logged total weight
        if evm.currentWeight > 0 {
            return units.display(evm.currentWeight)
        }
        return 0
    }
}

// MARK: - Endurance Timer

private enum EnduranceTimerState {
    case idle, countdown(Int), running, warning(Int), finished, paused
}

enum Side: String { case left, right }

struct EnduranceTimerSection: View {
    let sets: [SetInput]
    let exerciseName: String
    let isUnilateral: Bool
    let onSetCompleted: (Int, Side, Int) -> Void   // (setIndex, side, durationSec)
    var preparation: ExerciseEditorPreparationController? = nil
    var deliverPreparedCompletion: ((Int, Side, Int) -> Bool)? = nil
    @StateObject private var editor = ExercisePrivateEditor()
    @State private var completionDelivered = false

    private var mayEdit: Bool { preparation?.gate.allowsOrdinaryMutation ?? true }
    private func registerTimer() {
        let id = sets.indices.contains(currentSetIdx) ? sets[currentSetIdx].id.uuidString : "missing"
        editor.mount(preparation, identity: "endurance.\(currentSetIdx).\(id).\(currentSide.rawValue)")
    }
    private func transition(_ state: EnduranceTimerState) {
        timerState = state
        registerTimer()
        editor.changed()
        switch state {
        case .idle: preparation?.inspectEnduranceIdle()
        case .countdown: preparation?.enduranceTransition(.countdown)
        case .running: preparation?.enduranceTransition(.running)
        case .warning: preparation?.enduranceTransition(.warning)
        case .paused: preparation?.enduranceTransition(.paused)
        case .finished:
            preparation?.enduranceTransition(completionDelivered ? .completionDelivered : .completionUndelivered)
        }
    }

    private func deliverCompletion(_ duration: Int) -> Bool {
        guard mayEdit else {
            preparation?.enduranceTransition(.completionUndelivered)
            return false
        }
        let delivered: Bool
        if preparation != nil {
            delivered = deliverPreparedCompletion?(currentSetIdx, currentSide, duration) == true
        } else {
            onSetCompleted(currentSetIdx, currentSide, duration)
            delivered = true
        }
        completionDelivered = delivered
        preparation?.enduranceTransition(delivered ? .completionDelivered : .completionUndelivered)
        return delivered
    }

    @State private var timerState: EnduranceTimerState = .idle
    @State private var currentSetIdx: Int = 0
    @State private var currentSide: Side = .left
    @State private var targetDur: Int = 60
    @State private var remaining: Int = 60
    @State private var timerTask: Task<Void, Never>? = nil
    @State private var beepPlayer: AVAudioPlayer? = nil
    @State private var flashGreen: Bool = false

    private let presets = [20, 30, 45, 60, 90, 120, 180]
    private var totalSets: Int { max(1, sets.count) }
    private var isLastSet: Bool {
        currentSetIdx >= totalSets - 1 && (!isUnilateral || currentSide == .right)
    }
    private var filledDots: Int {
        if case .finished = timerState {
            if isUnilateral && currentSide == .left { return currentSetIdx }
            return currentSetIdx + 1
        }
        return currentSetIdx
    }
    private var nextSetLabel: String {
        if !isUnilateral { return "Set \(currentSetIdx + 2)" }
        if currentSide == .left { return "Set \(currentSetIdx + 1) · Droite" }
        return "Set \(currentSetIdx + 2) · Gauche"
    }
    private var finishedSubText: String {
        if isLastSet { return "Tous les sets complétés ✓" }
        if !isUnilateral { return "Set \(currentSetIdx + 1) complété" }
        if currentSide == .left { return "Côté gauche fait" }
        return "Set \(currentSetIdx + 1) terminé ✓"
    }

    var body: some View {
        VStack(spacing: 16) {
            if case .idle = timerState { presetBar }
            setHeader
            mainDisplay
            controls
        }
        .padding(.vertical, 4)
        .onAppear {
            registerTimer()
            restoreOrSync()
            if case .idle = timerState { preparation?.inspectEnduranceIdle() }
        }
        .onDisappear { timerTask?.cancel(); timerTask = nil; editor.unmount() }
    }

    // MARK: Sub-views

    private var presetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { s in
                    Button {
                        guard mayEdit else { return }
                        targetDur = s; remaining = s
                        editor.changed()
                    } label: {
                        Text(fmt(s))
                            .font(.appCaption).fontWeight(.semibold)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(targetDur == s ? Color.forge.opacity(0.28) : Color.forge.opacity(0.10))
                            .foregroundColor(Color.forge)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var setHeader: some View {
        let sideSuffix = isUnilateral ? " · \(currentSide == .left ? "GAUCHE" : "DROITE")" : ""
        return HStack {
            Text("SET \(currentSetIdx + 1) / \(totalSets)\(sideSuffix)")
                .font(.appMicro).fontWeight(.bold).tracking(1.5).foregroundColor(Color.appTextSecondary)
            if isUnilateral {
                HStack(spacing: 4) { sideChip(.left); sideChip(.right) }
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach(0..<totalSets, id: \.self) { i in
                    Circle()
                        .fill(i < filledDots ? Color.appSuccess : Color.appOnSurface.opacity(0.12))
                        .frame(width: 6, height: 6)
                }
            }
        }
    }

    private func sideChip(_ s: Side) -> some View {
        let isFinished: Bool = {
            if case .finished = timerState { return true }
            return false
        }()
        let leftDone  = currentSide == .right || (currentSide == .left && isFinished)
        let rightDone = currentSide == .right && isFinished
        let isDone = (s == .left ? leftDone : rightDone)
        let isCurrent = (s == currentSide && !isDone)
        let bg: Color = isDone
            ? Color.appSuccess.opacity(0.28)
            : (isCurrent ? Color.forge.opacity(0.28) : Color.appOnSurface.opacity(0.08))
        let fg: Color = isDone
            ? Color.appSuccess
            : (isCurrent ? Color.forge : Color.gray.opacity(0.5))
        let letter = s == .left ? "G" : "D"
        return ZStack {
            // ponytail: micro-checkbox 20×20, échelle non-card, exception 8/14 volontaire
            RoundedRectangle(cornerRadius: 5).fill(bg)
            if isDone {
                Image(systemName: "checkmark").font(.appMicro).foregroundColor(fg)
            } else {
                Text(letter).font(.appCaption).foregroundColor(fg)
            }
        }
        .frame(width: 20, height: 20)
    }

    @ViewBuilder private var mainDisplay: some View {
        switch timerState {
        case .idle:
            VStack(spacing: 8) {
                Text(fmt(targetDur))
                    .themeTitle(size: 42).font(.appHero)
                    .foregroundColor(Color.appOnSurface)
                Text("durée cible")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
            }
            .frame(height: 110)

        case .countdown(let n):
            Text("\(n)")
                .font(.appDisplay)
                .foregroundColor(.appTextPrimary)
                .contentTransition(.numericText())
                .frame(height: 110)

        case .running:
            arcTimer(color: Color.forge)

        case .warning(let n):
            Text("\(n)")
                .font(.appDisplay)
                .foregroundColor(n <= 3 ? Color.appDanger : Color.forge)
                .contentTransition(.numericText())
                .frame(height: 110)

        case .finished:
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .themeTitle(size: 42).font(.appHero).foregroundColor(Color.appSuccess)
                Text(fmt(targetDur))
                    .font(.appHeadline).fontWeight(.black).foregroundColor(.appTextPrimary)
                Text(finishedSubText)
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
            }
            .frame(height: 110)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.appSuccess.opacity(flashGreen ? 0.7 : 0), lineWidth: 2)
                    .animation(.easeOut(duration: 0.9), value: flashGreen)
            )

        case .paused:
            arcTimer(color: Color.appOnSurface.opacity(0.35))
        }
    }

    private func arcTimer(color: Color) -> some View {
        let progress = targetDur > 0 ? Double(remaining) / Double(targetDur) : 1.0
        return ZStack {
            Circle().stroke(color.opacity(0.12), lineWidth: 8)
            Circle().trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.9), value: remaining)
            VStack(spacing: 4) {
                Text(fmt(remaining))
                    .themeTitle(size: 42).font(.appHero)
                    .foregroundColor(color == Color.forge ? Color.appTextPrimary : Color.appTextSecondary)
                    .contentTransition(.numericText())
                if case .paused = timerState {
                    Text("en pause").font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .frame(width: 130, height: 130)
    }

    @ViewBuilder private var controls: some View {
        switch timerState {
        case .idle:
            Button { startCountdown() } label: {
                Label("Démarrer", systemImage: "play.fill")
                    .font(.appLabel).fontWeight(.semibold)
                    .foregroundColor(.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 12)
                    .background(Color.forge).cornerRadius(8)
            }
            .buttonStyle(SpringButtonStyle())

        case .countdown:
            EmptyView()

        case .running, .warning:
            HStack(spacing: 16) {
                iconBtn("pause.fill", fg: .white, bg: Color.appSurfaceInset) { pauseTimer() }
                iconBtn("stop.fill",  fg: Color.appDanger.opacity(0.8), bg: Color.appDanger.opacity(0.1)) { stopTimer() }
            }

        case .paused:
            HStack(spacing: 12) {
                Button { resumeTimer() } label: {
                    Label("Reprendre", systemImage: "play.fill")
                        .font(.appLabel).fontWeight(.semibold).foregroundColor(.onAccent)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(Color.forge).cornerRadius(8)
                }
                .buttonStyle(SpringButtonStyle())
                iconBtn("stop.fill", fg: Color.appDanger, bg: Color.appDanger.opacity(0.1)) { stopTimer() }
            }

        case .finished:
            if !isLastSet {
                Button { nextSet() } label: {
                    Label(nextSetLabel, systemImage: "arrow.right.circle.fill")
                        .font(.appLabel).fontWeight(.semibold).foregroundColor(.onSuccess)
                        .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 12)
                        .background(Color.appSuccess).cornerRadius(8)
                }
                .buttonStyle(SpringButtonStyle())
            } else {
                Text("Tous les sets terminés — logger ci-dessous")
                    .font(.appCaption).foregroundColor(Color.appSuccess)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }
        }
    }

    private func iconBtn(_ icon: String, fg: Color, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.appHeadline)
                .foregroundColor(fg)
                .frame(width: 52, height: 52).background(bg).clipShape(Circle())
        }
        .buttonStyle(SpringButtonStyle())
    }

    // MARK: Timer logic

    // UserDefaults keys scoped per exercise
    private var udStart:           String { "et_start_\(exerciseName)" }
    private var udTarget:          String { "et_target_\(exerciseName)" }
    private var udSetIdx:          String { "et_setIdx_\(exerciseName)" }
    private var udSide:            String { "et_side_\(exerciseName)" }
    private var udPausedRemaining: String { "et_paused_\(exerciseName)" }
    private var udLastDur:         String { "et_lastdur_\(exerciseName)" }
    private var notifId:           String { "et_notif_\(exerciseName)" }

    private func syncTarget() {
        guard currentSetIdx < sets.count else { return }
        let prescribed = sets[currentSetIdx].duration
        if prescribed > 0 {
            targetDur = prescribed
        } else {
            // Fall back to last completed duration for this exercise, then preset default
            let saved = UserDefaults.standard.integer(forKey: udLastDur)
            targetDur = saved > 0 ? saved : 60
        }
        remaining = targetDur
    }

    private func saveRunningState() {
        let ud = UserDefaults.standard
        ud.set(Date(), forKey: udStart)
        ud.set(targetDur, forKey: udTarget)
        ud.set(currentSetIdx, forKey: udSetIdx)
        ud.set(currentSide.rawValue, forKey: udSide)
        ud.removeObject(forKey: udPausedRemaining)
    }

    private func savePausedState() {
        let ud = UserDefaults.standard
        ud.set(remaining, forKey: udPausedRemaining)
        ud.set(targetDur, forKey: udTarget)
        ud.set(currentSetIdx, forKey: udSetIdx)
        ud.set(currentSide.rawValue, forKey: udSide)
        ud.removeObject(forKey: udStart)
    }

    private func clearTimerState() {
        let ud = UserDefaults.standard
        [udStart, udTarget, udSetIdx, udSide, udPausedRemaining].forEach { ud.removeObject(forKey: $0) }
    }

    private func scheduleNotification(in seconds: Int) {
        let content = UNMutableNotificationContent()
        content.title = exerciseName
        content.body  = "Timer terminé — \(fmt(targetDur)) ✓"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(1, seconds)), repeats: false)
        let req = UNNotificationRequest(identifier: notifId, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func cancelNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notifId])
    }

    private func restoreOrSync() {
        guard mayEdit else {
            preparation?.enduranceTransition(.completionUndelivered)
            return
        }
        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: udSide), let s = Side(rawValue: raw) {
            currentSide = s
        }
        // Paused state takes priority (remaining is explicit)
        let pausedRem = ud.integer(forKey: udPausedRemaining)
        if pausedRem > 0 {
            currentSetIdx = ud.integer(forKey: udSetIdx)
            targetDur     = ud.integer(forKey: udTarget)
            remaining     = pausedRem
            transition(.paused)
            return
        }
        // Running state: compute elapsed since start
        guard let startDate = ud.object(forKey: udStart) as? Date else {
            syncTarget(); return
        }
        let savedTarget = ud.integer(forKey: udTarget)
        guard savedTarget > 0 else { syncTarget(); return }
        currentSetIdx = ud.integer(forKey: udSetIdx)
        targetDur = savedTarget
        let elapsed = Int(Date().timeIntervalSince(startDate))
        let rem = savedTarget - elapsed
        if rem > 0 {
            remaining  = rem
            transition(.running)
            timerTask  = Task { @MainActor in await runLoop() }
        } else {
            // Finished while in background — notification already fired
            remaining = 0
            // A denied/unavailable receiver must not erase the timer recovery.
            if preparation != nil {
                guard deliverCompletion(savedTarget) else { transition(.finished); return }
            }
            clearTimerState()
            if preparation == nil { _ = deliverCompletion(savedTarget) }
            transition(.finished)
            withAnimation { flashGreen = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { withAnimation { flashGreen = false } }
        }
    }

    private func startCountdown() {
        guard mayEdit else { return }
        completionDelivered = false
        if preparation != nil { transition(.countdown(3)) }
        triggerImpact(style: .light)
        saveRunningState()
        scheduleNotification(in: targetDur + 3)   // +3 for countdown
        timerTask = Task { @MainActor in
            for i in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled, mayEdit else { return }
                transition(.countdown(i))
                beepPlayer = makeBeep(hz: 800, duration: 0.1)
                beepPlayer?.play()
                triggerImpact(style: .light)
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
            guard !Task.isCancelled, mayEdit else { return }
            remaining  = targetDur
            transition(.running)
            await runLoop()
        }
    }

    private func runLoop() async {
        while remaining > 0 {
            guard !Task.isCancelled, mayEdit else { return }
            do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            guard !Task.isCancelled, mayEdit else { return }
            // Sons AVANT décrément — inclut remaining=1 (manquant avec l'ordre inverse)
            if remaining <= 5 {
                beepPlayer = makeBeep(hz: 1000, duration: 0.08)
                beepPlayer?.play()
                triggerImpact(style: .medium)
            }
            remaining -= 1
            if remaining > 0 && remaining <= 5 {
                transition(.warning(remaining))
            } else if remaining > 5 {
                transition(.running)
            }
        }
        finish()
    }

    private func finish() {
        guard mayEdit else { return }
        beepPlayer = makeBeep(hz: 1200, duration: 0.35)
        beepPlayer?.play()
        triggerNotificationFeedback(.success)
        withAnimation { flashGreen = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { withAnimation { flashGreen = false } }
        if preparation != nil {
            guard deliverCompletion(targetDur) else { transition(.finished); return }
        }
        clearTimerState()
        cancelNotification()
        UserDefaults.standard.set(targetDur, forKey: udLastDur)
        if preparation == nil { _ = deliverCompletion(targetDur) }
        transition(.finished)
    }

    private func pauseTimer() {
        guard mayEdit else { return }
        timerTask?.cancel(); timerTask = nil
        triggerImpact(style: .light)
        cancelNotification()
        savePausedState()
        transition(.paused)
    }

    private func resumeTimer() {
        guard mayEdit else { return }
        triggerImpact(style: .light)
        transition(.running)
        saveRunningState()
        scheduleNotification(in: remaining)
        timerTask = Task { @MainActor in await runLoop() }
    }

    private func stopTimer() {
        guard mayEdit else { return }
        timerTask?.cancel(); timerTask = nil
        triggerImpact(style: .medium)
        cancelNotification()
        clearTimerState()
        preparation?.enduranceTransition(.explicitlyStopped)
        remaining  = targetDur
        transition(.idle)
    }

    private func nextSet() {
        guard mayEdit, preparation == nil || completionDelivered else { return }
        if isUnilateral && currentSide == .left {
            currentSide = .right
            syncTarget()
            transition(.idle)
            triggerImpact(style: .light)
        } else {
            currentSetIdx += 1
            currentSide = .left
            syncTarget()
            transition(.idle)
            triggerImpact(style: .light)
        }
    }

    private func fmt(_ secs: Int) -> String {
        guard secs >= 60 else { return "\(secs)s" }
        let m = secs / 60; let s = secs % 60
        return s > 0 ? "\(m):\(String(format: "%02d", s))" : "\(m):00"
    }
}

// The card owns its editors; only this presentation observes rest transitions.
struct ExerciseRestCountdown: View {
    let name: String
    @ObservedObject var timer: RestTimerManager

    var body: some View {
        if timer.isRunning, timer.exerciseName == name {
            TimelineView(.periodic(from: timer.startDate ?? .now, by: 1)) { ctx in
                let elapsed = max(0, ctx.date.timeIntervalSince(timer.startDate ?? .now))
                let remaining = max(0, timer.totalSeconds - Int(elapsed))
                HStack(spacing: 4) {
                    Image(systemName: "timer").font(.appMicro).foregroundColor(Color.appTextSecondary)
                    Text(ExerciseCalculator.formatDuration(remaining))
                        .font(.appCaption).fontWeight(.bold).foregroundColor(Color.appTextSecondary)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.gray.opacity(0.1)).clipShape(Capsule())
            }
        }
    }
}


/// Texte « à battre » de la surcharge progressive (E point 4). Pur, testable.
/// Seuils RÉELS : reps → dernière + 1 (dépassement strict) ; volume → strictement supérieur à la
/// dernière (« plus de »). Le volume porte toujours la mention « de volume » (ce n'est pas une charge).
enum OverloadMessage {
    static func text(targetReps: Int?, currentReps: Int, targetVolume: Double?, currentVolume: Double,
                     reached: Bool, unit: String) -> String {
        func vol(_ v: Double) -> String { "\(grouped(Int(v.rounded()))) \(unit) de volume" }
        func reps(_ n: Int) -> String { "\(n) rep\(n > 1 ? "s" : "")" }
        if reached {
            var ref: [String] = []
            if let t = targetReps { ref.append(reps(t)) }
            if let t = targetVolume { ref.append(vol(t)) }
            return ref.isEmpty ? "Dernière fois battue" : "Dernière fois battue : " + ref.joined(separator: " · ")
        }
        var beat: [String] = [], missing: [String] = []
        if let t = targetReps {
            beat.append(reps(t + 1))
            missing.append(reps(max(1, t + 1 - currentReps)))
        }
        if let t = targetVolume {
            beat.append("plus de " + vol(t))
            // Entier minimal qui dépasse strictement : floor(écart) + 1.
            missing.append("au moins " + vol(Double(Int(max(0, t - currentVolume).rounded(.down)) + 1)))
        }
        guard !beat.isEmpty else { return "" }
        return "À battre : " + beat.joined(separator: " ou ") + " · il manque " + missing.joined(separator: " ou ")
    }

    /// 2480 → « 2 480 » (formateur existant de l'app).
    static func grouped(_ n: Int) -> String {
        NumberFormatter.spaceGrouped.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
