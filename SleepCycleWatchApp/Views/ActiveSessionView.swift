import SwiftUI

struct ActiveSessionView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 10) {
                    stateHeader

                    if detector.state == .alarming {
                        alarmContent
                    } else {
                        progressRingView
                        sensorStatsRow

                        if !detector.statusDetail.isEmpty {
                            Text(detector.statusDetail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        Button {
                            detector.stopSession()
                        } label: {
                            Text("Quitter le mode Repos")
                                .font(.caption2.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Color.red.opacity(0.22), in: Capsule())
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
    }

    private var stateHeader: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(stateColor)
                .frame(width: 7, height: 7)
            Text(detector.state.rawValue)
                .font(.caption2.bold())
                .foregroundStyle(stateColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(stateColor.opacity(0.16), in: Capsule())
    }

    private var progressRingView: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: 7)

            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(
                    stateColor.gradient,
                    style: StrokeStyle(lineWidth: 7, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.4), value: ringProgress)

            VStack(spacing: 2) {
                if detector.state == .waitingForSleep {
                    Image(systemName: "moon.zzz.fill")
                        .font(.title3)
                        .foregroundStyle(.teal)
                    Text("\(Int(detector.sleepProgress * 100))%")
                        .font(.system(.caption, design: .rounded).monospacedDigit().bold())
                } else {
                    Text(formatCountdown(detector.remainingSeconds))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    if let wake = detector.targetWakeDate {
                        Text("Réveil \(wake.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(width: 112, height: 112)
        .padding(.vertical, 2)
    }

    private var sensorStatsRow: some View {
        HStack(spacing: 12) {
            if detector.healthKitActive && detector.currentBPM > 0 {
                Label("\(Int(detector.currentBPM)) bpm", systemImage: "heart.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
            Label(
                detector.movementLevel < 0.032 ? "Immobile" : "Mouvement",
                systemImage: "gyroscope"
            )
            .font(.system(size: 11))
            .foregroundStyle(detector.movementLevel < 0.032 ? .mint : .orange)
        }
    }

    private var alarmContent: some View {
        VStack(spacing: 12) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 38))
                .foregroundStyle(.yellow)

            Text("Bon réveil !")
                .font(.title3.bold())

            Button {
                detector.stopSession()
            } label: {
                Text("Arrêter l'alarme")
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.red, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 10)
    }

    private var ringProgress: Double {
        switch detector.state {
        case .waitingForSleep:
            return max(0.05, detector.sleepProgress)
        case .sleeping, .wakeWindow:
            guard let onset = detector.sleepOnsetDate,
                  let wake = detector.targetWakeDate else { return 0.5 }
            let total = max(1, wake.timeIntervalSince(onset))
            let elapsed = Date().timeIntervalSince(onset)
            return min(1.0, max(0.0, elapsed / total))
        case .alarming:
            return 1.0
        case .idle:
            return 0.0
        }
    }

    private var stateColor: Color {
        switch detector.state {
        case .idle: return .gray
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
