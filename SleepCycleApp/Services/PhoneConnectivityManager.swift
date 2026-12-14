import Foundation
import WatchConnectivity

@MainActor
final class PhoneConnectivityManager: NSObject, ObservableObject {
    @Published private(set) var isSupported: Bool = WCSession.isSupported()
    @Published private(set) var activationState: WCSessionActivationState = .notActivated
    @Published private(set) var isPaired: Bool = false
    @Published private(set) var isWatchAppInstalled: Bool = false
    @Published private(set) var isReachable: Bool = false
    @Published private(set) var lastSnapshot: WatchSessionSnapshot?
    @Published private(set) var lastSyncDate: Date?

    var hasWatchAuthority: Bool {
        isSupported && activationState == .activated && isPaired && isWatchAppInstalled
    }

    var onSnapshotReceived: ((WatchSessionSnapshot) -> Void)?
    var onWatchStateChanged: (() -> Void)?

    private var deduplicator = CommandDeduplicator()

    override init() {
        super.init()
        activateSessionIfSupported()
    }

    func activateSessionIfSupported() {
        guard WCSession.isSupported() else {
            isSupported = false
            return
        }
        isSupported = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        refreshSessionState(from: session)
    }

    func send(_ command: WatchCommand) {
        _ = deduplicator.shouldProcess(command)

        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            session.activate()
            return
        }
        guard let payload = command.encodePayload() else { return }

        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }

        switch command {
        case .startSession, .stopSession, .snooze, .updateConfig:
            try? session.updateApplicationContext(payload)
        case .requestSync:
            break
        }

        switch command {
        case .startSession, .stopSession, .snooze:
            session.transferUserInfo(payload)
        case .updateConfig, .requestSync:
            break
        }
    }

    func requestSyncIfPossible() {
        guard hasWatchAuthority else { return }
        send(.requestSync)
    }

    func resetDeduplicator() {
        deduplicator.reset()
    }

    private func refreshSessionState(from session: WCSession) {
        activationState = session.activationState
        isPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isReachable = session.isReachable
    }

    private func handleIncomingPayload(_ payload: [String: Any]) {
        guard let snapshot = WatchSessionSnapshot.decodePayload(payload) else { return }
        guard deduplicator.shouldProcessSnapshot(snapshot) else { return }

        lastSnapshot = snapshot
        lastSyncDate = Date()
        onSnapshotReceived?(snapshot)
    }
}

extension PhoneConnectivityManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionState(from: session)
            if !context.isEmpty {
                self.handleIncomingPayload(context)
            }
            self.onWatchStateChanged?()
            self.requestSyncIfPossible()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionState(from: session)
            self.onWatchStateChanged?()
        }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionState(from: WCSession.default)
            self.onWatchStateChanged?()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionState(from: session)
            self.onWatchStateChanged?()
            self.requestSyncIfPossible()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshSessionState(from: session)
            self.onWatchStateChanged?()
            if session.isReachable {
                self.requestSyncIfPossible()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(applicationContext)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            self?.handleIncomingPayload(userInfo)
        }
    }
}
