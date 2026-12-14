import Foundation
import XCTest

final class SleepOnsetEngineTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeUTCDate(
        year: Int = 2026,
        month: Int = 3,
        day: Int = 10,
        hour: Int = 23,
        minute: Int = 0,
        second: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return components.date!
    }

    // MARK: - Onset Detection (Stillness Alone, Calm HR, Supportive HR)

    func testStillnessAloneWithoutHeartRateConfirmsOnsetAndStartsNapTimerFromOnset() {
        let sessionStart = makeUTCDate(hour: 14, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nap,
            napDurationMinutes: 20,
            onsetStillnessSeconds: 120
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        XCTAssertEqual(engine.state, .waitingForSleep)

        // User moves for the first 30s before becoming still.
        for step in stride(from: 0.0, to: 30.0, by: 0.5) {
            let state = engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.08,
                heartRateBPM: nil
            ))
            XCTAssertEqual(state, .waitingForSleep)
        }

        let stillnessStart = sessionStart.addingTimeInterval(30.0)
        // Stillness begins at t = 30s; 119.5s of stillness is not yet confirmed.
        for step in stride(from: 0.0, through: 119.5, by: 0.5) {
            let state = engine.process(sample: SampleInput(
                timestamp: stillnessStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: nil
            ))
            XCTAssertEqual(state, .waitingForSleep)
        }

        // At 120.0s of continuous stillness (t = 150s), sleep onset confirms retroactively at stillnessStart.
        let confirmState = engine.process(sample: SampleInput(
            timestamp: stillnessStart.addingTimeInterval(120.0),
            movementLevel: 0.01,
            heartRateBPM: nil
        ))

        XCTAssertEqual(confirmState, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, stillnessStart)
        XCTAssertNotEqual(engine.sleepOnsetDate, sessionStart)
        XCTAssertEqual(
            engine.targetWakeDate,
            stillnessStart.addingTimeInterval(20 * 60),
            "Nap timer must start from retroactive sleepOnsetDate, not sessionStartDate"
        )
    }

    func testAlreadyLowCalmHeartRateDoesNotDeadlockOnset() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 90,
            numberOfCycles: 5,
            onsetStillnessSeconds: 100
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // User starts calm at 60 BPM and drops only 1 BPM (59 BPM > 60 * 0.96 = 57.6).
        // Engine must still confirm sleep onset via sustained stillness instead of deadlocking.
        for step in stride(from: 0.0, through: 30.0, by: 1.0) {
            engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.005,
                heartRateBPM: 60
            ))
        }

        for step in stride(from: 31.0, to: 100.0, by: 1.0) {
            let state = engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.005,
                heartRateBPM: 59
            ))
            XCTAssertEqual(state, .waitingForSleep)
        }

        let finalState = engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(100.0),
            movementLevel: 0.005,
            heartRateBPM: 59
        ))
        XCTAssertEqual(finalState, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, sessionStart)
    }

    func testSupportiveHeartRateDropAcceleratesOnsetBy20Percent() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            onsetStillnessSeconds: 100
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // Establish a 75 BPM baseline over the first 30 seconds while still.
        for step in stride(from: 0.0, through: 30.0, by: 1.0) {
            let state = engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: 75
            ))
            XCTAssertEqual(state, .waitingForSleep)
        }
        XCTAssertEqual(engine.baselineBPM, 75, accuracy: 0.01)

        // Drop HR to 70 BPM (<= 75 * 0.96 = 72) -> effectiveRequired becomes 80s (20% faster).
        for step in stride(from: 31.0, to: 80.0, by: 1.0) {
            let state = engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: 70
            ))
            XCTAssertEqual(state, .waitingForSleep)
        }

        let confirmedState = engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(80.0),
            movementLevel: 0.01,
            heartRateBPM: 70
        ))
        XCTAssertEqual(confirmedState, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, sessionStart)
    }

    // MARK: - Movement Decay & HR Spike Blocking

    func testMovementDecaysAndResetsStillnessAndUpdatesRetroactiveOnset() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(mode: .nap, napDurationMinutes: 20, onsetStillnessSeconds: 60)
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // Accumulate 20s of stillness.
        for step in stride(from: 0.0, through: 20.0, by: 1.0) {
            engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01
            ))
        }
        XCTAssertEqual(engine.stillnessDuration, 20.0, accuracy: 0.001)
        XCTAssertEqual(engine.stillnessStartDate, sessionStart)

        // 1s of movement decays stillness by 6.0s -> 14.0s remaining.
        engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(21.0),
            movementLevel: 0.06
        ))
        XCTAssertEqual(engine.stillnessDuration, 14.0, accuracy: 0.001)
        XCTAssertEqual(engine.stillnessStartDate, sessionStart)

        // 3 more seconds of movement decays 14.0 - 18.0 -> 0s and clears stillnessStartDate.
        for step in 22...24 {
            engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(Double(step)),
                movementLevel: 0.06
            ))
        }
        XCTAssertEqual(engine.stillnessDuration, 0.0, accuracy: 0.001)
        XCTAssertNil(engine.stillnessStartDate)

        // New stillness begins at t = 25s -> confirms at t = 85s with sleepOnsetDate == t25.
        let newStillnessStart = sessionStart.addingTimeInterval(25.0)
        for step in stride(from: 0.0, through: 60.0, by: 1.0) {
            engine.process(sample: SampleInput(
                timestamp: newStillnessStart.addingTimeInterval(step),
                movementLevel: 0.01
            ))
        }

        XCTAssertEqual(engine.state, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, newStillnessStart)
    }

    func testHeartRateSpikeBlocksFalseOnsetUntilCalm() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(mode: .nap, napDurationMinutes: 20, onsetStillnessSeconds: 60)
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // Establish 60 BPM baseline during first 35s.
        for step in stride(from: 0.0, through: 35.0, by: 1.0) {
            engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: 60
            ))
        }
        XCTAssertEqual(engine.baselineBPM, 60, accuracy: 0.01)

        // Reach 59s calmly, then spike HR to 75 BPM (> 60 * 1.15 = 69) past 60s threshold.
        for step in stride(from: 36.0, through: 59.0, by: 1.0) {
            engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: 60
            ))
        }

        for step in stride(from: 60.0, through: 70.0, by: 1.0) {
            let state = engine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01,
                heartRateBPM: 75
            ))
            XCTAssertEqual(state, .waitingForSleep, "HR spike > 1.15 * baseline must block onset")
        }

        // Once HR returns to calm (60 BPM), onset confirms on the next still sample.
        let calmState = engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(71.0),
            movementLevel: 0.01,
            heartRateBPM: 60
        ))
        XCTAssertEqual(calmState, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, sessionStart)
    }

    // MARK: - Wall-Clock dt Equivalence (Live 2 Hz vs Irregular/Historical Batch)

    func testDtBasedWallClockEquivalenceBetweenLiveStreamAndHistoricalBatch() {
        let sessionStart = makeUTCDate(hour: 22, minute: 30, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 90,
            numberOfCycles: 5,
            onsetStillnessSeconds: 150
        )

        // Live 2 Hz stream: 20s movement, then stillness from t=20s onward.
        let liveEngine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        liveEngine.start(at: sessionStart)
        for step in stride(from: 0.0, to: 20.0, by: 0.5) {
            liveEngine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.08
            ))
        }
        for step in stride(from: 20.0, through: 170.0, by: 0.5) {
            liveEngine.process(sample: SampleInput(
                timestamp: sessionStart.addingTimeInterval(step),
                movementLevel: 0.01
            ))
        }

        // Historical irregular batched samples (provided out of order, intervals <= 60s).
        let historicalEngine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        historicalEngine.start(at: sessionStart)
        let historicalSamples = [
            SampleInput(timestamp: sessionStart.addingTimeInterval(170.0), movementLevel: 0.01),
            SampleInput(timestamp: sessionStart.addingTimeInterval(85.0), movementLevel: 0.01),
            SampleInput(timestamp: sessionStart.addingTimeInterval(20.0), movementLevel: 0.01),
            SampleInput(timestamp: sessionStart.addingTimeInterval(0.0), movementLevel: 0.08),
            SampleInput(timestamp: sessionStart.addingTimeInterval(125.0), movementLevel: 0.01),
            SampleInput(timestamp: sessionStart.addingTimeInterval(10.0), movementLevel: 0.08),
            SampleInput(timestamp: sessionStart.addingTimeInterval(50.0), movementLevel: 0.01)
        ]
        historicalEngine.processHistoricalSamples(historicalSamples)

        XCTAssertEqual(liveEngine.state, .sleeping)
        XCTAssertEqual(historicalEngine.state, .sleeping)
        XCTAssertEqual(liveEngine.sleepOnsetDate, sessionStart.addingTimeInterval(20.0))
        XCTAssertEqual(historicalEngine.sleepOnsetDate, liveEngine.sleepOnsetDate)
        XCTAssertEqual(historicalEngine.targetWakeDate, liveEngine.targetWakeDate)
        XCTAssertEqual(historicalEngine.wakeWindowStartDate, liveEngine.wakeWindowStartDate)
    }

    // MARK: - Wake Window, Alarm Priority & Snooze

    func testJumpingPastOptimalWakeDateTransitionsImmediatelyToAlarming() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 60,
            numberOfCycles: 2,
            smartWakeWindowMinutes: 20,
            onsetStillnessSeconds: 10
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // Confirm onset at t = 0..10s -> wakeWindowStart = 100m, optimalWake = 120m.
        engine.process(sample: SampleInput(timestamp: sessionStart, movementLevel: 0.01))
        let sleepingState = engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(10.0),
            movementLevel: 0.01
        ))
        XCTAssertEqual(sleepingState, .sleeping)

        // Jump straight past optimalWakeDate (e.g. 125m after onset) -> must go directly to .alarming, NOT .wakeWindow.
        let jumpedState = engine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(125 * 60),
            movementLevel: 0.005
        ))
        XCTAssertEqual(jumpedState, .alarming)
        XCTAssertEqual(engine.remainingSeconds, 0)
    }

    func testWakeWindowTriggersAlarmOnLightSleepMotionOrSustainedHR() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 60,
            numberOfCycles: 1,
            smartWakeWindowMinutes: 15,
            onsetStillnessSeconds: 10
        )

        // Case 1: Light sleep motion > 0.045 in wakeWindow triggers .alarming.
        let motionEngine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        motionEngine.start(at: sessionStart)
        motionEngine.process(sample: SampleInput(timestamp: sessionStart, movementLevel: 0.01))
        motionEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(10), movementLevel: 0.01))

        let windowState = motionEngine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(46 * 60),
            movementLevel: 0.02
        ))
        XCTAssertEqual(windowState, .wakeWindow)

        let alarmByMotion = motionEngine.process(sample: SampleInput(
            timestamp: sessionStart.addingTimeInterval(47 * 60),
            movementLevel: 0.05
        ))
        XCTAssertEqual(alarmByMotion, .alarming)

        // Case 2: Sustained HR >= 0.98 * baseline (2 consecutive samples) triggers .alarming; single sample does not.
        let hrEngine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        hrEngine.start(at: sessionStart)
        hrEngine.process(sample: SampleInput(timestamp: sessionStart, movementLevel: 0.01, heartRateBPM: 60))
        hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(10), movementLevel: 0.01, heartRateBPM: 60))

        XCTAssertEqual(
            hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(46 * 60), movementLevel: 0.01, heartRateBPM: 55)),
            .wakeWindow
        )
        // First sample >= 60 * 0.98 (58.8) stays in .wakeWindow.
        XCTAssertEqual(
            hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(47 * 60), movementLevel: 0.01, heartRateBPM: 59)),
            .wakeWindow
        )
        // Drop back below resets consecutive counter.
        XCTAssertEqual(
            hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(48 * 60), movementLevel: 0.01, heartRateBPM: 55)),
            .wakeWindow
        )
        // Two consecutive samples >= 58.8 trigger .alarming.
        XCTAssertEqual(
            hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(49 * 60), movementLevel: 0.01, heartRateBPM: 59)),
            .wakeWindow
        )
        XCTAssertEqual(
            hrEngine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(50 * 60), movementLevel: 0.01, heartRateBPM: 60)),
            .alarming
        )
    }

    func testSnoozeTransitionsAlarmingToSleepingPreservesOnsetAndReAlarmsAfter5Minutes() {
        let sessionStart = makeUTCDate(hour: 14, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nap,
            napDurationMinutes: 20,
            onsetStillnessSeconds: 10
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)

        // Non-alarming snooze is a no-op.
        engine.snooze(minutes: 5, at: sessionStart)
        XCTAssertEqual(engine.state, .waitingForSleep)

        engine.process(sample: SampleInput(timestamp: sessionStart, movementLevel: 0.01))
        engine.process(sample: SampleInput(timestamp: sessionStart.addingTimeInterval(10), movementLevel: 0.01))
        XCTAssertEqual(engine.state, .sleeping)

        let originalWake = sessionStart.addingTimeInterval(20 * 60)
        XCTAssertEqual(engine.process(sample: SampleInput(timestamp: originalWake, movementLevel: 0.01)), .alarming)

        // Snooze 5 minutes at originalWake.
        engine.snooze(minutes: 5, at: originalWake)
        XCTAssertEqual(engine.state, .sleeping)
        XCTAssertEqual(engine.sleepOnsetDate, sessionStart)
        XCTAssertEqual(engine.targetWakeDate, originalWake.addingTimeInterval(300))
        XCTAssertEqual(engine.wakeWindowStartDate, originalWake.addingTimeInterval(300))
        XCTAssertEqual(engine.remainingSeconds, 300)

        // Before 5 minutes elapses, stays .sleeping even with motion (nap snooze has no wakeWindow).
        XCTAssertEqual(
            engine.process(sample: SampleInput(timestamp: originalWake.addingTimeInterval(299), movementLevel: 0.08)),
            .sleeping
        )
        XCTAssertEqual(engine.remainingSeconds, 1)

        // At exactly 5 minutes, re-triggers .alarming.
        XCTAssertEqual(
            engine.process(sample: SampleInput(timestamp: originalWake.addingTimeInterval(300), movementLevel: 0.01)),
            .alarming
        )
    }

    func testForceAlarmWhileWaitingForSleepThenSnoozeStaysSleepingUntilReAlarm() {
        let sessionStart = makeUTCDate(hour: 23, minute: 0, second: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 90,
            numberOfCycles: 5,
            onsetStillnessSeconds: 150
        )
        let engine = SleepOnsetEngine(config: config, calendar: utcCalendar)
        engine.start(at: sessionStart)
        XCTAssertEqual(engine.state, .waitingForSleep)

        let forcedAt = sessionStart.addingTimeInterval(30)
        engine.forceAlarm(at: forcedAt)
        XCTAssertEqual(engine.state, .alarming)
        XCTAssertEqual(engine.sleepOnsetDate, sessionStart)
        XCTAssertNotNil(engine.wakePlan)
        XCTAssertEqual(engine.remainingSeconds, 0)

        engine.snooze(minutes: 5, at: forcedAt)
        XCTAssertEqual(engine.state, .sleeping)
        XCTAssertEqual(engine.targetWakeDate, forcedAt.addingTimeInterval(300))
        XCTAssertEqual(engine.remainingSeconds, 300)

        // Samples prior to +300s must keep .sleeping (never revert to .waitingForSleep).
        XCTAssertEqual(
            engine.process(sample: SampleInput(timestamp: forcedAt.addingTimeInterval(60), movementLevel: 0.08)),
            .sleeping
        )
        XCTAssertEqual(engine.remainingSeconds, 240)

        XCTAssertEqual(
            engine.process(sample: SampleInput(timestamp: forcedAt.addingTimeInterval(299), movementLevel: 0.01)),
            .sleeping
        )
        XCTAssertEqual(engine.remainingSeconds, 1)

        // At +300s, alarm re-triggers.
        XCTAssertEqual(
            engine.process(sample: SampleInput(timestamp: forcedAt.addingTimeInterval(300), movementLevel: 0.01)),
            .alarming
        )
    }

    // MARK: - Synchronous Start/Stop/Start Cycle

    func testSynchronousStartStopStartClearsAllStaleState() {
        let t0 = makeUTCDate(hour: 22, minute: 0, second: 0)
        let engine = SleepOnsetEngine(
            config: SleepConfig(mode: .nap, napDurationMinutes: 15, onsetStillnessSeconds: 10),
            calendar: utcCalendar
        )

        engine.start(at: t0)
        engine.process(sample: SampleInput(timestamp: t0, movementLevel: 0.01, heartRateBPM: 68))
        engine.process(sample: SampleInput(timestamp: t0.addingTimeInterval(10), movementLevel: 0.01, heartRateBPM: 68))
        XCTAssertEqual(engine.state, .sleeping)
        XCTAssertNotNil(engine.sleepOnsetDate)
        XCTAssertNotNil(engine.wakePlan)
        XCTAssertGreaterThan(engine.baselineBPM, 0)

        engine.stop()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertNil(engine.sessionStartDate)
        XCTAssertNil(engine.sleepOnsetDate)
        XCTAssertNil(engine.wakePlan)
        XCTAssertEqual(engine.currentBPM, 0)
        XCTAssertEqual(engine.baselineBPM, 0)
        XCTAssertEqual(engine.sleepProgress, 0)
        XCTAssertEqual(engine.stillnessDuration, 0)
        XCTAssertNil(engine.stillnessStartDate)
        XCTAssertEqual(engine.remainingSeconds, 0)

        let t1 = makeUTCDate(hour: 23, minute: 0, second: 0)
        let newConfig = SleepConfig(mode: .nightCycle, cycleDurationMinutes: 90, numberOfCycles: 5, onsetStillnessSeconds: 30)
        engine.start(at: t1, config: newConfig)

        XCTAssertEqual(engine.state, .waitingForSleep)
        XCTAssertEqual(engine.sessionStartDate, t1)
        XCTAssertEqual(engine.config, newConfig)
        XCTAssertNil(engine.sleepOnsetDate)
        XCTAssertNil(engine.wakePlan)
        XCTAssertEqual(engine.baselineBPM, 0)
        XCTAssertEqual(engine.stillnessDuration, 0)
        XCTAssertEqual(engine.sleepProgress, 0)
    }
}
