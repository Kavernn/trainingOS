import SwiftUI

struct SessionTimerView: View {
    @ObservedObject var chrono: WorkoutChronoViewModel

    var body: some View {
        let isPaused = chrono.isPaused
        let strokeOpacity: Double = isPaused ? 0.15 : 0.30
        HStack(spacing: 3) {
            Image(systemName: isPaused ? "pause.fill" : "clock")
                .font(.system(size: 10))
            Text(chrono.formattedElapsed)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
        }
        .foregroundColor(Color.forge)   // pause : icône dédiée, jamais une couleur plus pâle
        .padding(.horizontal, 8).padding(.vertical, 5)
        .glassCard(cornerRadius: 8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.forge.opacity(strokeOpacity), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.2), value: chrono.isPaused)
        .onTapGesture { if chrono.hasTimingContext { chrono.togglePause() } }
        .transition(.opacity)
    }
}
