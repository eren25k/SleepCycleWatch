import SwiftUI

struct ContentView: View {
    @ObservedObject var sleepManager: PhoneSleepManager
    @ObservedObject var connectivity: PhoneConnectivityManager
    @ObservedObject var permissions: HealthAndPermissionsManager

    @State private var selectedTab: AppTab = .session

    enum AppTab: Hashable {
        case session
        case permissions
    }

    private var needsPermissionAttention: Bool {
        permissions.motionStatus == .notDetermined ||
        permissions.motionStatus == .denied ||
        permissions.notificationStatus == .notDetermined ||
        permissions.notificationStatus == .denied ||
        permissions.healthKitStatus == .deniedInSettings ||
        permissions.needsHealthKitPrompt
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            SessionDashboardView(
                sleepManager: sleepManager,
                connectivity: connectivity,
                permissions: permissions
            )
            .tabItem {
                Label("Session", systemImage: "moon.stars.fill")
            }
            .tag(AppTab.session)

            PermissionsView(
                permissions: permissions,
                connectivity: connectivity
            )
            .tabItem {
                Label("Capteurs & Santé", systemImage: "heart.text.square.fill")
            }
            .badge(needsPermissionAttention ? "!" : nil)
            .tag(AppTab.permissions)
        }
        .tint(sleepManager.config.mode == .nightCycle ? .indigo : .teal)
        .preferredColorScheme(.dark)
    }
}
