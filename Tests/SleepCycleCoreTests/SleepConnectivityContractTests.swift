import Foundation
import XCTest

final class SleepConnectivityContractTests: XCTestCase {
    // MARK: - Codable & Payload Round-Trip

    func testWatchCommandJSONAndPayloadRoundTripForAllCases() throws {
        let sessionId = UUID()
        let issuedAt = Date(timeIntervalSince1970: 1_773_000_000)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 75,
            numberOfCycles: 5,
            smartWakeWindowMinutes: 15,
            targetWakeHour: 6,
            targetWakeMinute: 30,
            napDurationMinutes: 25,
            onsetStillnessSeconds: 150
        )

        let commands: [WatchCommand] = [
            .startSession(sessionId: sessionId, issuedAt: issuedAt, config: config),
            .stopSession(sessionId: sessionId, issuedAt: issuedAt.addingTimeInterval(60)),
            .stopSession(sessionId: nil, issuedAt: issuedAt.addingTimeInterval(120)),
            .updateConfig(config),
            .requestSync,
            .snooze(sessionId: sessionId, issuedAt: issuedAt.addingTimeInterval(3600), minutes: 5)
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for command in commands {
            let jsonData = try encoder.encode(command)
            let decodedFromJSON = try decoder.decode(WatchCommand.self, from: jsonData)
            XCTAssertEqual(decodedFromJSON, command)

            let payload = try XCTUnwrap(command.encodePayload())
            let decodedFromPayload = WatchCommand.decodePayload(payload)
            XCTAssertEqual(decodedFromPayload, command)
        }
    }

    func testWatchSessionSnapshotJSONAndPayloadRoundTrip() throws {
        let sessionId = UUID()
        let issuedAt = Date(timeIntervalSince1970: 1_773_000_000)
        let onset = issuedAt.addingTimeInterval(150)
        let wake = onset.addingTimeInterval(20 * 60)
        let updatedAt = onset.addingTimeInterval(300)

        let snapshot = WatchSessionSnapshot(
            sessionId: sessionId,
            issuedAt: issuedAt,
            phase: .sleeping,
            config: SleepConfig(mode: .nap, napDurationMinutes: 20),
            sensorMode: .coreMotionFallback,
            healthKitStatus: .missingEntitlementSideload,
            sleepProgress: 1.0,
            sleepOnsetDate: onset,
            targetWakeDate: wake,
            wakeWindowStartDate: wake,
            currentBPM: 58.5,
            movementLevel: 0.008,
            statusDetail: "Sieste en cours (20 min)",
            updatedAt: updatedAt
        )

        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WatchSessionSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)

