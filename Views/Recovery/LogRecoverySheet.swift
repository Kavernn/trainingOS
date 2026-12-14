import SwiftUI

struct LogRecoverySheet: View {
    var prefillEntry: RecoveryEntry? = nil
    /// Journal (lot 7) : jour à modifier (yyyy-MM-dd). La feuille relit ce jour : ligne existante →
    /// préremplie ; absente → feuille vide à cette date. Relecture impossible → « Logger » désactivé
    /// (jamais d'écriture sur une ligne qu'on n'a pas pu lire).
    var date: String? = nil
    var onSaved: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var hk = HealthKitService.shared

    @State private var selectedDate = Date()
    @State private var sleepHoursStr = ""
    @State private var sleepQuality: Double = 0
    @State private var restingHrStr = ""
    @State private var hrvStr = ""
    @State private var stepsStr = ""
    @State private var activeEnergyStr = ""
    @State private var hrMorningStr = ""
    @State private var hrPostWorkoutStr = ""
    @State private var hrEveningStr = ""
    @State private var soreness: Double = 0
    @State private var fatigue: Double = 0
    @State private var energyPre: Double = 0
    @State private var bedtime = Date()
    @State private var wakeTime = Date()
    @State private var hasBedtime = false
    @State private var hasWakeTime = false
    @State private var notes = ""
    @State private var isSaving = false
    @State private var isLoadingHK = false
    @State private var apiError: String? = nil
    @State private var showFullMode = false
    @AppStorage("recoveryLogPrefersFull") private var prefersFull = false
    @AppStorage("recoveryLogFullUseCount") private var fullUseCount = 0
    @State private var initialSnapshot: RecoverySnapshot? = nil
    /// Valeur affichée de chaque champ HealthKit au pré-remplissage (entrée existante ou
    /// HealthKit, asynchrone). Sert à n'envoyer que ce que l'utilisateur a modifié.
    @State private var hkBaseline: [String: String] = [:]
    /// Champs remplis par « Remplir depuis Apple Santé » : envoyés par « Logger », non déclarés manuels.
    @State private var hkFilled: Set<String> = []
    @State private var confirmDiscard = false
    @State private var loadedEntry: RecoveryEntry? = nil
    @State private var dayLoadFailed = false

    private var isEditing: Bool { (loadedEntry ?? prefillEntry) != nil }

    /// Ligne du jour `date` dans le journal relu (nil = aucune ligne ce jour-là).
    static func entry(for date: String, in log: [RecoveryEntry]) -> RecoveryEntry? {
        log.first { $0.date == date }
    }

