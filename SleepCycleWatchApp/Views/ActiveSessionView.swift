import SwiftUI

struct ActiveSessionView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager

    @State private var pulseLightSleep = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [stateColor.opacity(0.18), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 8) {
                    stateHeader

                    if detector.state == .alarming {
                        alarmContent
                    } else {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            VStack(spacing: 8) {
                                progressRingView(at: context.date)
                                onsetAndWindowBadges
                            }
                        }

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
                            Text("Arrêter")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(Color.red.opacity(0.24), in: Capsule())
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            updatePulseAnimation(for: detector.state)
        }
        .onChange(of: detector.state) { _, newState in
            updatePulseAnimation(for: newState)
        }
    }

    // MARK: - Header

    private var stateHeader: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(stateColor)
                .frame(width: 7, height: 7)
                .scaleEffect(detector.state == .wakeWindow && pulseLightSleep ? 1.45 : 1.0)
                .opacity(detector.state == .wakeWindow && pulseLightSleep ? 0.55 : 1.0)

            Text(detector.state.rawValue)
                .font(.caption2.bold())
                .foregroundStyle(stateColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(stateColor.opacity(0.16), in: Capsule())
    }

    // MARK: - Timeline Ring

    private func progressRingView(at now: Date) -> some View {
        let progress = ringProgress(at: now)
        let countdown = liveRemainingSeconds(at: now)

        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: 8)

            if detector.state == .wakeWindow {
                Circle()
                    .stroke(Color.mint.opacity(pulseLightSleep ? 0.35 : 0.12), lineWidth: 12)
            }

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    stateColor.gradient,
                    style: StrokeStyle(lineWidth: 8, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.4), value: progress)

            VStack(spacing: 2) {
                if detector.state == .waitingForSleep {
                    Image(systemName: "moon.zzz.fill")
                        .font(.title3)
                        .foregroundStyle(.teal)
                    Text("\(Int((detector.sleepProgress * 100).rounded()))%")
                        .font(.system(.caption, design: .rounded).monospacedDigit().bold())
                } else {
                    Text(formatCountdown(countdown))
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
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

    // MARK: - Onset & Wake Window Badges

    @ViewBuilder
    private var onsetAndWindowBadges: some View {
        if let onset = detector.sleepOnsetDate {
            HStack(spacing: 5) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.indigo)
                Text("Endormi à \(onset.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.indigo.opacity(0.18), in: Capsule())
        }

        if let wake = detector.targetWakeDate,
           let windowStart = detector.wakeWindowStartDate,
           windowStart < wake {
            let winStartText = windowStart.formatted(date: .omitted, time: .shortened)
            let wakeText = wake.formatted(date: .omitted, time: .shortened)
            HStack(spacing: 5) {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(detector.state == .wakeWindow ? .mint : .secondary)
                Text("Fenêtre \(winStartText)–\(wakeText)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(detector.state == .wakeWindow ? .mint : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (detector.state == .wakeWindow ? Color.mint.opacity(0.18) : Color.white.opacity(0.06)),
                in: Capsule()
            )
        }

        if detector.state == .wakeWindow {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.mint)
                    .frame(width: 6, height: 6)
                    .scaleEffect(pulseLightSleep ? 1.5 : 0.85)
                    .opacity(pulseLightSleep ? 0.5 : 1.0)
                Text("Sommeil léger surveillé")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.mint)
            }
        }
    }

    // MARK: - Sensors

    private var sensorStatsRow: some View {
        HStack(spacing: 10) {
            if detector.currentBPM > 0 {
                Label("\(Int(detector.currentBPM.rounded())) bpm", systemImage: "heart.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.pink)
            }

            let isStill = detector.movementLevel < SleepOnsetEngine.stillnessThreshold
            Label(
                isStill ? "Immobile" : "Mouvement",
                systemImage: "gyroscope"
            )
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(isStill ? .mint : .orange)
        }
    }

    // MARK: - Alarm Screen

    private var alarmContent: some View {
        VStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 36))
                .foregroundStyle(.yellow)

            Text("Bon réveil !")
                .font(.title3.bold())

            if let onset = detector.sleepOnsetDate {
                Text("Endormi à \(onset.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Button {
                detector.snooze(minutes: 5)
            } label: {
                Label("Snooze 5 min", systemImage: "bed.double.fill")
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Color.indigo.gradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                detector.stopSession()
            } label: {
                Text("Arrêter")
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Color.red.gradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Helpers

    private func ringProgress(at now: Date) -> Double {
        switch detector.state {
        case .waitingForSleep:
            return max(0.04, detector.sleepProgress)
        case .sleeping, .wakeWindow:
            guard let onset = detector.sleepOnsetDate,
                  let wake = detector.targetWakeDate else {
                return 0.5
            }
            let total = max(1, wake.timeIntervalSince(onset))
            let elapsed = now.timeIntervalSince(onset)
            return min(1.0, max(0.0, elapsed / total))
        case .alarming:
            return 1.0
        case .idle:
            return 0.0
        }
    }

    private func liveRemainingSeconds(at now: Date) -> Int {
        guard let wake = detector.targetWakeDate else {
            return detector.remainingSeconds
        }
        return max(0, Int(wake.timeIntervalSince(now)))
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

    private func updatePulseAnimation(for state: SleepPhaseState) {
        if state == .wakeWindow {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                pulseLightSleep = true
            }
        } else {
            pulseLightSleep = false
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
