import SwiftUI

struct ActiveSessionView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                stateBadge

                if detector.state == .alarming {
                    Text("C'est l'heure !")
                        .font(.title3.bold())
                        .foregroundStyle(.yellow)

                    Button("Arrêter l'alarme") {
                        detector.stopSession()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    if detector.remainingSeconds > 0 {
                        Text(formatCountdown(detector.remainingSeconds))
                            .font(.system(.title2, design: .rounded).monospacedDigit().bold())
                    }

                    if let wake = detector.targetWakeDate {
                        Text("Réveil max : \(wake.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Label("\(Int(detector.currentBPM))", systemImage: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.red)

                        Label(String(format: "%.2f", detector.movementLevel), systemImage: "waveform.path.ecg")
                            .font(.caption)
                            .foregroundStyle(.cyan)
                    }

                    if !detector.statusDetail.isEmpty {
                        Text(detector.statusDetail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if detector.state == .calibrating || detector.state == .waitingForSleep {
                        Button("Je dors déjà") {
                            detector.markAsleepNow()
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                    }

                    Button("Arrêter", role: .destructive) {
                        detector.stopSession()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var stateBadge: some View {
        Text(detector.state.rawValue)
            .font(.caption.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(badgeColor.opacity(0.25), in: Capsule())
            .foregroundStyle(badgeColor)
    }

    private var badgeColor: Color {
        switch detector.state {
        case .idle: return .gray
        case .calibrating: return .orange
        case .waitingForSleep: return .teal
        case .sleeping: return .indigo
        case .wakeWindow: return .mint
        case .alarming: return .yellow
        }
    }

    private func formatCountdown(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