    /// yyyy-MM-dd → date locale (nil si illisible).
    static func day(_ iso: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: iso)
    }

    private var currentSnapshot: RecoverySnapshot {
        RecoverySnapshot(
            selectedDate: selectedDate,
            sleepHoursStr: sleepHoursStr, sleepQuality: sleepQuality,
            restingHrStr: restingHrStr, hrvStr: hrvStr,
            stepsStr: stepsStr, activeEnergyStr: activeEnergyStr,
            hrMorningStr: hrMorningStr, hrPostWorkoutStr: hrPostWorkoutStr,
            hrEveningStr: hrEveningStr,
            soreness: soreness, fatigue: fatigue, energyPre: energyPre,
            hasBedtime: hasBedtime, hasWakeTime: hasWakeTime,
            bedtime: bedtime, wakeTime: wakeTime,
            notes: notes
        )
    }

    private var isDirty: Bool {
        guard let snap = initialSnapshot else { return false }
        return selectedDate      != snap.selectedDate      ||
               sleepHoursStr     != snap.sleepHoursStr     ||
               sleepQuality      != snap.sleepQuality      ||
               restingHrStr      != snap.restingHrStr      ||
               hrvStr            != snap.hrvStr            ||
               stepsStr          != snap.stepsStr          ||
               activeEnergyStr   != snap.activeEnergyStr   ||
               hrMorningStr      != snap.hrMorningStr      ||
               hrPostWorkoutStr  != snap.hrPostWorkoutStr  ||
               hrEveningStr      != snap.hrEveningStr      ||
               soreness          != snap.soreness          ||
               fatigue           != snap.fatigue           ||
               energyPre         != snap.energyPre         ||
               hasBedtime        != snap.hasBedtime        ||
               hasWakeTime       != snap.hasWakeTime       ||
               (hasBedtime  && bedtime  != snap.bedtime)   ||
               (hasWakeTime && wakeTime != snap.wakeTime)  ||
               notes             != snap.notes
    }

    /// Valeurs affichées des champs HealthKit (clés = colonnes serveur).
    private var hkFieldValues: [String: String] {
        ["sleep_hours": sleepHoursStr, "resting_hr": restingHrStr, "hrv": hrvStr,
         "steps": stepsStr, "active_energy": activeEnergyStr,
         "hr_morning": hrMorningStr, "hr_post_workout": hrPostWorkoutStr, "hr_evening": hrEveningStr,
         "bedtime": hasBedtime ? timeFmt.string(from: bedtime) : "",
         "wake_time": hasWakeTime ? timeFmt.string(from: wakeTime) : ""]
    }

    /// Champs HealthKit modifiés par rapport au pré-remplissage (vides exclus : rien à saisir).
    static func editedHKFields(current: [String: String], baseline: [String: String]) -> Set<String> {
        Set(current.filter { !$0.value.isEmpty && $0.value != (baseline[$0.key] ?? "") }.keys)
    }

    /// Champs HealthKit envoyés par « Logger » : modifiés (déclarés manuels) + remplis depuis
    /// Apple Santé (envoyés pour mettre la ligne à jour, sans protection : la synchro garde la main).
    static func hkFieldsToSend(current: [String: String], baseline: [String: String],
                               filledFromHK: Set<String>) -> (send: Set<String>, manual: Set<String>) {
        let manual = editedHKFields(current: current, baseline: baseline)
        let filled = filledFromHK.filter { !(current[$0] ?? "").isEmpty }
        return (manual.union(filled), manual)
    }

    private var dateStr: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: selectedDate)
    }

    private let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {

                        // Date picker — toujours visible
                        DatePicker("Date", selection: $selectedDate, in: ...Date(), displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .colorScheme(.dark)
                            .padding(14).background(Color.appCard).cornerRadius(12)

                        // HealthKit auto-fill — toujours visible
                        #if !targetEnvironment(macCatalyst)
                        Button(action: fillFromHealthKit) {
                            HStack(spacing: 8) {
                                if isLoadingHK {
                                    ProgressView().tint(.onAccent).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "heart.text.square.fill")
                                        .font(.appBody)
                                }
                                Text(isLoadingHK ? "Lecture Health..." : "Remplir depuis Apple Santé")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundColor(.appTextPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.statusRed.opacity(0.85))
                            .cornerRadius(12)
                        }
                        .disabled(isLoadingHK)
                        .buttonStyle(SpringButtonStyle())
                        #endif

                        if showFullMode {
                            // ── MODE COMPLET ─────────────────────────────

                            // Activité — pas en tête, prioritaire visuellement
                            VStack(alignment: .leading, spacing: 8) {
                                Text("ACTIVITÉ QUOTIDIENNE").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                RecoveryField(label: "PAS", placeholder: "8500", text: $stepsStr, keyboardType: .numberPad)
                            }
                            .padding(14).background(Color.appCard).cornerRadius(12)
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            // Sommeil complet + bedtime/wakeTime
                            VStack(alignment: .leading, spacing: 8) {
                                Text("SOMMEIL").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                HStack(spacing: 12) {
                                    RecoveryField(label: "DURÉE (h)", placeholder: "7.5", text: $sleepHoursStr)
                                    RecoveryField(label: "FC REPOS (bpm)", placeholder: "58", text: $restingHrStr)
                                }
                                Divider().background(Color.appSeparator)
                                // Bedtime
                                HStack {
                                    Toggle(isOn: $hasBedtime) {
                                        Text("HEURE COUCHER").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                    }
                                    .toggleStyle(.switch)
                                    .tint(Color.appToggle)
                                }
                                if hasBedtime {
                                    DatePicker("", selection: $bedtime, displayedComponents: .hourAndMinute)
                                        .datePickerStyle(.compact)
                                        .labelsHidden()
                                }
                                // Wake time
                                HStack {
                                    Toggle(isOn: $hasWakeTime) {
                                        Text("HEURE RÉVEIL").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                    }
                                    .toggleStyle(.switch)
                                    .tint(Color.appToggle)
                                }
                                if hasWakeTime {
                                    DatePicker("", selection: $wakeTime, displayedComponents: .hourAndMinute)
                                        .datePickerStyle(.compact)
                                        .labelsHidden()
                                }
                            }
                            .padding(14).background(Color.appCard).cornerRadius(12)
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            // Check-in subjectif — composant partagé (4 sliders 0-10)
                            MorningCheckInBlock(sleepQuality: $sleepQuality,
                                                fatigue: $fatigue,
                                                soreness: $soreness,
                                                energyPre: $energyPre)
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            // HRV & dépense
                            VStack(alignment: .leading, spacing: 8) {
                                Text("HRV & DÉPENSE").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        RecoveryField(label: "HRV (ms)", placeholder: "45", text: $hrvStr)
                                        if let hrv = Double(hrvStr.replacingOccurrences(of: ",", with: ".")),
                                           !hrvStr.isEmpty, (hrv < 20 || hrv > 200) {
                                            Text("Valeur inhabituelle (20–200 ms)")
                                                .font(.appMicro.weight(.semibold))
                                                .foregroundColor(Color.forge)
                                        }
                                    }
                                    Spacer().frame(maxWidth: .infinity)
                                }
                                HStack(spacing: 12) {
                                    RecoveryField(label: "ÉNERGIE ACTIVE (kcal)", placeholder: "350", text: $activeEnergyStr, keyboardType: .numberPad)
                                    Spacer().frame(maxWidth: .infinity)
                                }
                            }
                            .padding(14).background(Color.appCard).cornerRadius(12)
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            // Fréquence cardiaque
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: "heart.fill").font(.system(size: 10)).foregroundColor(.statusRed)
                                    Text("FRÉQUENCE CARDIAQUE (bpm)").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                }
                                HStack(spacing: 12) {
                                    RecoveryField(label: "MATIN (06-09h)", placeholder: "62", text: $hrMorningStr, keyboardType: .numberPad)
                                    RecoveryField(label: "POST SÉANCE (+30min)", placeholder: "88", text: $hrPostWorkoutStr, keyboardType: .numberPad)
                                }
                                HStack(spacing: 12) {
                                    RecoveryField(label: "SOIR (21-23h)", placeholder: "58", text: $hrEveningStr, keyboardType: .numberPad)
                                    Spacer().frame(maxWidth: .infinity)
                                }
                            }
                            .padding(14).background(Color.appCard).cornerRadius(12)
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            // Notes
                            VStack(alignment: .leading, spacing: 6) {
                                Text("NOTES").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                TextField("Comment tu te sens...", text: $notes, axis: .vertical)
                                    .lineLimit(3, reservesSpace: true)
                                    .foregroundColor(.appTextPrimary)
                                    .padding(12)
                                    .background(Color.appSurfaceInset)
                                    .cornerRadius(10)
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))

                        } else {
                            // ── MODE RAPIDE ───────────────────────────────

                            // Sommeil (durée seule — qualité est dans le check-in)
                            VStack(alignment: .leading, spacing: 10) {
                                Text("SOMMEIL").font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                                RecoveryField(label: "DURÉE (h)", placeholder: "7.5", text: $sleepHoursStr)
                            }
                            .padding(14).background(Color.appCard).cornerRadius(12)

                            // Check-in subjectif — composant partagé (4 sliders 0-10)
                            MorningCheckInBlock(sleepQuality: $sleepQuality,
                                                fatigue: $fatigue,
                                                soreness: $soreness,
                                                energyPre: $energyPre)
                        }

                        // Bouton Logger — toujours visible
                        PrimaryButton(title: "Logger", isLoading: isSaving, action: save)
                            .disabled(dayLoadFailed)

                        // Lien mode complet — seulement en mode rapide
                        if !showFullMode {
                            Button {
                                withAnimation(.easeInOut(duration: 0.3)) { showFullMode = true }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 12))
                                    Text("Plus de détails")
                                        .font(.appLabel)
                                }
                                .foregroundColor(Color.appTextSecondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 8)
                    }
                    .padding(20)
                    .animation(.easeInOut(duration: 0.3), value: showFullMode)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .themeNavigationTitle(isEditing ? "Modifier la récupération" : "Récupération du jour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(Color.forge)
                }
            }
            .alert("Erreur", isPresented: Binding(get: { apiError != nil }, set: { if !$0 { apiError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(apiError ?? "") }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Abandonner la saisie ?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer", role: .cancel) {}
            } message: {
                Text("Les valeurs saisies seront perdues.")
            }
            .task {
                guard initialSnapshot == nil else { return }
                if let date {
                    await loadDay(date)
                } else {
                    prefill(prefillEntry)
                }
                initialSnapshot = currentSnapshot
                hkBaseline = hkFieldValues
            }
        }
    }

    private func loadDay(_ date: String) async {
        if let d = Self.day(date) { selectedDate = d }
        do {
            loadedEntry = Self.entry(for: date, in: try await APIService.shared.fetchRecoveryData(forceRefresh: true))
        } catch {
            dayLoadFailed = true
            apiError = "Impossible de relire ce jour — réessaie"
            return
        }
        if let e = loadedEntry { prefill(e) } else { showFullMode = true }   // jour sans ligne : feuille vide
    }

    private func prefill(_ entry: RecoveryEntry?) {
        if let e = entry {
            showFullMode = true
            if let h   = e.sleepHours    { sleepHoursStr    = String(format: "%.1f", h) }
            if let q   = e.sleepQuality  { sleepQuality     = q }
            if let hr  = e.restingHr     { restingHrStr     = String(format: "%.0f", hr) }
            if let v   = e.hrv           { hrvStr           = String(format: "%.0f", v) }
            if let s   = e.steps         { stepsStr         = "\(s)" }
            if let ae  = e.activeEnergy  { activeEnergyStr  = String(format: "%.0f", ae) }
            if let hrm = e.hrMorning     { hrMorningStr     = String(format: "%.0f", hrm) }
            if let hrp = e.hrPostWorkout { hrPostWorkoutStr = String(format: "%.0f", hrp) }
            if let hre = e.hrEvening     { hrEveningStr     = String(format: "%.0f", hre) }
            if let so  = e.soreness      { soreness   = so }
            if let fa  = e.fatigue       { fatigue    = fa }
            if let ep  = e.energyPre     { energyPre  = ep }
            notes = e.notes ?? ""
            if let bt = e.bedtime,
               let d = timeFmt.date(from: bt) { bedtime = d; hasBedtime = true }
            if let wt = e.wakeTime,
               let d = timeFmt.date(from: wt) { wakeTime = d; hasWakeTime = true }
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            if let d = e.date, let parsed = f.date(from: d) { selectedDate = parsed }
            // HK fallback: fill missing sleep window (manual values already set above take priority)
            if !hasBedtime || !hasWakeTime {
                let date = selectedDate
                Task {
                    let authorized = await hk.requestAuthorization()
                    guard authorized else { return }
                    if let win = await hk.fetchSleepWindow(for: date) {
                        if !hasBedtime { bedtime = win.bedtime; hasBedtime = true }
                        if !hasWakeTime { wakeTime = win.wakeTime; hasWakeTime = true }
                        hkBaseline["bedtime"] = timeFmt.string(from: bedtime)
                        hkBaseline["wake_time"] = timeFmt.string(from: wakeTime)
                    }
                }
            }
        } else {
            showFullMode = prefersFull
            fillFromHealthKit()
        }
    }

    private func fillFromHealthKit() {
        isLoadingHK = true
        let date = selectedDate
        Task {
            let authorized = await hk.requestAuthorization()
            guard authorized else { isLoadingHK = false; return }
            let snap = await hk.fetchRecoverySnapshot(for: date)
            if let s  = snap.sleepHours    { sleepHoursStr    = String(format: "%.1f", s) }
            if let h  = snap.restingHr     { restingHrStr     = String(format: "%.0f", h) }
            if let v  = snap.hrv           { hrvStr           = String(format: "%.0f", v) }
            if let st = snap.steps         { stepsStr         = "\(st)" }
            if let a  = snap.activeEnergy  { activeEnergyStr  = String(format: "%.0f", a) }
            if let m  = snap.hrMorning     { hrMorningStr     = String(format: "%.0f", m) }
            if let pw = snap.hrPostWorkout { hrPostWorkoutStr = String(format: "%.0f", pw) }
            if let e  = snap.hrEvening     { hrEveningStr     = String(format: "%.0f", e) }
            if let win = snap.sleepWindow  { bedtime = win.bedtime; hasBedtime = true
                                             wakeTime = win.wakeTime; hasWakeTime = true }
            var filled: Set<String> = []
            if snap.sleepHours    != nil { filled.insert("sleep_hours") }
            if snap.restingHr     != nil { filled.insert("resting_hr") }
            if snap.hrv           != nil { filled.insert("hrv") }
            if snap.steps         != nil { filled.insert("steps") }
            if snap.activeEnergy  != nil { filled.insert("active_energy") }
            if snap.hrMorning     != nil { filled.insert("hr_morning") }
            if snap.hrPostWorkout != nil { filled.insert("hr_post_workout") }
            if snap.hrEvening     != nil { filled.insert("hr_evening") }
            if snap.sleepWindow   != nil { filled.formUnion(["bedtime", "wake_time"]) }
            hkFilled = filled
            hkBaseline = hkFieldValues   // pré-rempli par HealthKit = non saisi (pas manual_fields)
            isLoadingHK = false
        }
    }

    private func save() {
        isSaving = true
        if showFullMode {
            fullUseCount += 1
            if fullUseCount >= 3 { prefersFull = true }
        }
        // Champs HealthKit : envoyer ceux modifiés (déclarés manuels) et ceux remplis depuis
        // Apple Santé (non déclarés). Les valeurs de l'entrée existante non touchées ne partent pas.
        let fields = Self.hkFieldsToSend(current: hkFieldValues, baseline: hkBaseline, filledFromHK: hkFilled)
        let edited = fields.manual
        func hkValue<T>(_ key: String, _ value: T?) -> T? { fields.send.contains(key) ? value : nil }
        Task {
            do {
                try await APIService.shared.logRecovery(
                    sleepHours:    hkValue("sleep_hours", Double(sleepHoursStr.replacingOccurrences(of: ",", with: "."))),
                    sleepQuality:  sleepQuality > 0 ? sleepQuality : nil,
                    restingHr:     hkValue("resting_hr", Double(restingHrStr)),
                    hrv:           hkValue("hrv", Double(hrvStr)),
                    steps:         hkValue("steps", stepsStr.isEmpty ? nil : (Int(stepsStr) ?? Int(Double(stepsStr.replacingOccurrences(of: ",", with: ".")) ?? 0))),
                    soreness:      soreness == 0 ? nil : soreness,
                    fatigue:       fatigue == 0 ? nil : fatigue,
                    energyPre:     energyPre == 0 ? nil : energyPre,
                    activeEnergy:  hkValue("active_energy", activeEnergyStr.isEmpty ? nil : Double(activeEnergyStr)),
                    hrMorning:     hkValue("hr_morning", hrMorningStr.isEmpty ? nil : Double(hrMorningStr)),
                    hrPostWorkout: hkValue("hr_post_workout", hrPostWorkoutStr.isEmpty ? nil : Double(hrPostWorkoutStr)),
                    hrEvening:     hkValue("hr_evening", hrEveningStr.isEmpty ? nil : Double(hrEveningStr)),
                    notes:         notes,
                    date:          dateStr,
                    bedtime:       hkValue("bedtime", hasBedtime ? timeFmt.string(from: bedtime) : nil),
                    wakeTime:      hkValue("wake_time", hasWakeTime ? timeFmt.string(from: wakeTime) : nil),
                    manualFields:  edited.sorted()
                )
                triggerNotificationFeedback(.success)
                triggerImpact(style: .medium)
                await onSaved()
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                apiError = "Erreur réseau — réessaie"
            }
        }
    }
}

