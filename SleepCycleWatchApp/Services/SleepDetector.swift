import Foundation
import CoreMotion
import HealthKit
import WatchKit

@MainActor
final class SleepDetector: NSObject, ObservableObject {
    @Published var state: SleepPhaseState = .idle
    @Published var config: SleepConfig
    @Published private(set) var sessionId: UUID?
    @Published private(set) var sessionIssuedAt: Date?
    @Published var currentBPM: Double = 0
    @Published var baselineBPM: Double = 0
    @Published var movementLevel: Double = 0
    @Published var sleepProgress: Double = 0
    @Published var sleepOnsetDate: Date?
    @Published var targetWakeDate: Date?
    @Published var wakeWindowStartDate: Date?
    @Published var remainingSeconds: Int = 0
    @Published var sensorMode: SensorCapabilityMode = .coreMotionFallback
    @Published var healthKitStatus: HealthKitStatus = .checking
    @Published var healthKitActive: Bool = false
    @Published var statusDetail: String = ""

    var onSnapshotChanged: ((WatchSessionSnapshot, Bool) -> Void)?
    var onLocalSessionLifecycle: ((UUID, Date) -> Void)?

    private let engine = SleepOnsetEngine()
    private let healthStore = HKHealthStore()
    private let motionManager = CMMotionManager()
    private let sensorRecorder = CMSensorRecorder()

    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    private var evaluationTimer: Timer?
    private weak var alarmManager: AlarmManager?

    private var lastAccelMagnitude: Double = 1.0
    private var lastHistoricalAccelMagnitude: Double = 1.0
    private var historicalEMA: Double = 0.0
    private var lastMotionSampleDate: Date?
    private var lastProcessedSensorDate: Date?
    private var lastScheduledAlarmDate: Date?
    private var lastSnapshotBroadcastDate: Date?
    private var lastEndedSessionId: UUID?

    private static let configDefaultsKey = "sleepcycle.watch.config"
    private static let backgroundRefreshInterval: TimeInterval = 12 * 60
    private static let recorderDurationSeconds: TimeInterval = 12 * 60 * 60

    override init() {
        self.config = Self.loadSavedConfig()
        super.init()
        updateSensorCapabilityMode()
        checkHealthKitStatus(promptIfNeeded: false)
    }

    func attach(alarmManager: AlarmManager) {
        self.alarmManager = alarmManager
        alarmManager.onScheduledAlarmFired = { [weak self] in
            self?.handleScheduledAlarmFired()
        }
    }

    func updateConfig(_ newConfig: SleepConfig, notifyConnectivity: Bool = true) {
        let validated = newConfig.validated()
        guard validated != config else { return }
        config = validated
        Self.saveConfig(validated)
        if notifyConnectivity {
            emitSnapshot(urgent: false)
        }
    }

    func startSession(
        mode: SleepMode? = nil,
        config newConfig: SleepConfig? = nil,
        alarmManager: AlarmManager? = nil,
        sessionId newSessionId: UUID? = nil,
        issuedAt: Date = Date()
    ) {
        if let alarmManager {
            attach(alarmManager: alarmManager)
        }

        // Synchronous @MainActor teardown before starting new session (no async race)
        teardownActiveSession(notifyConnectivity: false)

        var effectiveConfig = (newConfig ?? config).validated()
        if let mode {
            effectiveConfig.mode = mode
        }
        config = effectiveConfig
        Self.saveConfig(effectiveConfig)

        let now = Date()
        let activeSessionId = newSessionId ?? UUID()
        lastEndedSessionId = nil
        sessionId = activeSessionId
        sessionIssuedAt = issuedAt

        lastAccelMagnitude = 1.0
        lastHistoricalAccelMagnitude = 1.0
        historicalEMA = 0.0
        lastMotionSampleDate = nil
        lastProcessedSensorDate = now
        lastScheduledAlarmDate = nil
        lastSnapshotBroadcastDate = nil

        engine.start(at: now, config: effectiveConfig)
        syncFromEngine()

        // Safety fallback alarm in case watchOS suspends before sleep onset is confirmed
        let fallbackMinutes = effectiveConfig.mode == .nap
            ? effectiveConfig.napDurationMinutes + 20
            : (effectiveConfig.cycleDurationMinutes * effectiveConfig.numberOfCycles) + 20
        let fallbackWakeDate = now.addingTimeInterval(TimeInterval(fallbackMinutes * 60))
        self.alarmManager?.scheduleSmartAlarm(at: fallbackWakeDate)
        lastScheduledAlarmDate = fallbackWakeDate

        startAccelerometer()
        startSensorRecorderIfAvailable()
        startEvaluationLoop()
        scheduleNextBackgroundRefresh(from: now)
        updateSensorCapabilityMode()
        requestHealthKitAndStartWorkoutIfAuthorized()

        onLocalSessionLifecycle?(activeSessionId, issuedAt)
        emitSnapshot(urgent: true)
    }

