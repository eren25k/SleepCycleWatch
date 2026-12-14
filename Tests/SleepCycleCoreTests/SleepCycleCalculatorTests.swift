import Foundation
import XCTest

final class SleepCycleCalculatorTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeUTCDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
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

    // MARK: - Nap Mode

    func testNapModeUsesUserSelectableDurationStrictlyFromOnset() {
        let onset = makeUTCDate(year: 2026, month: 3, day: 10, hour: 14, minute: 12, second: 30)

        for napMinutes in [5, 20, 45, 90, 120] {
            let config = SleepConfig(
                mode: .nap,
                cycleDurationMinutes: 90,
                numberOfCycles: 5,
                smartWakeWindowMinutes: 20,
                napDurationMinutes: napMinutes
            )

            let plan = SleepCycleCalculator.computeWakePlan(
                onset: onset,
                config: config,
                calendar: utcCalendar
            )

            let expectedWake = onset.addingTimeInterval(TimeInterval(napMinutes * 60))
            XCTAssertEqual(plan.sleepOnsetDate, onset)
            XCTAssertEqual(plan.optimalWakeDate, expectedWake, "Nap wake date must equal onset + \(napMinutes) min")
            XCTAssertEqual(plan.wakeWindowStartDate, plan.optimalWakeDate, "Nap mode must not create a pre-wake window")
            XCTAssertEqual(plan.plannedCycles, 0)
            XCTAssertTrue(plan.cycleEndDates.isEmpty)
        }
    }

    // MARK: - Night Mode (.byCycles)

    func testNightByCyclesWithCustomCycleDurationsAndCounts() {
        let onset = makeUTCDate(year: 2026, month: 3, day: 10, hour: 23, minute: 0)

        let cases: [(cycleMinutes: Int, cycles: Int, windowMinutes: Int)] = [
            (75, 4, 15),
            (90, 5, 20),
            (105, 6, 30)
        ]

        for testCase in cases {
            let config = SleepConfig(
                mode: .nightCycle,
                nightSchedulingMode: .byCycles,
                cycleDurationMinutes: testCase.cycleMinutes,
                numberOfCycles: testCase.cycles,
                smartWakeWindowMinutes: testCase.windowMinutes
            )

            let plan = SleepCycleCalculator.computeWakePlan(
                onset: onset,
                config: config,
                calendar: utcCalendar
            )

            XCTAssertEqual(plan.sleepOnsetDate, onset)
            XCTAssertEqual(plan.plannedCycles, testCase.cycles)
            XCTAssertEqual(plan.cycleDurationMinutes, testCase.cycleMinutes)
            XCTAssertEqual(plan.cycleEndDates.count, testCase.cycles)

            for index in 1...testCase.cycles {
                let expectedEnd = onset.addingTimeInterval(TimeInterval(index * testCase.cycleMinutes * 60))
                XCTAssertEqual(plan.cycleEndDates[index - 1], expectedEnd)
            }

            let expectedOptimal = onset.addingTimeInterval(TimeInterval(testCase.cycles * testCase.cycleMinutes * 60))
            let expectedWindowStart = expectedOptimal.addingTimeInterval(-TimeInterval(testCase.windowMinutes * 60))
            XCTAssertEqual(plan.optimalWakeDate, expectedOptimal)
            XCTAssertEqual(plan.wakeWindowStartDate, expectedWindowStart)
            XCTAssertGreaterThanOrEqual(plan.wakeWindowStartDate, onset)
        }
    }

    func testNightByCyclesClampsWakeWindowStartToAtLeastOnset() {
        let onset = makeUTCDate(year: 2026, month: 3, day: 10, hour: 23, minute: 0)
        // Minimum cycleDuration = 45m, 1 cycle = 45m, max smartWakeWindow = 45m -> wakeWindowStartDate == onset
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byCycles,
            cycleDurationMinutes: 45,
            numberOfCycles: 1,
            smartWakeWindowMinutes: 45
        )

        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: utcCalendar
        )

        XCTAssertEqual(plan.optimalWakeDate, onset.addingTimeInterval(45 * 60))
        XCTAssertEqual(plan.wakeWindowStartDate, onset)
        XCTAssertGreaterThanOrEqual(plan.wakeWindowStartDate, onset)
    }

    // MARK: - Night Mode (.byTargetWakeTime)

    func testNightByTargetWakeTimeSameDayAvoidsMidCycleWake() {
        // Onset 01:00 UTC, deadline 07:15 UTC -> 375 min available.
        // With 90m cycles: floor(375 / 90) = 4 cycles -> 360m -> 07:00 UTC (<= 07:15 UTC).
        let onset = makeUTCDate(year: 2026, month: 3, day: 11, hour: 1, minute: 0)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 90,
            smartWakeWindowMinutes: 20,
            targetWakeHour: 7,
            targetWakeMinute: 15
        )

        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: utcCalendar
        )

        let deadline = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 15)
        let expectedWake = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 0)

        XCTAssertEqual(plan.plannedCycles, 4)
        XCTAssertEqual(plan.cycleEndDates.count, 4)
        XCTAssertEqual(plan.optimalWakeDate, expectedWake)
        XCTAssertLessThanOrEqual(plan.optimalWakeDate, deadline)
        XCTAssertEqual(plan.wakeWindowStartDate, expectedWake.addingTimeInterval(-20 * 60))
    }

    func testNightByTargetWakeTimeNextDayAfterMidnight() {
        // Onset 23:20 UTC, deadline 07:00 UTC next day -> 460 min available.
        // With 75m cycles: floor(460 / 75) = 6 cycles -> 450m -> 06:50 UTC next day.
        let onset = makeUTCDate(year: 2026, month: 3, day: 10, hour: 23, minute: 20)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 75,
            smartWakeWindowMinutes: 15,
            targetWakeHour: 7,
            targetWakeMinute: 0
        )

        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: utcCalendar
        )

        let deadline = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 0)
        let expectedWake = makeUTCDate(year: 2026, month: 3, day: 11, hour: 6, minute: 50)

        XCTAssertEqual(plan.plannedCycles, 6)
        XCTAssertEqual(plan.cycleEndDates.count, 6)
        XCTAssertEqual(plan.optimalWakeDate, expectedWake)
        XCTAssertLessThanOrEqual(plan.optimalWakeDate, deadline)
        XCTAssertEqual(plan.wakeWindowStartDate, expectedWake.addingTimeInterval(-15 * 60))
    }

    func testNightByTargetWakeTimeExactCycleBoundary() {
        // Onset 23:30 UTC, deadline 07:00 UTC next day -> 450 min available.
        // With 90m cycles: floor(450 / 90) = 5 cycles -> exactly 07:00 UTC.
        let onset = makeUTCDate(year: 2026, month: 3, day: 10, hour: 23, minute: 30)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 90,
            smartWakeWindowMinutes: 20,
            targetWakeHour: 7,
            targetWakeMinute: 0
        )

        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: utcCalendar
        )

        let deadline = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 0)
        XCTAssertEqual(plan.plannedCycles, 5)
        XCTAssertEqual(plan.optimalWakeDate, deadline)
        XCTAssertEqual(plan.cycleEndDates.last, deadline)
    }

    func testNightByTargetWakeTimeFallbackWhenLessThanOneCycleAvailable() {
        // Onset 06:30 UTC, deadline 07:00 UTC -> 30 min available (< 90m cycle).
        // Smart wake window 45m would precede onset, so wakeWindowStartDate must clamp to onset.
        let onset = makeUTCDate(year: 2026, month: 3, day: 11, hour: 6, minute: 30)
        let config = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 90,
            smartWakeWindowMinutes: 45,
            targetWakeHour: 7,
            targetWakeMinute: 0
        )

        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: utcCalendar
        )

        let deadline = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 0)
        XCTAssertEqual(plan.plannedCycles, 0)
        XCTAssertTrue(plan.cycleEndDates.isEmpty)
        XCTAssertEqual(plan.optimalWakeDate, deadline)
        XCTAssertEqual(plan.wakeWindowStartDate, onset)
    }

    func testNextTargetWakeDateStrictlyAfterReferenceWhenEqual() {
        let exact = makeUTCDate(year: 2026, month: 3, day: 11, hour: 7, minute: 0, second: 0)
        let next = SleepCycleCalculator.nextTargetWakeDate(
            after: exact,
            hour: 7,
            minute: 0,
            calendar: utcCalendar
        )
        let expectedTomorrow = makeUTCDate(year: 2026, month: 3, day: 12, hour: 7, minute: 0, second: 0)
        XCTAssertEqual(next, expectedTomorrow)
    }

    // MARK: - SleepConfig Validation & Codable

    func testSleepConfigClampsOutOfRangeValuesOnInitAndMutation() {
        var config = SleepConfig(
            mode: .nap,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 10,
            numberOfCycles: 99,
            smartWakeWindowMinutes: 1,
            targetWakeHour: 30,
            targetWakeMinute: -5,
            napDurationMinutes: 500,
            onsetStillnessSeconds: 2
        )

        XCTAssertEqual(config.cycleDurationMinutes, 45)
        XCTAssertEqual(config.numberOfCycles, 8)
        XCTAssertEqual(config.smartWakeWindowMinutes, 5)
        XCTAssertEqual(config.targetWakeHour, 23)
        XCTAssertEqual(config.targetWakeMinute, 0)
        XCTAssertEqual(config.napDurationMinutes, 120)
        XCTAssertEqual(config.onsetStillnessSeconds, 10)

        config.cycleDurationMinutes = 999
        config.numberOfCycles = 0
        config.smartWakeWindowMinutes = 100
        config.targetWakeHour = -3
        config.targetWakeMinute = 75
        config.napDurationMinutes = 1
        config.onsetStillnessSeconds = -10

        XCTAssertEqual(config.cycleDurationMinutes, 120)
        XCTAssertEqual(config.numberOfCycles, 1)
        XCTAssertEqual(config.smartWakeWindowMinutes, 45)
        XCTAssertEqual(config.targetWakeHour, 0)
        XCTAssertEqual(config.targetWakeMinute, 59)
        XCTAssertEqual(config.napDurationMinutes, 5)
        XCTAssertEqual(config.onsetStillnessSeconds, 10)
    }

    func testSleepConfigCodableRoundTripAndOutOfBoundsDecodeClamping() throws {
        let original = SleepConfig(
            mode: .nightCycle,
            nightSchedulingMode: .byTargetWakeTime,
            cycleDurationMinutes: 105,
            numberOfCycles: 4,
            smartWakeWindowMinutes: 25,
            targetWakeHour: 6,
            targetWakeMinute: 45,
            napDurationMinutes: 35,
            onsetStillnessSeconds: 180
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SleepConfig.self, from: data)
        XCTAssertEqual(decoded, original)

        let invalidJSON = """
        {
          "mode": "Sieste",
          "nightSchedulingMode": "Par cycles",
          "cycleDurationMinutes": 200,
          "numberOfCycles": 0,
          "smartWakeWindowMinutes": 99,
          "targetWakeHour": -1,
          "targetWakeMinute": 61,
          "napDurationMinutes": 2,
          "onsetStillnessSeconds": 1
        }
        """.data(using: .utf8)!

        let clampedDecoded = try JSONDecoder().decode(SleepConfig.self, from: invalidJSON)
        XCTAssertEqual(clampedDecoded.mode, .nap)
        XCTAssertEqual(clampedDecoded.nightSchedulingMode, .byCycles)
        XCTAssertEqual(clampedDecoded.cycleDurationMinutes, 120)
        XCTAssertEqual(clampedDecoded.numberOfCycles, 1)
        XCTAssertEqual(clampedDecoded.smartWakeWindowMinutes, 45)
        XCTAssertEqual(clampedDecoded.targetWakeHour, 0)
        XCTAssertEqual(clampedDecoded.targetWakeMinute, 59)
        XCTAssertEqual(clampedDecoded.napDurationMinutes, 5)
        XCTAssertEqual(clampedDecoded.onsetStillnessSeconds, 10)
    }
}