private struct RecoverySnapshot {
    var selectedDate: Date
    var sleepHoursStr: String
    var sleepQuality: Double
    var restingHrStr: String
    var hrvStr: String
    var stepsStr: String
    var activeEnergyStr: String
    var hrMorningStr: String
    var hrPostWorkoutStr: String
    var hrEveningStr: String
    var soreness: Double
    var fatigue: Double
    var energyPre: Double
    var hasBedtime: Bool
    var hasWakeTime: Bool
    var bedtime: Date
    var wakeTime: Date
    var notes: String
}

struct RecoveryField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .decimalPad

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.appMicro.weight(.bold)).tracking(1).foregroundColor(Color.appTextSecondary)
            TextField(placeholder, text: $text)
                .keyboardType(keyboardType)
                .foregroundColor(.appTextPrimary)
                .padding(10)
                .background(Color.appSurfaceInset)
                .cornerRadius(8)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Morning Check-In Block (4 sliders subjectifs 0-10)
// Source unique partagée par LogRecoverySheet (Santé) et MorningRevealView.
// Convention : 0 = non renseigné → nil envoyé à /api/log_recovery.
struct MorningCheckInBlock: View {
    @Binding var sleepQuality: Double
    @Binding var fatigue: Double
    @Binding var soreness: Double
    @Binding var energyPre: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sliderRow(label: "QUALITÉ SOMMEIL", value: $sleepQuality,
                      color: Color.statusBlue,
                      low: "0 = Non renseigné", high: "10 = Excellent")
            Divider().background(Color.appSeparator)
            sliderRow(label: "FATIGUE PERÇUE", value: $fatigue,
                      color: Self.fatigueColor(fatigue),
                      low: "0 = Non renseigné", high: "10 = Épuisé(e)")
            Divider().background(Color.appSeparator)
            sliderRow(label: "DOULEURS MUSCULAIRES", value: $soreness,
                      color: Self.sorenessColor(soreness),
                      low: "0 = Aucune", high: "10 = Sévère")
            Divider().background(Color.appSeparator)
            sliderRow(label: "ÉNERGIE PERÇUE", value: $energyPre,
                      color: Self.energyPreColor(energyPre),
                      low: "0 = Non renseigné", high: "10 = Excellent")
        }
        .padding(14).background(Color.appCard).cornerRadius(12)
    }

    @ViewBuilder
    private func sliderRow(label: String, value: Binding<Double>, color: Color,
                           low: String, high: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.system(size: 10, weight: .bold)).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                if value.wrappedValue == 0 {
                    Text("—").font(.appLabel.weight(.bold)).foregroundColor(Color.appTextSecondary)
                } else {
                    Text(String(format: "%.0f / 10", value.wrappedValue))
                        .font(.appLabel.weight(.bold)).foregroundColor(color)
                }
            }
            Slider(value: value, in: 0...10, step: 1)
                .tint(value.wrappedValue == 0 ? .gray : color)
            HStack {
                Text(low).font(.appMicro).foregroundColor(Color.appTextSecondary)
                Spacer()
                Text(high).font(.appMicro).foregroundColor(Color.appTextSecondary)
            }
        }
    }

    static func sorenessColor(_ v: Double) -> Color {
        if v >= 7 { return .statusRed }; if v >= 4 { return .statusOrange }; return .statusGreen
    }
    static func fatigueColor(_ v: Double) -> Color {
        if v >= 7 { return .statusRed }; if v >= 4 { return .statusOrange }; return .statusGreen
    }
    static func energyPreColor(_ v: Double) -> Color {
        if v >= 7 { return .statusGreen }; if v >= 4 { return .statusOrange }; return .statusRed
    }
}
