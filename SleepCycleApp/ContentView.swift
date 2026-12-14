import SwiftUI
import HealthKit

struct ContentView: View {
    @State private var healthStatus = "Non vérifié"
    private let healthStore = HKHealthStore()

    var body: some View {
        NavigationStack {
            List {
                Section("Application Apple Watch") {
                    Label("Ouvrez SleepCycle sur votre Apple Watch", systemImage: "applewatch")
                    Text("Cette app compagnon iPhone sert de conteneur pour installer et autoriser les données Santé sur votre Apple Watch Series 11.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Autorisations Santé") {
                    HStack {
                        Text("HealthKit")
                        Spacer()
                        Text(healthStatus)
                            .foregroundStyle(.secondary)
                    }
                    Button("Autoriser HealthKit") {
                        requestHealthKit()
                    }
                }

                Section("Modes disponibles sur la Watch") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Mode Nuit (Cycles)")
                            .font(.headline)
                        Text("Choisissez la durée d'un cycle (ex: 90 min), le nombre de cycles et la fenêtre de réveil intelligent.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Mode Sieste (Auto-détection)")
                            .font(.headline)
                        Text("Le minuteur ne démarre qu'au moment où la montre détecte votre endormissement (immobilité + baisse du rythme cardiaque).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("SleepCycle")
        }
    }

    private func requestHealthKit() {
        guard HKHealthStore.isHealthDataAvailable() else {
            healthStatus = "Indisponible"
            return
        }
        let typesToRead: Set<HKObjectType> = [
            HKObjectType.quantityType(forIdentifier: .heartRate)!
        ]
        let typesToShare: Set<HKSampleType> = [
            HKObjectType.workoutType()
        ]
        healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead) { success, _ in
            DispatchQueue.main.async {
                healthStatus = success ? "Autorisé" : "Refusé"
            }
        }
    }
}