    func stopSession() {
        teardownActiveSession(notifyConnectivity: true)
    }

    func snooze(minutes: Int = 5, at now: Date = Date()) {
        guard state == .alarming else { return }

        let clampedMinutes = max(1, minutes)
        if engine.state == .alarming {
            engine.snooze(minutes: clampedMinutes, at: now)
            syncFromEngine()
        } else {
            let nextWake = now.addingTimeInterval(TimeInterval(clampedMinutes * 60))
            state = .sleeping
            targetWakeDate = nextWake
            wakeWindowStartDate = nextWake
            remainingSeconds = clampedMinutes * 60
            statusDetail = "Rappel dans \(clampedMinutes) min"
        }

        alarmManager?.snooze(minutes: clampedMinutes, at: now)
        lastScheduledAlarmDate = targetWakeDate
        lastProcessedSensorDate = now

        startAccelerometer()
        startEvaluationLoop()
        scheduleNextBackgroundRefresh(from: now)
        emitSnapshot(urgent: true)
    }

    func handleBackgroundRefresh() {
        guard state.isActive, state != .alarming else { return }

        let now = Date()
        let fromDate = lastProcessedSensorDate ?? engine.sessionStartDate ?? now.addingTimeInterval(-Self.backgroundRefreshInterval)

        if CMSensorRecorder.isAccelerometerRecordingAvailable(),
           let dataList = sensorRecorder.accelerometerData(from: fromDate, to: now) {
            let historicalSamples = bucketRecordedAccelerometerData(dataList, from: fromDate, to: now)
            if !historicalSamples.isEmpty {
                let previousState = engine.state
                let previousWake = engine.targetWakeDate

                engine.processHistoricalSamples(historicalSamples)
                syncFromEngine()

                if let lastTimestamp = historicalSamples.last?.timestamp {
                    lastProcessedSensorDate = lastTimestamp
                } else {
                    lastProcessedSensorDate = now
                }

                handleEngineTransitions(previousState: previousState, previousTargetWake: previousWake)
            }
        }

        // Ensure engine advances wall-clock wake deadlines even if sensor history was sparse
        if state.isActive && state != .alarming {
            let previousState = engine.state
            let previousWake = engine.targetWakeDate
            engine.process(sample: SampleInput(
                timestamp: now,
                movementLevel: movementLevel,
                heartRateBPM: currentBPM > 0 ? currentBPM : nil
            ))
            syncFromEngine()
            handleEngineTransitions(previousState: previousState, previousTargetWake: previousWake)
        }

        if state.isActive && state != .alarming {
            scheduleNextBackgroundRefresh(from: now)
        }

        emitSnapshot(urgent: state == .alarming || state == .wakeWindow)
    }

    func refreshAndRequestHealthKitAuthorization() {
        checkHealthKitStatus(promptIfNeeded: true)
    }

