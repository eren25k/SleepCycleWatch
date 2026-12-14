import SwiftUI

struct HomeView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager

    @State private var selectedMode: SleepMode = .nightCycle
    @AppStorage("cycleDuration") private var cycleDuration: Int = 90
    @AppStorage("numberOfCycles") private var numberOfCycles: Int = 5
    @AppStorage("smartWakeWindow") private var smartWakeWindow: Int = 20
    @AppStorage("napDuration") private var napDuration: Int = 20

    private var accentColor: Color {
        selectedMode == .nightCycle ? .indigo : .teal
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        selectedMode == .nightCycle ? Color(red: 0.07, green: 0.07, blue: 0.22) : Color(red: 0.04, green: 0.16, blue: 0.20),
                        Color.black
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 10) {
                        modeSelector

                        if selectedMode == .nightCycle {
                            nightCard
                        } else {
                            napCard
                        }

                        startRestButton
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                }
            }
            .navigationTitle("SleepCycle")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var modeSelector: some View {
        HStack(spacing: 6) {
            ForEach(SleepMode.allCases) { mode in
                let isSelected = selectedMode == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode == .nightCycle ? "moon.stars.fill" : "powersleep")
                            .font(.caption2)
                        Text(mode.rawValue)
                            .font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        isSelected
                            ? (mode == .nightCycle ? Color.indigo : Color.teal)
                            : Color.white.opacity(0.10),
                        in: Capsule()
                    )
                    .foregroundStyle(isSelected ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var nightCard: some View {
        VStack(spacing: 8) {
            metricRow(
                title: "Cycle",
                value: "\(cycleDuration) min",
                onMinus: { if cycleDuration > 60 { cycleDuration -= 5 } },
                onPlus: { if cycleDuration < 120 { cycleDuration += 5 } }
            )

            Divider().opacity(0.2)

            metricRow(
                title: "Cycles",
                value: "\(numberOfCycles) (\(formattedTotalDuration))",
                onMinus: { if numberOfCycles > 1 { numberOfCycles -= 1 } },
                onPlus: { if numberOfCycles < 8 { numberOfCycles += 1 } }
            )

            Divider().opacity(0.2)

            metricRow(
                title: "Fenêtre",
                value: "\(smartWakeWindow) min",
                onMinus: { if smartWakeWindow > 5 { smartWakeWindow -= 5 } },
                onPlus: { if smartWakeWindow < 40 { smartWakeWindow += 5 } }
            )
        }
        .padding(10)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var napCard: some View {
        VStack(spacing: 8) {
            Text("\(napDuration)")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(.teal)
            + Text(" min")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                adjustButton(systemName: "minus") {
                    if napDuration > 5 { napDuration -= 5 }
                }
                adjustButton(systemName: "plus") {
                    if napDuration < 120 { napDuration += 5 }
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg")
                    .font(.caption2)
                    .foregroundStyle(.teal)
                Text("Démarre pile à l'endormissement")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 2)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var startRestButton: some View {
        Button {
            startRestMode()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "bed.double.fill")
                Text("Activer Mode Repos")
                    .font(.caption.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(accentColor.gradient, in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func metricRow(
        title: String,
        value: String,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            Spacer()
            HStack(spacing: 6) {
                adjustButton(systemName: "minus", action: onMinus)
                adjustButton(systemName: "plus", action: onPlus)
            }
        }
    }

    private func adjustButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption2.bold())
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var formattedTotalDuration: String {
        let total = cycleDuration * numberOfCycles
        let h = total / 60
        let m = total % 60
        return m == 0 ? "\(h)h" : "\(h)h\(String(format: "%02d", m))"
    }

    private func startRestMode() {
        let config = SleepConfig(
            cycleDurationMinutes: cycleDuration,
            numberOfCycles: numberOfCycles,
            smartWakeWindowMinutes: smartWakeWindow,
            napDurationMinutes: napDuration
        )
        detector.startSession(mode: selectedMode, config: config, alarmManager: alarmManager)
    }
}
