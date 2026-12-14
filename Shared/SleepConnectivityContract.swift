import Foundation

public enum WatchCommand: Codable, Equatable, Sendable {
    case startSession(sessionId: UUID, issuedAt: Date, config: SleepConfig)
    case stopSession(sessionId: UUID?, issuedAt: Date)
    case updateConfig(SleepConfig)
    case requestSync
    case snooze(sessionId: UUID?, issuedAt: Date, minutes: Int)

    public static let payloadKey = "watchCommandData"

    public var commandSessionId: UUID? {
        switch self {
        case .startSession(let sessionId, _, _):
            return sessionId
        case .stopSession(let sessionId, _), .snooze(let sessionId, _, _):
            return sessionId
        case .updateConfig, .requestSync:
            return nil
        }
    }

    public var commandIssuedAt: Date? {
        switch self {
        case .startSession(_, let issuedAt, _),
             .stopSession(_, let issuedAt),
             .snooze(_, let issuedAt, _):
            return issuedAt
        case .updateConfig, .requestSync:
            return nil
        }
    }

    public func encodePayload() -> [String: Any]? {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(self) else { return nil }
        return [Self.payloadKey: data]
    }

    public static func decodePayload(_ payload: [String: Any]) -> WatchCommand? {
        guard let data = payload[Self.payloadKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchCommand.self, from: data)
    }
}

public struct WatchSessionSnapshot: Codable, Equatable, Sendable {
    public static let payloadKey = "watchSessionSnapshotData"

    public var sessionId: UUID?
    public var issuedAt: Date
    public var phase: SleepPhaseState
    public var config: SleepConfig
    public var sensorMode: SensorCapabilityMode
    public var healthKitStatus: HealthKitStatus
    public var sleepProgress: Double
    public var sleepOnsetDate: Date?
    public var targetWakeDate: Date?
    public var wakeWindowStartDate: Date?
    public var currentBPM: Double
    public var movementLevel: Double
    public var statusDetail: String
    public var updatedAt: Date

    public init(
        sessionId: UUID? = nil,
        issuedAt: Date = Date(),
        phase: SleepPhaseState = .idle,
        config: SleepConfig = SleepConfig(),
        sensorMode: SensorCapabilityMode = .coreMotionFallback,
        healthKitStatus: HealthKitStatus = .checking,
        sleepProgress: Double = 0,
        sleepOnsetDate: Date? = nil,
        targetWakeDate: Date? = nil,
        wakeWindowStartDate: Date? = nil,
        currentBPM: Double = 0,
        movementLevel: Double = 0,
        statusDetail: String = "",
        updatedAt: Date = Date()
    ) {
        self.sessionId = sessionId
        self.issuedAt = issuedAt
        self.phase = phase
        self.config = config
        self.sensorMode = sensorMode
        self.healthKitStatus = healthKitStatus
        self.sleepProgress = sleepProgress
        self.sleepOnsetDate = sleepOnsetDate
        self.targetWakeDate = targetWakeDate
        self.wakeWindowStartDate = wakeWindowStartDate
        self.currentBPM = currentBPM
        self.movementLevel = movementLevel
        self.statusDetail = statusDetail
        self.updatedAt = updatedAt
    }

    public func encodePayload() -> [String: Any]? {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(self) else { return nil }
        return [Self.payloadKey: data]
    }

    public static func decodePayload(_ payload: [String: Any]) -> WatchSessionSnapshot? {
        guard let data = payload[Self.payloadKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSessionSnapshot.self, from: data)
    }
}

public struct CommandDeduplicator: Sendable {
    private static let maxTrackedIds = 64

    private var processedStartOrder: [UUID] = []
    private var processedStartIds: Set<UUID> = []
    private var stoppedSessionOrder: [UUID] = []
    private var stoppedSessionIds: Set<UUID> = []

    public private(set) var lastCommandTimestamp: Date?
    public private(set) var lastStopTimestamp: Date?
    public private(set) var lastSnapshotUpdatedAt: Date?

    public init() {}

    public mutating func shouldProcess(_ command: WatchCommand) -> Bool {
        switch command {
        case .startSession(let sessionId, let issuedAt, _):
            if processedStartIds.contains(sessionId) || stoppedSessionIds.contains(sessionId) {
                return false
            }
            if let lastStop = lastStopTimestamp, issuedAt < lastStop {
                return false
            }
            if let lastCmd = lastCommandTimestamp, issuedAt < lastCmd {
                return false
            }
            recordStartId(sessionId)
            updateLastCommandTimestamp(issuedAt)
            return true

        case .stopSession(let sessionId, let issuedAt):
            if let sessionId, stoppedSessionIds.contains(sessionId) {
                return false
            }
            if let lastStop = lastStopTimestamp, issuedAt < lastStop {
                return false
            }
            if let lastCmd = lastCommandTimestamp, issuedAt < lastCmd {
                return false
            }
            if let sessionId {
                recordStopId(sessionId)
            }
            lastStopTimestamp = issuedAt
            updateLastCommandTimestamp(issuedAt)
            return true

        case .snooze(_, let issuedAt, _):
            if let lastStop = lastStopTimestamp, issuedAt < lastStop {
                return false
            }
            if let lastCmd = lastCommandTimestamp, issuedAt < lastCmd {
                return false
            }
            updateLastCommandTimestamp(issuedAt)
            return true

        case .updateConfig, .requestSync:
            return true
        }
    }

    public mutating func shouldProcessSnapshot(_ snapshot: WatchSessionSnapshot) -> Bool {
        if let lastStop = lastStopTimestamp {
            if snapshot.phase == .idle {
                if snapshot.updatedAt < lastStop {
                    return false
                }
            } else {
                if snapshot.issuedAt < lastStop || snapshot.updatedAt < lastStop {
                    return false
                }
                if let sessionId = snapshot.sessionId, stoppedSessionIds.contains(sessionId) {
                    return false
                }
            }
        }
        if let lastUpdated = lastSnapshotUpdatedAt, snapshot.updatedAt < lastUpdated {
            return false
        }
        lastSnapshotUpdatedAt = snapshot.updatedAt
        return true
    }

    public mutating func markHandled(sessionId: UUID, issuedAt: Date) {
        recordStartId(sessionId)
        updateLastCommandTimestamp(issuedAt)
    }

    public mutating func reset() {
        processedStartOrder.removeAll()
        processedStartIds.removeAll()
        stoppedSessionOrder.removeAll()
        stoppedSessionIds.removeAll()
        lastCommandTimestamp = nil
        lastStopTimestamp = nil
        lastSnapshotUpdatedAt = nil
    }

    private mutating func updateLastCommandTimestamp(_ timestamp: Date) {
        if let current = lastCommandTimestamp {
            lastCommandTimestamp = max(current, timestamp)
        } else {
            lastCommandTimestamp = timestamp
        }
    }

    private mutating func recordStartId(_ id: UUID) {
        processedStartIds.insert(id)
        processedStartOrder.append(id)
        if processedStartOrder.count > Self.maxTrackedIds {
            let evicted = processedStartOrder.removeFirst()
            processedStartIds.remove(evicted)
        }
    }

    private mutating func recordStopId(_ id: UUID) {
        stoppedSessionIds.insert(id)
        stoppedSessionOrder.append(id)
        if stoppedSessionOrder.count > Self.maxTrackedIds {
            let evicted = stoppedSessionOrder.removeFirst()
            stoppedSessionIds.remove(evicted)
        }
    }
}