        let payload = try XCTUnwrap(snapshot.encodePayload())
        let decodedPayload = WatchSessionSnapshot.decodePayload(payload)
        XCTAssertEqual(decodedPayload, snapshot)
    }

    // MARK: - CommandDeduplicator

    func testCommandDeduplicatorRejectsDuplicateSessionIdAndStaleTimestamps() {
        var deduplicator = CommandDeduplicator()
        let t0 = Date(timeIntervalSince1970: 1_773_000_000)
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        let config = SleepConfig()

        // First start succeeds.
        XCTAssertTrue(deduplicator.shouldProcess(.startSession(sessionId: id1, issuedAt: t0, config: config)))
        // Duplicate sessionId rejected (even with later timestamp).
        XCTAssertFalse(deduplicator.shouldProcess(.startSession(sessionId: id1, issuedAt: t0.addingTimeInterval(5), config: config)))

        // Stale new sessionId predating lastCommandTimestamp rejected.
        XCTAssertFalse(deduplicator.shouldProcess(.startSession(sessionId: id2, issuedAt: t0.addingTimeInterval(-10), config: config)))

        // Stop at t0 + 100 succeeds.
        XCTAssertTrue(deduplicator.shouldProcess(.stopSession(sessionId: id1, issuedAt: t0.addingTimeInterval(100))))
        // Duplicate stop for same sessionId rejected.
        XCTAssertFalse(deduplicator.shouldProcess(.stopSession(sessionId: id1, issuedAt: t0.addingTimeInterval(110))))

        // Stale start command predating lastStopTimestamp rejected.
        XCTAssertFalse(deduplicator.shouldProcess(.startSession(sessionId: id2, issuedAt: t0.addingTimeInterval(50), config: config)))

        // Stale snooze predating lastStopTimestamp rejected.
        XCTAssertFalse(deduplicator.shouldProcess(.snooze(sessionId: id1, issuedAt: t0.addingTimeInterval(90), minutes: 5)))

        // Newer start command after lastStopTimestamp accepted.
        XCTAssertTrue(deduplicator.shouldProcess(.startSession(sessionId: id3, issuedAt: t0.addingTimeInterval(200), config: config)))
        // Newer snooze accepted.
        XCTAssertTrue(deduplicator.shouldProcess(.snooze(sessionId: id3, issuedAt: t0.addingTimeInterval(300), minutes: 5)))
        // Config update and requestSync always accepted.
        XCTAssertTrue(deduplicator.shouldProcess(.updateConfig(config)))
        XCTAssertTrue(deduplicator.shouldProcess(.requestSync))
    }

    func testCommandDeduplicatorSnapshotFilteringAndReset() {
        var deduplicator = CommandDeduplicator()
        let t0 = Date(timeIntervalSince1970: 1_773_000_000)
        let stoppedId = UUID()
        let activeId = UUID()

        XCTAssertTrue(deduplicator.shouldProcess(.startSession(sessionId: stoppedId, issuedAt: t0, config: SleepConfig())))
        XCTAssertTrue(deduplicator.shouldProcess(.stopSession(sessionId: stoppedId, issuedAt: t0.addingTimeInterval(60))))

        // Active snapshot issued before stop must be rejected.
        let staleActiveSnapshot = WatchSessionSnapshot(
            sessionId: stoppedId,
            issuedAt: t0,
            phase: .waitingForSleep,
            updatedAt: t0.addingTimeInterval(70)
        )
        XCTAssertFalse(deduplicator.shouldProcessSnapshot(staleActiveSnapshot))

        // Active snapshot for stopped sessionId even with newer timestamps must be rejected.
        let zombieSnapshot = WatchSessionSnapshot(
            sessionId: stoppedId,
            issuedAt: t0.addingTimeInterval(65),
            phase: .sleeping,
            updatedAt: t0.addingTimeInterval(75)
        )
        XCTAssertFalse(deduplicator.shouldProcessSnapshot(zombieSnapshot))

        // Idle snapshot before lastStopTimestamp is rejected; at/after lastStopTimestamp is accepted.
        let staleIdle = WatchSessionSnapshot(
            sessionId: nil,
            issuedAt: t0,
            phase: .idle,
            updatedAt: t0.addingTimeInterval(59)
        )
        XCTAssertFalse(deduplicator.shouldProcessSnapshot(staleIdle))

        let validIdle = WatchSessionSnapshot(
            sessionId: nil,
            issuedAt: t0,
            phase: .idle,
            updatedAt: t0.addingTimeInterval(60)
        )
        XCTAssertTrue(deduplicator.shouldProcessSnapshot(validIdle))

        // Newer active session snapshot accepted, then out-of-order older updatedAt rejected.
        let newSessionSnap = WatchSessionSnapshot(
            sessionId: activeId,
            issuedAt: t0.addingTimeInterval(100),
            phase: .waitingForSleep,
            updatedAt: t0.addingTimeInterval(120)
        )
        XCTAssertTrue(deduplicator.shouldProcessSnapshot(newSessionSnap))

        let outOfOrderSnap = WatchSessionSnapshot(
            sessionId: activeId,
            issuedAt: t0.addingTimeInterval(100),
            phase: .waitingForSleep,
            updatedAt: t0.addingTimeInterval(115)
        )
        XCTAssertFalse(deduplicator.shouldProcessSnapshot(outOfOrderSnap))

        // Reset clears tracked state so previously seen IDs/timestamps are accepted again.
        deduplicator.reset()
        XCTAssertTrue(deduplicator.shouldProcess(.startSession(sessionId: stoppedId, issuedAt: t0, config: SleepConfig())))
    }

    func testCommandDeduplicatorMarkHandledRejectsDuplicateAndOlderStartSessionCommands() {
        var deduplicator = CommandDeduplicator()
        let t0 = Date(timeIntervalSince1970: 1_773_000_000)
        let handledId = UUID()
        let olderNewId = UUID()
        let newerNewId = UUID()
        let config = SleepConfig()

        deduplicator.markHandled(sessionId: handledId, issuedAt: t0)

        // Duplicate sessionId (even with a newer issuedAt) must be rejected.
        XCTAssertFalse(
            deduplicator.shouldProcess(
                .startSession(sessionId: handledId, issuedAt: t0.addingTimeInterval(15), config: config)
            )
        )

        // Distinct sessionId with an older issuedAt must be rejected.
        XCTAssertFalse(
            deduplicator.shouldProcess(
                .startSession(sessionId: olderNewId, issuedAt: t0.addingTimeInterval(-5), config: config)
            )
        )

        // Distinct sessionId with a newer issuedAt is accepted.
        XCTAssertTrue(
            deduplicator.shouldProcess(
                .startSession(sessionId: newerNewId, issuedAt: t0.addingTimeInterval(30), config: config)
            )
        )
    }
}
