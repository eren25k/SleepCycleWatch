import Foundation
import WatchConnectivity

@MainActor
final class WatchConnectivityManager: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var isReachable: Bool = false
    @Published private(set) var isCompanionAppInstalled: Bool = false
    @Published private(set) var activationState: WCSessionActivationState = .notActivated

    private weak var detector: SleepDetector?
    private weak var alarmManager: AlarmManager?
    private var deduplicator = CommandDeduplicator()

    override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
    }

    func configure(detector: SleepDetector, alarmManager: AlarmManager) {
        self.detector = detector
        self.alarmManager = alarmManager
        detector.onSnapshotChanged = { [weak self] snapshot, urgent in
            self?.sendSnapshot(snapshot, urgent: urgent)
        }
        detector.onLocalSessionLifecycle = { [weak self] sessionId, issuedAt in
            self?.deduplicator.markHandled(sessionId: sessionId, issuedAt: issuedAt)
        }
        sendCurrentSnapshot(urgent: false)
    }

    func sendCurrentSnapshot(urgent: Bool) {
        guard let detector else { return }
        sendSnapshot(detector.makeSnapshot(), urgent: urgent)
    }

    func sendSnapshot(_ snapshot: WatchSessionSnapshot, urgent: Bool) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              let payload = snapshot.encodePayload() else {
            return
        }

        try? session.updateApplicationContext(payload)

        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }

        if urgent {
            session.transferUserInfo(payload)
        }
    }

    // MARK: - Command Handling

    private func handleIncomingPayload(_ payload: [String: Any], fromApplicationContext: Bool = false) {
        guard let command = WatchCommand.decodePayload(payload) else { return }

        if fromApplicationContext, let issuedAt = command.commandIssuedAt {
            // Avoid replaying stale applicationContext commands from a previous day on cold launch
            if Date().timeIntervalSince(issuedAt) > 10 * 60 {
                return
            }
        }

        guard deduplicator.shouldProcess(command) else { return }

        switch command {
        case .startSession(let sessionId, let issuedAt, let config):
            guard let detector, let alarmManager else { return }
            if detector.state.isActive && detector.sessionId == sessionId {
                return
            }
            detector.startSession(
                config: config,
                alarmManager: alarmManager,
                sessionId: sessionId,
                issuedAt: issuedAt
            )

        case .stopSession(let sessionId, _):
            guard let detector else { return }
            if sessionId == nil || detector.sessionId == nil || detector.sessionId == sessionId {
                detector.stopSession()
            }

        case .updateConfig(let config):
            detector?.updateConfig(config, notifyConnectivity: false)

        case .requestSync:
            sendCurrentSnapshot(urgent: false)

        case .snooze(let sessionId, _, let minutes):
            guard let detector else { return }
            if sessionId == nil || detector.sessionId == nil || detector.sessionId == sessionId {
                detector.snooze(minutes: minutes)
            }
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let reachable = session.isReachable
        let companionInstalled = session.isCompanionAppInstalled
        let receivedContext = session.receivedApplicationContext

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activationState = activationState
            self.isReachable = reachable
            self.isCompanionAppInstalled = companionInstalled

            if !receivedContext.isEmpty {
                self.handleIncomingPayload(receivedContext, fromApplicationContext: true)
            }
            self.sendCurrentSnapshot(urgent: false)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isReachable = reachable
            if reachable {
                self.sendCurrentSnapshot(urgent: false)
            }
        }
    }

    nonisolated func sessionCompanionStateDidChange(_ session: WCSession) {
        let companionInstalled = session.isCompanionAppInstalled
        Task { @MainActor [weak self] in
            self?.isCompanionAppInstalled = companionInstalled
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(message)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        Task { @MainActor [weak self] in
            guard let self else {
                replyHandler([:])
                return
            }
            self.handleIncomingPayload(message)
            let reply = self.detector?.makeSnapshot().encodePayload() ?? [:]
            replyHandler(reply)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(applicationContext, fromApplicationContext: true)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(userInfo)
        }
    }
}