    func makeSnapshot(now: Date = Date()) -> WatchSessionSnapshot {
        WatchSessionSnapshot(
            sessionId: state == .idle ? lastEndedSessionId : sessionId,
            issuedAt: sessionIssuedAt ?? now,
            phase: state,
            config: config,
            sensorMode: sensorMode,
            healthKitStatus: healthKitStatus,
            sleepProgress: sleepProgress,
            sleepOnsetDate: sleepOnsetDate,
            targetWakeDate: targetWakeDate,
            wakeWindowStartDate: wakeWindowStartDate,
            currentBPM: currentBPM,
            movementLevel: movementLevel,
            statusDetail: statusDetail,
            updatedAt: now
        )
    }

    // MARK: - Private Teardown & Sync

    private func teardownActiveSession(notifyConnectivity: Bool) {
        evaluationTimer?.invalidate()
        evaluationTimer = nil

        motionManager.stopAccelerometerUpdates()

        if let session = workoutSession {
            session.end()
        }
        workoutSession = nil
        workoutBuilder = nil

        alarmManager?.stopAlarm()
        engine.stop()

        let endedSessionId = sessionId
        if notifyConnectivity, let endedSessionId {
            lastEndedSessionId = endedSessionId
            onLocalSessionLifecycle?(endedSessionId, Date())
        } else if !notifyConnectivity {
            lastEndedSessionId = nil
        }

        state = .idle
        sessionId = nil
        sessionIssuedAt = nil
        currentBPM = 0
        baselineBPM = 0
        movementLevel = 0
        sleepProgress = 0
        sleepOnsetDate = nil
        targetWakeDate = nil
        wakeWindowStartDate = nil
        remainingSeconds = 0
        statusDetail = ""

        lastMotionSampleDate = nil
        lastProcessedSensorDate = nil
        lastScheduledAlarmDate = nil
        lastSnapshotBroadcastDate = nil

        if notifyConnectivity {
            emitSnapshot(urgent: true)
        }
    }

    private func syncFromEngine() {
        state = engine.state
        currentBPM = engine.currentBPM
        baselineBPM = engine.baselineBPM
        movementLevel = engine.movementLevel
        sleepProgress = engine.sleepProgress
        sleepOnsetDate = engine.sleepOnsetDate
        targetWakeDate = engine.targetWakeDate
        wakeWindowStartDate = engine.wakeWindowStartDate
        remainingSeconds = engine.remainingSeconds
        statusDetail = engine.statusDetail
    }

    private func handleEngineTransitions(previousState: SleepPhaseState, previousTargetWake: Date?) {
        if (state == .sleeping || state == .wakeWindow),
           let wakeDate = targetWakeDate,
           wakeDate != previousTargetWake || wakeDate != lastScheduledAlarmDate {
            alarmManager?.scheduleSmartAlarm(at: wakeDate)
            lastScheduledAlarmDate = wakeDate
        }

        if previousState != .alarming && state == .alarming {
            alarmManager?.triggerImmediateAlarm()
            emitSnapshot(urgent: true)
            return
        }

        if previousState != state {
            emitSnapshot(urgent: true)
        }
    }

    private func handleScheduledAlarmFired() {
        guard state.isActive else { return }

        let now = Date()
        engine.forceAlarm(at: now)
        syncFromEngine()

        emitSnapshot(urgent: true)
    }

    private func emitSnapshot(urgent: Bool) {
        let now = Date()
        if !urgent, let lastBroadcast = lastSnapshotBroadcastDate, now.timeIntervalSince(lastBroadcast) < 5.0 {
            return
        }
        lastSnapshotBroadcastDate = now
        onSnapshotChanged?(makeSnapshot(now: now), urgent)
    }

    // MARK: - HealthKit Authorization & Workout Keep-Alive

    private func requestHealthKitAndStartWorkoutIfAuthorized() {
        checkHealthKitStatus(promptIfNeeded: true) { [weak self] status in
            guard let self else { return }
            if status == .authorized && self.state.isActive && self.state != .alarming {
                self.startWorkoutKeepAlive()
            }
        }
    }

