import Foundation

public struct WakePlan: Equatable, Codable, Sendable {
    public let sleepOnsetDate: Date
    public let plannedCycles: Int
    public let cycleDurationMinutes: Int
    public let optimalWakeDate: Date
    public let wakeWindowStartDate: Date
    public let cycleEndDates: [Date]

    public init(
        sleepOnsetDate: Date,
        plannedCycles: Int,
        cycleDurationMinutes: Int,
        optimalWakeDate: Date,
        wakeWindowStartDate: Date,
        cycleEndDates: [Date]
    ) {
        self.sleepOnsetDate = sleepOnsetDate
        self.plannedCycles = plannedCycles
        self.cycleDurationMinutes = cycleDurationMinutes
        self.optimalWakeDate = optimalWakeDate
        self.wakeWindowStartDate = wakeWindowStartDate
        self.cycleEndDates = cycleEndDates
    }
}

public enum SleepCycleCalculator {
    public static func computeWakePlan(
        onset: Date,
        config: SleepConfig,
        calendar: Calendar = .current
    ) -> WakePlan {
        let cfg = config.validated()
        let windowSeconds = TimeInterval(cfg.smartWakeWindowMinutes * 60)

        switch cfg.mode {
        case .nap:
            let optimalWake = onset.addingTimeInterval(TimeInterval(cfg.napDurationMinutes * 60))
            return WakePlan(
                sleepOnsetDate: onset,
                plannedCycles: 0,
                cycleDurationMinutes: cfg.cycleDurationMinutes,
                optimalWakeDate: optimalWake,
                wakeWindowStartDate: optimalWake,
                cycleEndDates: []
            )

        case .nightCycle:
            switch cfg.nightSchedulingMode {
            case .byCycles:
                let cycleSeconds = TimeInterval(cfg.cycleDurationMinutes * 60)
                let cycleEnds = (1...cfg.numberOfCycles).map { index in
                    onset.addingTimeInterval(TimeInterval(index) * cycleSeconds)
                }
                let optimalWake = cycleEnds.last ?? onset.addingTimeInterval(cycleSeconds)
                let windowStart = max(onset, optimalWake.addingTimeInterval(-windowSeconds))
                return WakePlan(
                    sleepOnsetDate: onset,
                    plannedCycles: cfg.numberOfCycles,
                    cycleDurationMinutes: cfg.cycleDurationMinutes,
                    optimalWakeDate: optimalWake,
                    wakeWindowStartDate: windowStart,
                    cycleEndDates: cycleEnds
                )

            case .byTargetWakeTime:
                let deadline = nextTargetWakeDate(
                    after: onset,
                    hour: cfg.targetWakeHour,
                    minute: cfg.targetWakeMinute,
                    calendar: calendar
                )
                let availableMinutes = deadline.timeIntervalSince(onset) / 60.0
                let cycleMinutes = Double(cfg.cycleDurationMinutes)

                if availableMinutes >= cycleMinutes {
                    let plannedCycles = Int(floor(availableMinutes / cycleMinutes))
                    let cycleSeconds = TimeInterval(cfg.cycleDurationMinutes * 60)
                    let cycleEnds = (1...plannedCycles).map { index in
                        onset.addingTimeInterval(TimeInterval(index) * cycleSeconds)
                    }
                    let optimalWake = cycleEnds.last ?? onset.addingTimeInterval(cycleSeconds)
                    let windowStart = max(onset, optimalWake.addingTimeInterval(-windowSeconds))
                    return WakePlan(
                        sleepOnsetDate: onset,
                        plannedCycles: plannedCycles,
                        cycleDurationMinutes: cfg.cycleDurationMinutes,
                        optimalWakeDate: optimalWake,
                        wakeWindowStartDate: windowStart,
                        cycleEndDates: cycleEnds
                    )
                } else {
                    let windowStart = max(onset, deadline.addingTimeInterval(-windowSeconds))
                    return WakePlan(
                        sleepOnsetDate: onset,
                        plannedCycles: 0,
                        cycleDurationMinutes: cfg.cycleDurationMinutes,
                        optimalWakeDate: deadline,
                        wakeWindowStartDate: windowStart,
                        cycleEndDates: []
                    )
                }
            }
        }
    }

    public static func nextTargetWakeDate(
        after referenceDate: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Date {
        let clampedHour = min(max(hour, SleepConfig.targetWakeHourRange.lowerBound), SleepConfig.targetWakeHourRange.upperBound)
        let clampedMinute = min(max(minute, SleepConfig.targetWakeMinuteRange.lowerBound), SleepConfig.targetWakeMinuteRange.upperBound)

        var components = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        components.hour = clampedHour
        components.minute = clampedMinute
        components.second = 0
        components.nanosecond = 0

        if let todayCandidate = calendar.date(from: components), todayCandidate > referenceDate {
            return todayCandidate
        }

        if let todayCandidate = calendar.date(from: components),
           let tomorrowCandidate = calendar.date(byAdding: .day, value: 1, to: todayCandidate),
           tomorrowCandidate > referenceDate {
            return tomorrowCandidate
        }

        return calendar.nextDate(
            after: referenceDate,
            matching: DateComponents(hour: clampedHour, minute: clampedMinute, second: 0),
            matchingPolicy: .nextTimePreservingSmallerComponents
        ) ?? referenceDate.addingTimeInterval(24 * 3600)
    }
}
