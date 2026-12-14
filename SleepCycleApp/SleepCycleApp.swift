import SwiftUI
import UIKit

@main
struct SleepCycleApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("sleepCycle.didRunInitialPermissionPrompt") private var didRunInitialPermissionPrompt = false

    @StateObject private var permissions: HealthAndPermissionsManager
    @StateObject private var connectivity: PhoneConnectivityManager
    @StateObject private var sleepManager: PhoneSleepManager

    init() {
        let permissionsManager = HealthAndPermissionsManager()
        let connectivityManager = PhoneConnectivityManager()
        let phoneSleepManager = PhoneSleepManager(
            connectivity: connectivityManager,
            permissions: permissionsManager
        )

        _permissions = StateObject(wrappedValue: permissionsManager)
        _connectivity = StateObject(wrappedValue: connectivityManager)
        _sleepManager = StateObject(wrappedValue: phoneSleepManager)

        configureNocturnalAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                sleepManager: sleepManager,
                connectivity: connectivity,
                permissions: permissions
            )
            .task {
                await permissions.refreshAllStatuses()
                if !didRunInitialPermissionPrompt {
                    didRunInitialPermissionPrompt = true
                    await permissions.requestAllPermissions()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    connectivity.requestSyncIfPossible()
                    Task {
                        await permissions.refreshAllStatuses()
                    }
                }
            }
        }
    }

    private func configureNocturnalAppearance() {
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor(red: 0.04, green: 0.05, blue: 0.11, alpha: 0.96)
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }
}
