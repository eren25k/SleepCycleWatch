import SwiftUI

struct HomeView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager

    @State private var selectedMode: SleepMode = .nightCycle
    @AppStorage("cycleDuration") private var cycleDuration: Int = 90
    @AppStorage("numberOfCycles") private var numberOfCycles: Int = 5
    @AppStorage("smartWakeWindow") private var smartWakeWindow: Int = 20
    @AppStorage("napDuration") private var napDuration: Int = 20
    @AppStorage("napWaitForSleep") private var napWaitForSleep: Bool = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 6) {
                        ForEach(SleepMode.allCases) { mode in
                            Button {
                                selectedMode = mode
                            } label: {
                                Text(mode == .nightCycle ? "Nuit" : "Sieste")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        selectedMode == mode
                                            ? (mode == .nightCycle ? Color.indigo : Color.teal)
                                            : Color.gray.opacity(0.25),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if selectedMode == .nightCycle {
                        nightSettingsCard
                    } else {
                        napSettingsCard
                    }

                    Button {
                        startSelectedMode()
                    } label: {
                        Label("Démarrer", systemImage: selectedMode == .nightCycle ? "moon.stars.fill" : "powersleep")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(selectedMode == .nightCycle ? .indigo : .teal)
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("SleepCycle")
        }
    }

    private var nightSettingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $cycleDuration, in: 60...120, step: 5) {
                Text("Cycle : \(cycleDuration) min")
                    .font(.footnote)
            }

            Stepper(value: $numberOfCycles, in: 1...8, step: 1) {
                Text("Cycles : \(numberOfCycles) (\(formattedTotalDuration))")
                    .font(.footnote)
            }

            Stepper(value: $smartWakeWindow, in: 5...40, step: 5) {
                Text("Fenêtre : \(smartWakeWindow) min")
                    .font(.footnote)
            }
        }
        .padding(8)
        .background(Color.indigo.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private var napSettingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: $napDuration, in: 5...120, step: 5) {
                Text("Sieste : \(napDuration) min")
                    .font(.footnote)
            }

            Toggle(isOn: $napWaitForSleep) {
                Text("Démarrer à l'endormissement")
                    .font(.caption2)
            }
            .tint(.teal)
        }
        .padding(8)
        .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private var formattedTotalDuration: String {
        let total = cycleDuration * numberOfCycles
        let h = total / 60
        let m = total % 60
        return m == 0 ? "\(h)h" : "\(h)h\(String(format: "%02d", m))"
    }

    private func startSelectedMode() {
        let config = SleepConfig(
            cycleDurationMinutes: cycleDuration,
            numberOfCycles: numberOfCycles,
            smartWakeWindowMinutes: smartWakeWindow,
            napDurationMinutes: napDuration,
            napWaitForSleepOnset: napWaitForSleep
        )
        detector.requestPermissions { _ in
            detector.startSession(mode: selectedMode, config: config, alarmManager: alarmManager)
        }
    }
}
