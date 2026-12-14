import Foundation
import UserNotifications
import WatchKit

@MainActor
final class AlarmManager: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    @Published private(set) var isAlarmActive = false
    @Published private(set) var scheduledAlarmDate: Date?

    var onScheduledAlarmFired: (() -> Void)?

    private var extendedSession: WKExtendedRuntimeSession?
    private var hapticTimer: Timer?
    private let alarmNotificationIdentifier = "sleepcycle.watch.alarm"

    func requestNotificationAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    func scheduleSmartAlarm(at date: Date) {
        cancelScheduledAlarm()
        requestNotificationAuthorizationIfNeeded()

        let now = Date()
        let clampedDate = max(now.addingTimeInterval(2), date)
        scheduledAlarmDate = clampedDate

        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start(at: clampedDate)
        extendedSession = session

        scheduleBackupNotification(at: clampedDate)
    }

    func triggerImmediateAlarm() {
        isAlarmActive = true
        scheduledAlarmDate = nil
        removeBackupNotifications()

        if let session = extendedSession {
            if session.state == .running {
                startExtendedHaptics(on: session)
            } else {
                session.invalidate()
                startImmediateExtendedSession()
            }
        } else {
            startImmediateExtendedSession()
        }

        startRepeatingDeviceHaptics()
    }

    func snooze(minutes: Int = 5, at now: Date = Date()) {
        let clampedMinutes = max(1, minutes)
        stopAlarm()
        let nextDate = now.addingTimeInterval(TimeInterval(clampedMinutes * 60))
        scheduleSmartAlarm(at: nextDate)
    }

    func stopAlarm() {
        isAlarmActive = false
        scheduledAlarmDate = nil
        hapticTimer?.invalidate()
        hapticTimer = nil

        if let session = extendedSession, session.state != .invalid {
            session.invalidate()
        }
        extendedSession = nil
        removeBackupNotifications()
    }

    func cancelScheduledAlarm() {
        scheduledAlarmDate = nil
        hapticTimer?.invalidate()
        hapticTimer = nil

        if let session = extendedSession, session.state != .invalid {
            session.invalidate()
        }
        extendedSession = nil
        removeBackupNotifications()
    }

    // MARK: - Private Helpers

    private func startImmediateExtendedSession() {
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        extendedSession = session
    }

    private func startExtendedHaptics(on session: WKExtendedRuntimeSession) {
        guard session.state == .running else { return }
        session.notifyUser(hapticType: .notification) { outType in
            outType.pointee = .notification
            return 1.5
        }
    }

    private func startRepeatingDeviceHaptics() {
        hapticTimer?.invalidate()
        WKInterfaceDevice.current().play(.notification)

        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isAlarmActive else { return }
                WKInterfaceDevice.current().play(.notification)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hapticTimer = timer
    }

    private func scheduleBackupNotification(at fireDate: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [alarmNotificationIdentifier])

        let title = "SleepCycle — Réveil"
        let body = "Votre phase de réveil optimal est atteinte."
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var usedTimeSensitive = false
        if #available(watchOS 8.0, *) {
            content.interruptionLevel = .timeSensitive
            usedTimeSensitive = true
        }

        let interval = max(2.0, fireDate.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let identifier = alarmNotificationIdentifier
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: trigger
        )
        center.add(request) { error in
            guard error != nil, usedTimeSensitive else { return }
            if #available(watchOS 8.0, *) {
                let fallbackContent = UNMutableNotificationContent()
                fallbackContent.title = title
                fallbackContent.body = body
                fallbackContent.sound = .default
                fallbackContent.interruptionLevel = .active
                let fallbackTrigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                let fallbackRequest = UNNotificationRequest(
                    identifier: identifier,
                    content: fallbackContent,
                    trigger: fallbackTrigger
                )
                UNUserNotificationCenter.current().add(fallbackRequest) { _ in }
            }
        }
    }

    private func removeBackupNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [alarmNotificationIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [alarmNotificationIdentifier])
    }

    // MARK: - WKExtendedRuntimeSessionDelegate

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isAlarmActive = true
            self.scheduledAlarmDate = nil
            self.removeBackupNotifications()
            self.onScheduledAlarmFired?()
            self.startExtendedHaptics(on: extendedRuntimeSession)
            self.startRepeatingDeviceHaptics()
        }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor [weak self] in
            guard let self, self.isAlarmActive else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.extendedSession === extendedRuntimeSession {
                self.extendedSession = nil
            }
        }
    }
}
