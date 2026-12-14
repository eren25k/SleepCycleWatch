import Foundation
import WatchKit

final class AlarmManager: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    @Published var isAlarmActive = false

    private var extendedSession: WKExtendedRuntimeSession?
    private var fallbackTimer: Timer?

    func scheduleSmartAlarm(at date: Date) {
        cancelScheduledAlarm()
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start(at: date)
        self.extendedSession = session
    }

    func triggerImmediateAlarm() {
        DispatchQueue.main.async {
            self.isAlarmActive = true
        }

        // Si une session étendue est déjà active, on appelle notifyUser dessus
        if let session = extendedSession, session.state == .running {
            session.notifyUser(hapticType: .notification) { outType in
                outType.pointee = .notification
                return 1.5
            }
        }

        // Fallback haptique direct tant que la session workout garde l'app active
        fallbackTimer?.invalidate()
        WKInterfaceDevice.current().play(.notification)
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { [weak self] _ in
            guard let self, self.isAlarmActive else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    func stopAlarm() {
        DispatchQueue.main.async {
            self.isAlarmActive = false
        }
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        extendedSession?.invalidate()
        extendedSession = nil
    }

    func cancelScheduledAlarm() {
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        if let session = extendedSession, session.state != .invalid {
            session.invalidate()
        }
        extendedSession = nil
    }

    // MARK: - WKExtendedRuntimeSessionDelegate

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        // Lorsque la session planifiée démarre à l'heure cible, on déclenche l'alarme haptique
        if isAlarmActive {
            extendedRuntimeSession.notifyUser(hapticType: .notification) { outType in
                outType.pointee = .notification
                return 1.5
            }
        }
    }

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        // Relance haptique si toujours en alarme
        if isAlarmActive {
            WKInterfaceDevice.current().play(.notification)
        }
    }

    func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        if extendedSession === extendedRuntimeSession {
            extendedSession = nil
        }
    }
}
