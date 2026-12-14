import Foundation

public struct SampleInput: Equatable, Sendable {
    public let timestamp: Date
    public let movementLevel: Double
    public let heartRateBPM: Double?

    public init(
        timestamp: Date,
        movementLevel: Double,
        heartRateBPM: Double? = nil
    ) {
        self.timestamp = timestamp
        self.movementLevel = movementLevel
        self.heartRateBPM = heartRateBPM
    }
}

public final class SleepOnsetEngine {
    public static let stillnessThreshold: Double = 0.032
    public static let lightSleepMovementThreshold: Double = 0.045
    public static let movementDecayPerSecond: Double = 6.0
    public static let maxLiveStepSeconds: TimeInterval = 60.0

    public private(set) var state: SleepPhaseState = .idle
    public private(set) var config: SleepConfig
    public private(set) var sessionStartDate: Date?
    public private(set) var sleepOnsetDate: Date?
    public private(set) var wakePlan: WakePlan?
    public private(set) var currentBPM: Double = 0
    public private(set) var baselineBPM: Double = 0
    public private(set) var movementLevel: Double = 0
    public private(set) var sleepProgress: Double = 0
    public private(set) var stillnessDuration: TimeInterval = 0
    public private(set) var stillnessStartDate: Date?
    public private(set) var remainingSeconds: Int = 0
    public private(set) var statusDetail: String = ""

    public var targetWakeDate: Date? { wakePlan?.optimalWakeDate }
    public var wakeWindowStartDate: Date? { wakePlan?.wakeWindowStartDate }

    private var calendar: Calendar
    private var lastSampleTimestamp: Date?
    private var baselineSampleCount: Int = 0
    private var baselineSampleSum: Double = 0
    private var consecutiveLightSleepHRSamples: Int = 0

    public init(config: SleepConfig = SleepConfig(), calendar: Calendar = .current) {
        self.config = config.validated()
        self.calendar = calendar
    }

    public func start(
        at now: Date = Date(),
        config: SleepConfig? = nil,
        calendar: Calendar? = nil
    ) {
        if let config {
            self.config = config.validated()
        }
        if let calendar {
            self.calendar = calendar
        }

        sessionStartDate = now
        sleepOnsetDate = nil
        wakePlan = nil
        currentBPM = 0
        baselineBPM = 0
        baselineSampleCount = 0
        baselineSampleSum = 0
        movementLevel = 0
        sleepProgress = 0
        stillnessDuration = 0
        stillnessStartDate = nil
        remainingSeconds = 0
        lastSampleTimestamp = nil
        consecutiveLightSleepHRSamples = 0
        state = .waitingForSleep
        statusDetail = "Détection automatique active…"
    }

    public func stop() {
        state = .idle
        sessionStartDate = nil
        sleepOnsetDate = nil
        wakePlan = nil
        currentBPM = 0
        baselineBPM = 0
        baselineSampleCount = 0
        baselineSampleSum = 0
        movementLevel = 0
        sleepProgress = 0
        stillnessDuration = 0
        stillnessStartDate = nil
        remainingSeconds = 0
        lastSampleTimestamp = nil
        consecutiveLightSleepHRSamples = 0
        statusDetail = ""
    }

    @discardableResult
    public func process(sample: SampleInput) -> SleepPhaseState {
        guard state != .idle, state != .alarming else {
            return state
        }

        if let sessionStart = sessionStartDate, sample.timestamp < sessionStart {
            return state
        }

        if let lastTimestamp = lastSampleTimestamp, sample.timestamp < lastTimestamp {
            return state
        }

        let rawDt: TimeInterval
        if let lastTimestamp = lastSampleTimestamp {
            rawDt = max(0, sample.timestamp.timeIntervalSince(lastTimestamp))
        } else {
            rawDt = 0
        }
        lastSampleTimestamp = sample.timestamp
        movementLevel = sample.movementLevel

        if let bpm = sample.heartRateBPM, bpm > 0 {
            currentBPM = bpm
            updateBaselineHRIfNeeded(bpm: bpm)
        }

        switch state {
        case .waitingForSleep:
            processWaitingForSleep(sample: sample, rawDt: rawDt)
        case .sleeping:
            processSleeping(sample: sample)
        case .wakeWindow:
            processWakeWindow(sample: sample)
        case .idle, .alarming:
            break
        }

        return state
    }

