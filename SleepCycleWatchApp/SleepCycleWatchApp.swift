import SwiftUI

@main
struct SleepCycleWatchApp: App {
    @StateObject private var detector = SleepDetector()
    @StateObject private var alarmManager = AlarmManager()

    var body: some Scene {
        WindowGroup {
            Group {
                if detector.state == .idle {
                    HomeView(detector: detector, alarmManager: alarmManager)
                } else {
                    ActiveSessionView(detector: detector, alarmManager: alarmManager)
                }
            }
        }
    }
}