    private func checkHealthKitStatus(
        promptIfNeeded: Bool,
        completion: ((HealthKitStatus) -> Void)? = nil
    ) {
        guard HKHealthStore.isHealthDataAvailable(),
              let hrType = HKObjectType.quantityType(forIdentifier: .heartRate),
              let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            applyHealthKitStatus(.unavailable)
            completion?(.unavailable)
            return
        }

        let readTypes: Set<HKObjectType> = [hrType, sleepType]
        let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), sleepType]

        healthStore.getRequestStatusForAuthorization(toShare: shareTypes, read: readTypes) { [weak self] requestStatus, error in
            Task { @MainActor [weak self] in
                guard let self else { return }

                if let error {
                    let classified = self.classifyHealthKitError(error)
                    self.applyHealthKitStatus(classified)
                    completion?(classified)
                    return
                }

                // Only query authorizationStatus(for:) on write/share types (never on read-only heartRate)
                let workoutAuth = self.healthStore.authorizationStatus(for: HKObjectType.workoutType())
                let sleepAuth = self.healthStore.authorizationStatus(for: sleepType)

                switch requestStatus {
                case .unnecessary:
                    if workoutAuth == .sharingAuthorized || sleepAuth == .sharingAuthorized {
                        self.applyHealthKitStatus(.authorized)
                        completion?(.authorized)
                    } else if workoutAuth == .sharingDenied && sleepAuth == .sharingDenied {
                        self.applyHealthKitStatus(.deniedInSettings)
                        completion?(.deniedInSettings)
                    } else if promptIfNeeded {
                        self.performHealthKitAuthorizationRequest(shareTypes: shareTypes, readTypes: readTypes, sleepType: sleepType, completion: completion)
                    } else {
                        self.applyHealthKitStatus(.deniedInSettings)
                        completion?(.deniedInSettings)
                    }

                case .shouldRequest, .unknown:
                    if promptIfNeeded {
                        self.performHealthKitAuthorizationRequest(shareTypes: shareTypes, readTypes: readTypes, sleepType: sleepType, completion: completion)
                    } else {
                        if workoutAuth == .sharingAuthorized || sleepAuth == .sharingAuthorized {
                            self.applyHealthKitStatus(.authorized)
                            completion?(.authorized)
                        } else if workoutAuth == .sharingDenied && sleepAuth == .sharingDenied {
                            self.applyHealthKitStatus(.deniedInSettings)
                            completion?(.deniedInSettings)
                        } else {
                            self.applyHealthKitStatus(.checking)
                            completion?(.checking)
                        }
                    }

                @unknown default:
                    self.applyHealthKitStatus(.unavailable)
                    completion?(.unavailable)
                }
            }
        }
    }

    private func performHealthKitAuthorizationRequest(
        shareTypes: Set<HKSampleType>,
        readTypes: Set<HKObjectType>,
        sleepType: HKCategoryType,
        completion: ((HealthKitStatus) -> Void)?
    ) {
        healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }

                if let error {
                    let classified = self.classifyHealthKitError(error)
                    self.applyHealthKitStatus(classified)
                    completion?(classified)
                    return
                }

                // Evaluate share/write authorization statuses only (never read-only heartRate)
                let workoutAuth = self.healthStore.authorizationStatus(for: HKObjectType.workoutType())
                let sleepAuth = self.healthStore.authorizationStatus(for: sleepType)

                let resolved: HealthKitStatus
                if workoutAuth == .sharingAuthorized || sleepAuth == .sharingAuthorized {
                    resolved = .authorized
                } else {
                    resolved = .deniedInSettings
                }

                self.applyHealthKitStatus(resolved)
                completion?(resolved)
            }
        }
    }

    private func classifyHealthKitError(_ error: Error) -> HealthKitStatus {
        let nsError = error as NSError
        let description = nsError.localizedDescription.lowercased()

        if description.contains("entitlement")
            || description.contains("com.apple.developer.healthkit")
            || description.contains("not entitled")
            || (nsError.domain == HKErrorDomain && nsError.code == HKError.errorInvalidArgument.rawValue) {
            return .missingEntitlementSideload
        }

        if nsError.domain == HKErrorDomain && nsError.code == HKError.errorHealthDataUnavailable.rawValue {
            return .unavailable
        }

        if nsError.domain == HKErrorDomain && nsError.code == HKError.errorAuthorizationDenied.rawValue {
            return .deniedInSettings
        }

        return .deniedInSettings
    }

    private func applyHealthKitStatus(_ status: HealthKitStatus) {
        healthKitStatus = status
        healthKitActive = (status == .authorized)
        updateSensorCapabilityMode()
        emitSnapshot(urgent: false)
    }

    private func updateSensorCapabilityMode() {
        if healthKitStatus == .authorized {
            sensorMode = .healthKitAndMotion
        } else if motionManager.isAccelerometerAvailable || CMSensorRecorder.isAccelerometerRecordingAvailable() {
            sensorMode = .coreMotionFallback
        } else {
            sensorMode = .timerFallback
        }
    }

    private func startWorkoutKeepAlive() {
        guard healthKitStatus == .authorized, workoutSession == nil else { return }

        let workoutConfig = HKWorkoutConfiguration()
        workoutConfig.activityType = .mindAndBody
        workoutConfig.locationType = .indoor

        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: workoutConfig)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: workoutConfig)

            session.delegate = self
            builder.delegate = self

            workoutSession = session
            workoutBuilder = builder

            let now = Date()
            session.startActivity(with: now)
            builder.beginCollection(withStart: now) { _, _ in }
        } catch {
            applyHealthKitStatus(classifyHealthKitError(error))
        }
    }

    // MARK: - CoreMotion Live + Historical Recorder + Background Refresh

    private func startAccelerometer() {
        guard motionManager.isAccelerometerAvailable else { return }
        motionManager.stopAccelerometerUpdates()
        motionManager.accelerometerUpdateInterval = 0.5
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let x = data.acceleration.x
            let y = data.acceleration.y
            let z = data.acceleration.z

            Task { @MainActor [weak self] in
                guard let self, self.state.isActive, self.state != .alarming else { return }
                let mag = sqrt(x * x + y * y + z * z)
                let delta = abs(mag - self.lastAccelMagnitude)
                self.lastAccelMagnitude = mag
                let smoothedMovement = (self.movementLevel * 0.7) + (delta * 0.3)

                let now = Date()
                self.lastMotionSampleDate = now
                self.lastProcessedSensorDate = now

                let previousState = self.engine.state
                let previousWake = self.engine.targetWakeDate

                self.engine.process(sample: SampleInput(
                    timestamp: now,
                    movementLevel: smoothedMovement,
                    heartRateBPM: self.currentBPM > 0 ? self.currentBPM : nil
                ))
                self.syncFromEngine()
                self.handleEngineTransitions(previousState: previousState, previousTargetWake: previousWake)
                self.emitSnapshot(urgent: false)
            }
        }
    }

    private func startSensorRecorderIfAvailable() {
        guard CMSensorRecorder.isAccelerometerRecordingAvailable() else { return }
        sensorRecorder.recordAccelerometer(forDuration: Self.recorderDurationSeconds)
    }

    private func scheduleNextBackgroundRefresh(from now: Date) {
        let preferredDate = now.addingTimeInterval(Self.backgroundRefreshInterval)
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: preferredDate, userInfo: nil) { _ in }
    }

    /// Downsamples ~50 Hz recorded accelerometer data into 0.5s buckets so the delta EMA matches 2 Hz live CMMotionManager input.
    private func bucketRecordedAccelerometerData(
        _ dataList: CMSensorDataList,
        from startDate: Date,
        to endDate: Date
    ) -> [SampleInput] {
        var recorded: [CMRecordedAccelerometerData] = []
        var iterator = NSFastEnumerationIterator(dataList)
        while let item = iterator.next() {
            if let sample = item as? CMRecordedAccelerometerData,
               sample.startDate > startDate,
               sample.startDate <= endDate {
                recorded.append(sample)
            }
        }

        guard !recorded.isEmpty else { return [] }
        recorded.sort { $0.startDate < $1.startDate }

        let bucketDuration: TimeInterval = 0.5
        let origin = recorded[0].startDate
        var currentBucketIndex = 0
        var sumX = 0.0
        var sumY = 0.0
        var sumZ = 0.0
        var count = 0
        var lastBucketDate = origin

        var samples: [SampleInput] = []

        func flushBucket() {
            guard count > 0 else { return }
            let avgX = sumX / Double(count)
            let avgY = sumY / Double(count)
            let avgZ = sumZ / Double(count)
            let mag = sqrt(avgX * avgX + avgY * avgY + avgZ * avgZ)
            let delta = abs(mag - lastHistoricalAccelMagnitude)
            lastHistoricalAccelMagnitude = mag
            historicalEMA = (historicalEMA * 0.7) + (delta * 0.3)

            samples.append(SampleInput(
                timestamp: lastBucketDate,
                movementLevel: historicalEMA,
                heartRateBPM: currentBPM > 0 ? currentBPM : nil
            ))
        }

        for item in recorded {
            let bucketIdx = Int(floor(item.startDate.timeIntervalSince(origin) / bucketDuration))
            if bucketIdx != currentBucketIndex {
                flushBucket()
                currentBucketIndex = bucketIdx
                sumX = 0
                sumY = 0
                sumZ = 0
                count = 0
            }
            sumX += item.acceleration.x
            sumY += item.acceleration.y
            sumZ += item.acceleration.z
            count += 1
            lastBucketDate = item.startDate
        }
        flushBucket()

        return samples
    }

    // MARK: - 1 Hz Evaluation Loop

    private func startEvaluationLoop() {
        evaluationTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        evaluationTimer = timer
    }

    private func tick() {
        guard state.isActive, state != .alarming else { return }
        let now = Date()

        // If 2 Hz live CMMotionManager is actively feeding samples, avoid redundant processing;
        // otherwise feed wall-clock sample at 1 Hz (handles simulator / timer fallback / throttled motion).
        if let lastMotion = lastMotionSampleDate, now.timeIntervalSince(lastMotion) < 0.9 {
            return
        }

        let previousState = engine.state
        let previousWake = engine.targetWakeDate

        engine.process(sample: SampleInput(
            timestamp: now,
            movementLevel: movementLevel,
            heartRateBPM: currentBPM > 0 ? currentBPM : nil
        ))
        syncFromEngine()
        handleEngineTransitions(previousState: previousState, previousTargetWake: previousWake)
        emitSnapshot(urgent: false)
    }

    // MARK: - Config Persistence

    private static func loadSavedConfig() -> SleepConfig {
        guard let data = UserDefaults.standard.data(forKey: configDefaultsKey),
              let decoded = try? JSONDecoder().decode(SleepConfig.self, from: data) else {
            return SleepConfig()
        }
        return decoded.validated()
    }

    private static func saveConfig(_ config: SleepConfig) {
        if let data = try? JSONEncoder().encode(config.validated()) {
            UserDefaults.standard.set(data, forKey: configDefaultsKey)
        }
    }
}

// MARK: - HKWorkoutSessionDelegate & HKLiveWorkoutBuilderDelegate

extension SleepDetector: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.applyHealthKitStatus(self.classifyHealthKitError(error))
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate),
              collectedTypes.contains(hrType),
              let stats = workoutBuilder.statistics(for: hrType),
              let quantity = stats.mostRecentQuantity() else {
            return
        }
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let bpm = quantity.doubleValue(for: bpmUnit)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.currentBPM = bpm
        }
    }
}