    @discardableResult
    public func processHistoricalSamples(_ samples: [SampleInput]) -> SleepPhaseState {
        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        for sample in sorted {
            process(sample: sample)
            if state == .alarming {
                break
            }
        }
        return state
    }

    public func snooze(minutes: Int = 5, at now: Date = Date()) {
        guard state == .alarming else { return }

        let clampedMinutes = max(1, minutes)
        let nextWake = now.addingTimeInterval(TimeInterval(clampedMinutes * 60))

        if let existingPlan = wakePlan {
            wakePlan = WakePlan(
                sleepOnsetDate: existingPlan.sleepOnsetDate,
                plannedCycles: existingPlan.plannedCycles,
                cycleDurationMinutes: existingPlan.cycleDurationMinutes,
                optimalWakeDate: nextWake,
                wakeWindowStartDate: nextWake,
                cycleEndDates: existingPlan.cycleEndDates
            )
        } else if let onset = sleepOnsetDate {
            wakePlan = WakePlan(
                sleepOnsetDate: onset,
                plannedCycles: 0,
                cycleDurationMinutes: config.cycleDurationMinutes,
                optimalWakeDate: nextWake,
                wakeWindowStartDate: nextWake,
                cycleEndDates: []
            )
        }

        state = .sleeping
        remainingSeconds = clampedMinutes * 60
        consecutiveLightSleepHRSamples = 0
        if let lastTimestamp = lastSampleTimestamp {
            lastSampleTimestamp = max(lastTimestamp, now)
        } else {
            lastSampleTimestamp = now
        }
        statusDetail = "Rappel dans \(clampedMinutes) min"
    }

    public func forceAlarm(at now: Date = Date()) {
        guard state == .waitingForSleep || state == .sleeping || state == .wakeWindow else {
            return
        }

        let onset = sleepOnsetDate ?? sessionStartDate ?? now
        sleepOnsetDate = onset

        if wakePlan == nil {
            wakePlan = WakePlan(
                sleepOnsetDate: onset,
                plannedCycles: 0,
                cycleDurationMinutes: config.cycleDurationMinutes,
                optimalWakeDate: now,
                wakeWindowStartDate: now,
                cycleEndDates: []
            )
        }

        state = .alarming
        remainingSeconds = 0
        sleepProgress = 1.0
        consecutiveLightSleepHRSamples = 0
        if let lastTimestamp = lastSampleTimestamp {
            lastSampleTimestamp = max(lastTimestamp, now)
        } else {
            lastSampleTimestamp = now
        }
        statusDetail = "Réveil actif"
    }

    // MARK: - Private

    private func updateBaselineHRIfNeeded(bpm: Double) {
        guard state == .waitingForSleep else { return }
        if baselineSampleCount == 0 || (baselineSampleCount < 30 && stillnessDuration < 30) {
            baselineSampleSum += bpm
            baselineSampleCount += 1
            baselineBPM = baselineSampleSum / Double(baselineSampleCount)
        }
    }

