import SwiftUI
import HealthKit

struct ContentView: View {
    @State private var healthStatus = "Vérification…"
    private let healthStore = HKHealthStore()

    var body: some View {
        NavigationStack {
            List {
                Section("Application Apple Watch") {
                    Label("Ouvrez SleepCycle sur votre Apple Watch", systemImage: "applewatch")
                    Text("Sur votre montre, appuyez sur « Activer Mode Repos » : la détection automatique repère votre endormissement toute seule et lance le minuteur.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Capteurs & Santé") {
                    HStack {
                        Text("HealthKit (Pouls)")
                        Spacer()
                        Text(healthStatus)
                            .foregroundStyle(.secondary)
                    }
                    Button("Tester l'autorisation HealthKit") {
                        requestHealthKit()
                    }
                    Text("Si l'app a été installée avec un Apple ID gratuit via sideload, Apple bloque l'entitlement HealthKit : l'app fonctionne alors automatiquement grâce aux capteurs de mouvement (CoreMotion) de votre Apple Watch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Modes sur la Watch") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mode Nuit (Cycles)")
                            .font(.headline)
                        Text("Choisissez la durée d'un cycle, le nombre de cycles et la fenêtre de réveil en phase légère.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mode Sieste")
                            .font(.headline)
                        Text("Le minuteur démarre pile au moment où la montre détecte votre endormissement.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("SleepCycle")
            .onAppear {
                requestHealthKit()
            }
        }
    }

    private func requestHealthKit() {
        guard HKHealthStore.isHealthDataAvailable(),
              let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            healthStatus = "Mode Mouvement actif"
            return
        }
        healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [hrType]) { success, _ in
            DispatchQueue.main.async {
                healthStatus = success ? "Actif" : "Mode Mouvement (sideload)"
            }
        }
    }
}
