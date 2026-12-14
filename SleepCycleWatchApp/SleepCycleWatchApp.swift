import SwiftUI
import WatchKit

@MainActor
final class WatchServices {
    static let shared = WatchServices()

    let alarmManager: AlarmManager
    let detector: SleepDetector
    let connectivity: WatchConnectivityManager

    private init() {
        let alarm = AlarmManager()
        let detector = SleepDetector()
        let connectivity = WatchConnectivityManager()
        detector.attach(alarmManager: alarm)
        connectivity.configure(detector: detector, alarmManager: alarm)
        self.alarmManager = alarm
        self.detector = detector
        self.connectivity = connectivity
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refreshTask = task as? WKApplicationRefreshBackgroundTask {
                MainActor.assumeIsolated {
                    WatchServices.shared.detector.handleBackgroundRefresh()
                }
                refreshTask.setTaskCompletedWithSnapshot(true)
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

@main
struct SleepCycleWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    private let services: WatchServices

    init() {
        self.services = MainActor.assumeIsolated {
            WatchServices.shared
        }
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView(
                detector: services.detector,
                alarmManager: services.alarmManager,
                connectivity: services.connectivity
            )
        }
    }
}

private struct WatchRootView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager
    @ObservedObject var connectivity: WatchConnectivityManager

    var body: some View {
        Group {
            if detector.state == .idle {
                HomeView(
                    detector: detector,
                    alarmManager: alarmManager,
                    connectivity: connectivity
                )
            } else {
                ActiveSessionView(
                    detector: detector,
                    alarmManager: alarmManager
                )
            }
        }
    }
}