    private func processWaitingForSleep(sample: SampleInput, rawDt: TimeInterval) {
        let dt = min(rawDt, Self.maxLiveStepSeconds)
        let isStill = sample.movementLevel < Self.stillnessThreshold
        let effectiveBPM = sample.heartRateBPM ?? (currentBPM > 0 ? currentBPM : nil)
        let isHRSpiking: Bool
        let isHRSupportiveDrop: Bool

        if let bpm = effectiveBPM, bpm > 0, baselineBPM > 0 {
            isHRSpiking = bpm > baselineBPM * 1.15
            isHRSupportiveDrop = bpm <= baselineBPM * 0.96
        } else {
            isHRSpiking = false
            isHRSupportiveDrop = false
        }

        if isStill && !isHRSpiking {
            if stillnessStartDate == nil {
                stillnessStartDate = sample.timestamp
            } else {
                stillnessDuration += dt
            }
        } else if !isStill {
            stillnessDuration = max(0, stillnessDuration - dt * Self.movementDecayPerSecond)
            if stillnessDuration == 0 {
                stillnessStartDate = nil
            }
        }

        let baseRequired = Double(config.onsetStillnessSeconds)
        let effectiveRequired = isHRSupportiveDrop ? baseRequired * 0.8 : baseRequired

        sleepProgress = min(1.0, stillnessDuration / effectiveRequired)
        let pct = Int(sleepProgress * 100)
        if isHRSpiking {
            statusDetail = "Pouls élevé • attente de calme"
        } else {
            statusDetail = isStill ? "Endormissement détecté à \(pct)%" : "Mouvement détecté…"
        }

        if stillnessDuration >= effectiveRequired && !isHRSpiking {
            let onset = stillnessStartDate ?? sample.timestamp.addingTimeInterval(-effectiveRequired)
            confirmSleepOnset(at: onset, currentTimestamp: sample.timestamp)
        }
    }

    private func confirmSleepOnset(at onset: Date, currentTimestamp: Date) {
        let plan = SleepCycleCalculator.computeWakePlan(
            onset: onset,
            config: config,
            calendar: calendar
        )

        sleepOnsetDate = onset
        wakePlan = plan
        sleepProgress = 1.0
        consecutiveLightSleepHRSamples = 0
        state = .sleeping

        if config.mode == .nap {
            statusDetail = "Sieste en cours (\(config.napDurationMinutes) min)"
        } else if plan.plannedCycles > 0 {
            statusDetail = "\(plan.plannedCycles) cycles • réveil optimal"
        } else {
            statusDetail = "Réveil à l'heure limite"
        }

        processSleeping(sample: SampleInput(
            timestamp: currentTimestamp,
            movementLevel: movementLevel,
            heartRateBPM: currentBPM > 0 ? currentBPM : nil
        ))
    }

    private func processSleeping(sample: SampleInput) {
        guard let plan = wakePlan else { return }

        if sample.timestamp >= plan.optimalWakeDate {
            triggerAlarm()
            return
        }

        remainingSeconds = max(0, Int(plan.optimalWakeDate.timeIntervalSince(sample.timestamp)))

        if config.mode == .nightCycle, sample.timestamp >= plan.wakeWindowStartDate {
            state = .wakeWindow
            consecutiveLightSleepHRSamples = 0
            statusDetail = "Fenêtre de réveil léger"
        }
    }

    private func processWakeWindow(sample: SampleInput) {
        guard let plan = wakePlan else { return }

        if sample.timestamp >= plan.optimalWakeDate {
            triggerAlarm()
            return
        }

        remainingSeconds = max(0, Int(plan.optimalWakeDate.timeIntervalSince(sample.timestamp)))

        let lightSleepMovement = sample.movementLevel > Self.lightSleepMovementThreshold
        var lightSleepHR = false

        if let bpm = sample.heartRateBPM, bpm > 0, baselineBPM > 0 {
            if bpm >= baselineBPM * 0.98 {
                consecutiveLightSleepHRSamples += 1
            } else {
                consecutiveLightSleepHRSamples = 0
            }
            lightSleepHR = consecutiveLightSleepHRSamples >= 2
        }

        if lightSleepMovement || lightSleepHR {
            triggerAlarm()
        }
    }

    private func triggerAlarm() {
        state = .alarming
        remainingSeconds = 0
        statusDetail = "Réveil en phase légère"
    }
}
