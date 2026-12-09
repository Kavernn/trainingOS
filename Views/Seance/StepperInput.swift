import SwiftUI

struct StepperInput: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var valueStr: String
    let increment: Double
    let minimum: Double
    let placeholder: Double
    var isInteger: Bool = false
    var isDisabled: Bool = false
    var autoFocus: Bool = false
    // Mode compact : centre minWidth 52 → 44. Zones tap 44pt préservées.
    var isCompact: Bool = false
    let accessibilityTitle: String
    var accessibilityUnit: String = ""
    var editorPreparation: ExerciseStepperPreparationContext? = nil

    @FocusState private var isManualFocused: Bool
    @StateObject private var editor = ExerciseStepperEditor()
    @GestureState private var minusHeld = false
    @GestureState private var plusHeld = false

    private var currentValue: Double {
        valueStr.isEmpty
            ? placeholder
            : Double(valueStr.replacingOccurrences(of: ",", with: ".")) ?? placeholder
    }

    private var displayText: String {
        guard !valueStr.isEmpty else { return "" }
        return isInteger ? "\(Int(currentValue))" : formatted(currentValue)
    }

    private var placeholderText: String {
        isInteger ? "\(Int(placeholder))" : formatted(placeholder)
    }

    private var spokenValue: String {
        guard !valueStr.isEmpty else { return "Non renseigné" }
        return accessibilityUnit.isEmpty ? valueStr : "\(valueStr) \(accessibilityUnit)"
    }

    private var spokenHint: String {
        guard valueStr.isEmpty else { return "" }
        return "Valeur suggérée : \(placeholderText) \(accessibilityUnit)"
    }

    private func formatted(_ v: Double) -> String {
        ExerciseStepperEditor.formatted(v, isInteger: false)
    }

    private var incrementLabel: String? {
        guard increment != 1 else { return nil }
        let value = isInteger ? "\(Int(increment))" : ExerciseStepperEditor.formatted(increment, isInteger: false)
        return "±\(value)"
    }

    var body: some View {
        VStack(spacing: 0) {
        HStack(spacing: 0) {
            stepIcon(systemName: "minus", isHeld: minusHeld)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($minusHeld) { _, state, _ in state = true }
                        .onChanged { _ in startHold(-1) }
                        .onEnded   { _ in stopHold() }
                )
                .disabled(isDisabled)
                .accessibilityRepresentation {
                    Button("Diminuer : \(accessibilityTitle)") {
                        guard !isDisabled else { return }
                        step(-1)
                    }
                    .accessibilityValue(spokenValue)
                    .disabled(isDisabled)
                }

            ZStack {
                if valueStr.isEmpty {
                    Text(placeholderText)
                        .font(dynamicTypeSize.isAccessibilitySize ? .title2 : .appTitle)
                        .themeTitle(size: AppTheme.shared.identity.titleSize ?? 22, enabled: !dynamicTypeSize.isAccessibilitySize)
                        .foregroundColor(Color.appTextSecondary)
                        .frame(minWidth: isCompact ? 44 : 52, alignment: .center)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                TextField("", text: Binding(get: { valueStr }, set: {
                    guard editor.allowsOrdinaryMutation else { return }
                    valueStr = $0
                }))
                    .font(dynamicTypeSize.isAccessibilitySize ? .title2 : .appTitle)
                    .themeTitle(size: AppTheme.shared.identity.titleSize ?? 22, enabled: !dynamicTypeSize.isAccessibilitySize)
                    .foregroundColor(Color.appTextPrimary)
                    .keyboardType(isInteger ? .numberPad : .decimalPad)
                    .focused($isManualFocused)
                    .frame(minWidth: isCompact ? 44 : 52)
                    .disabled(isDisabled)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel(accessibilityTitle)
                    .accessibilityValue(spokenValue)
                    .accessibilityHint(spokenHint)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isDisabled else { return }
                isManualFocused = true
            }

            stepIcon(systemName: "plus", isHeld: plusHeld)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($plusHeld) { _, state, _ in state = true }
                        .onChanged { _ in startHold(1) }
                        .onEnded   { _ in stopHold() }
                )
                .disabled(isDisabled)
                .accessibilityRepresentation {
                    Button("Augmenter : \(accessibilityTitle)") {
                        guard !isDisabled else { return }
                        step(1)
                    }
                    .accessibilityValue(spokenValue)
                    .disabled(isDisabled)
                }
        }
        .accessibilityElement(children: .contain)
        .disabled(!editor.allowsOrdinaryMutation)
        .background(Color.appSurfaceInset)
        .cornerRadius(8)
        if let incrementLabel {
            Text(incrementLabel)
                .font(.appMicro).fontWeight(.semibold)
                .foregroundColor(Color.appTextMuted)
                .padding(.top, 2)
                .accessibilityHidden(true)
        }
        }
        .onChange(of: isManualFocused) { _, focused in
            if focused {
                let epoch = editor.callbackEpoch
                DispatchQueue.main.async {
                    guard editor.callbackIsCurrent(epoch) else { return }
                    UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                }
            } else {
                validateInput()
            }
        }
        .onAppear {
            let binding = $valueStr
            editor.mount(read: { binding.wrappedValue }, write: { binding.wrappedValue = $0 },
                         minimum: minimum, isInteger: isInteger, context: editorPreparation)
            guard autoFocus else { return }
            let epoch = editor.callbackEpoch
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard editor.callbackIsCurrent(epoch) else { return }
                isManualFocused = true
            }
        }
        .onDisappear { editor.unmount() }
        .onChange(of: minimum) { _, _ in configureEditor() }
        .onChange(of: isInteger) { _, _ in configureEditor() }
        .onChange(of: editorPreparation?.identity) { _, _ in configureEditor() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isManualFocused {
                    Spacer()
                    Button("Terminé") { isManualFocused = false }
                        .font(.appLabel)
                        .foregroundColor(Color.forge)
                }
            }
        }
    }

    @ViewBuilder
    private func stepIcon(systemName: String, isHeld: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.appOnSurface.opacity(isDisabled ? 0 : (isHeld ? 0.1 : 0.04)))
                .frame(width: 32, height: 32)
            Image(systemName: systemName)
                .font(.appBody.weight(.semibold))
                .foregroundColor(isDisabled ? .gray.opacity(0.2) : Color.appOnSurface.opacity(isHeld ? 1.0 : 0.9))
        }
        .frame(width: 44, height: 44)
        .scaleEffect(isHeld && !reduceMotion ? 0.82 : 1.0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.08), value: isHeld)
        .contentShape(Rectangle())
    }

    private func startHold(_ direction: Int) {
        guard !isDisabled, editor.allowsOrdinaryMutation, editor.holdTask == nil else { return }
        step(direction)
        let epoch = editor.holdEpoch
        let child = editor
        let increment = increment, minimum = minimum, placeholder = placeholder, integer = isInteger
        editor.holdTask = Task { @MainActor [weak child] in
            // 400ms avant le début du rapid-fire
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            let loopStart = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(loopStart)
                let ns: UInt64 = elapsed < 1.0 ? 200_000_000   // 200ms — lent
                               : elapsed < 2.5 ? 80_000_000    //  80ms — moyen
                               :                 30_000_000    //  30ms — rapide (~83 lbs/s)
                try? await Task.sleep(nanoseconds: ns)
                guard !Task.isCancelled else { return }
                if let child {
                    guard child.holdIsCurrent(epoch) else { return }
                    if child.step(direction, increment: increment, minimum: minimum, placeholder: placeholder, isInteger: integer) {
                        triggerImpact(style: .light)
                    }
                } else {
                    return
                }
            }
        }
    }

    private func configureEditor() {
        editor.invalidateCallbacks()
        let binding = $valueStr
        editor.mount(read: { binding.wrappedValue }, write: { binding.wrappedValue = $0 },
                     minimum: minimum, isInteger: isInteger, context: editorPreparation)
    }

    private func stopHold() {
        editor.stopHold()
    }

    private func step(_ direction: Int) {
        guard !isDisabled, editor.allowsOrdinaryMutation else { return }
        if editor.step(direction, increment: increment, minimum: minimum, placeholder: placeholder, isInteger: isInteger) {
            triggerImpact(style: .light)
        }
    }

    private func validateInput() {
        editor.normalizeOrdinary()
    }
}
