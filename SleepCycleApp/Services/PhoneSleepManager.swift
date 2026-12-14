import Foundation
import CoreMotion
import UserNotifications
import AudioToolbox
import UIKit
import Combine

@MainActor
final class PhoneSleepManager: ObservableObject {
    private static let configStorageKey = "sleepCycle.savedConfig.v1"
    private static let fallbackNotificationId = "SleepCycle.FallbackAlarm"

    @Published var config: SleepConfig {
        didSet {
            let validated = config.validated()
            if validated != config {
                config = validated
                return
            }
            persistConfig(validated)
            if !isApplyingSnapshotConfig && phase == .idle && connectivity.hasWatchAuthority {
                connectivity.send(.updateConfig(validated))
            }
        }
    }

    @Published private(set) var phase: SleepPhaseState = .idle
    @Published private(set) var activeSessionId: UUID?
    @Published private(set) var sleepProgress: Double = 0
    @Published private(set) var sleepOnsetDate: Date?
    @Published private(set) var targetWakeDate: Date?
    @Published private(set) var wakeWindowStartDate: Date?
    @Published private(set) var currentBPM: Double = 0
    @Published private(set) var movementLevel: Double = 0
    @Published private(set) var remainingSeconds: Int = 0
    @Published private(set) var statusDetail: String = ""
    @Published private(set) var sensorMode: SensorCapabilityMode = .coreMotionFallback
    @Published private(set) var isUsingWatchAuthority: Bool = false

    let connectivity: PhoneConnectivityManager
    let permissions: HealthAndPermissionsManager

    private let engine: SleepOnsetEngine
    private let motionManager = CMMotionManager()
    private var lastAccelMagnitude: Double = 1.0
    private var localMovementLevel: Double = 0
    private var localEvaluationTimer: Timer?
    private var alarmFeedbackTimer: Timer?

    private var lastStartIssuedAt: Date?
    private var isApplyingSnapshotConfig: Bool = false
    private var scheduledNotificationDate: Date?
    private var focusObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    init(
        connectivity: PhoneConnectivityManager,
        permissions: HealthAndPermissionsManager
    ) {
        self.connectivity = connectivity
        self.permissions = permissions
        let initialConfig = Self.loadPersistedConfig()
        self.config = initialConfig
        self.engine = SleepOnsetEngine(config: initialConfig)
        self.isUsingWatchAuthority = connectivity.hasWatchAuthority
        self.sensorMode = permissions.effectiveSensorMode

        bindConnectivity()
        bindPermissions()
        observeSleepFocus()
    }

    deinit {
        localEvaluationTimer?.invalidate()
        alarmFeedbackTimer?.invalidate()
        motionManager.stopAccelerometerUpdates()
        if let focusObserver {
            NotificationCenter.default.removeObserver(focusObserver)
        }
    }

    // MARK: - Session Lifecycle

    func startSession() {
        let now = Date()
        let sessionId = UUID()
        let validatedConfig = config.validated()

        stopLocalSensorsAndTimers()
        stopAlarmFeedback()

        activeSessionId = sessionId
        lastStartIssuedAt = now
        sleepOnsetDate = nil
        targetWakeDate = nil
        wakeWindowStartDate = nil
        sleepProgress = 0
        currentBPM = 0
        movementLevel = 0
        remainingSeconds = 0
        phase = .waitingForSleep

        isUsingWatchAuthority = connectivity.hasWatchAuthority

        if connectivity.hasWatchAuthority {
            statusDetail = "Session lancée • détection sur l'Apple Watch…"
            connectivity.send(.startSession(sessionId: sessionId, issuedAt: now, config: validatedConfig))
            scheduleFallbackNotification(at: initialFallbackWakeDate(from: now, config: validatedConfig))
        } else {
            // Standalone fallback ONLY when Watch is unpaired or Watch app is not installed.
            startStandaloneEngine(at: now, config: validatedConfig)
            scheduleFallbackNotification(at: initialFallbackWakeDate(from: now, config: validatedConfig))
        }
    }

    func stopSession() {
        let now = Date()
        let currentSessionId = activeSessionId

        stopLocalSensorsAndTimers()
        stopAlarmFeedback()
        cancelFallbackNotification()

        if connectivity.hasWatchAuthority || currentSessionId != nil {
            connectivity.send(.stopSession(sessionId: currentSessionId, issuedAt: now))
        }

        engine.stop()
        activeSessionId = nil
        lastStartIssuedAt = nil
        phase = .idle
        sleepProgress = 0
        sleepOnsetDate = nil
        targetWakeDate = nil
        wakeWindowStartDate = nil
        currentBPM = 0
        movementLevel = 0
        remainingSeconds = 0
        statusDetail = ""
    }

    func snooze(minutes: Int = 5) {
        guard phase == .alarming else { return }

        let clampedMinutes = max(1, minutes)
        let now = Date()
        let nextWake = now.addingTimeInterval(TimeInterval(clampedMinutes * 60))

        stopAlarmFeedback()

        if connectivity.hasWatchAuthority {
            connectivity.send(.snooze(sessionId: activeSessionId, issuedAt: now, minutes: clampedMinutes))
            phase = .sleeping
            targetWakeDate = nextWake
            wakeWindowStartDate = nextWake
            remainingSeconds = clampedMinutes * 60
            statusDetail = "Rappel dans \(clampedMinutes) min"
            scheduleFallbackNotification(at: nextWake)
        } else {
            engine.snooze(minutes: clampedMinutes, at: now)
            syncFromLocalEngine(now: now)
            scheduleFallbackNotification(at: nextWake)
        }
    }

    func previewWakePlan(from referenceDate: Date = Date()) -> WakePlan {
        let estimatedOnset = referenceDate.addingTimeInterval(TimeInterval(config.onsetStillnessSeconds))
        return SleepCycleCalculator.computeWakePlan(onset: estimatedOnset, config: config)
    }

    // MARK: - Bindings

    private func bindConnectivity() {
        connectivity.onSnapshotReceived = { [weak self] snapshot in
            self?.applyWatchSnapshot(snapshot)
        }

        connectivity.onWatchStateChanged = { [weak self] in
            self?.handleWatchAuthorityChange()
        }
    }

    private func bindPermissions() {
        permissions.$healthKitStatus
            .combineLatest(permissions.$motionStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                if !self.connectivity.hasWatchAuthority {
                    self.sensorMode = self.permissions.effectiveSensorMode
                }
            }
            .store(in: &cancellables)
    }

    private func observeSleepFocus() {
        focusObserver = NotificationCenter.default.addObserver(
            forName: .sleepFocusFilterDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applySleepFocusDefaultsIfIdle()
            }
        }
    }

    private func applySleepFocusDefaultsIfIdle() {
        let focus = SleepFocusStorage.readState()
        guard focus.isActive, phase == .idle else { return }
        if let rawMode = focus.preferredModeRaw, let preferred = SleepMode(rawValue: rawMode) {
            config.mode = preferred
        }
    }

    private func handleWatchAuthorityChange() {
        let watchAuthority = connectivity.hasWatchAuthority
        guard watchAuthority != isUsingWatchAuthority else { return }
        isUsingWatchAuthority = watchAuthority

        if watchAuthority {
            // Defer onset authority to Watch; stop any local iPhone motion onset detection.
            if localEvaluationTimer != nil {
                stopLocalSensorsAndTimers()
                engine.stop()
            }
            if phase.isActive, let sessionId = activeSessionId, let issuedAt = lastStartIssuedAt {
                connectivity.send(.startSession(sessionId: sessionId, issuedAt: issuedAt, config: config.validated()))
            }
        } else {
            sensorMode = permissions.effectiveSensorMode
            if phase == .waitingForSleep && localEvaluationTimer == nil {
                // Watch disconnected/uninstalled mid-wait: seamlessly take over with local fallback.
                startStandaloneEngine(at: lastStartIssuedAt ?? Date(), config: config.validated())
            }
        }
    }

    private func applyWatchSnapshot(_ snapshot: WatchSessionSnapshot) {
        // Ignore stale or unassociated `.idle` snapshots while an iOS-started session is pending/active.
        if phase.isActive, snapshot.phase == .idle, let startIssuedAt = lastStartIssuedAt {
            if snapshot.updatedAt < startIssuedAt || snapshot.sessionId == nil {
                return
            }
            if let activeId = activeSessionId, snapshot.sessionId != activeId {
                return
            }
        }

        isUsingWatchAuthority = connectivity.hasWatchAuthority
        if let snapshotSessionId = snapshot.sessionId {
            activeSessionId = snapshotSessionId
        }

        let previousPhase = phase
        phase = snapshot.phase

        if snapshot.phase.isActive {
            let validatedSnapshotConfig = snapshot.config.validated()
            if config != validatedSnapshotConfig {
                isApplyingSnapshotConfig = true
                config = validatedSnapshotConfig
                isApplyingSnapshotConfig = false
            }
        }

        sensorMode = snapshot.sensorMode
        sleepProgress = snapshot.sleepProgress
        sleepOnsetDate = snapshot.sleepOnsetDate
        targetWakeDate = snapshot.targetWakeDate
        wakeWindowStartDate = snapshot.wakeWindowStartDate
        currentBPM = snapshot.currentBPM
        movementLevel = snapshot.movementLevel
        statusDetail = snapshot.statusDetail

        if let wake = snapshot.targetWakeDate {
            remainingSeconds = max(0, Int(wake.timeIntervalSinceNow))
            if snapshot.phase == .sleeping || snapshot.phase == .wakeWindow {
                scheduleFallbackNotification(at: wake)
            }
        } else {
            remainingSeconds = 0
        }

        if snapshot.phase == .alarming {
            cancelFallbackNotification()
            if previousPhase != .alarming {
                startAlarmFeedback()
            }
        } else {
            stopAlarmFeedback()
            if snapshot.phase == .idle {
                activeSessionId = nil
                lastStartIssuedAt = nil
                cancelFallbackNotification()
            }
        }
    }

    // MARK: - Standalone iPhone Fallback (Only when Watch unpaired or app not installed)

    private func startStandaloneEngine(at now: Date, config: SleepConfig) {
        engine.start(at: now, config: config)
        localMovementLevel = 0
        lastAccelMagnitude = 1.0
        sensorMode = permissions.effectiveSensorMode

        if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 0.5
            motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                let mag = sqrt(
                    data.acceleration.x * data.acceleration.x +
                    data.acceleration.y * data.acceleration.y +
                    data.acceleration.z * data.acceleration.z
                )
                let delta = abs(mag - self.lastAccelMagnitude)
                self.lastAccelMagnitude = mag
                self.localMovementLevel = (self.localMovementLevel * 0.7) + (delta * 0.3)
            }
        }

        syncFromLocalEngine(now: now)

        localEvaluationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickStandaloneEngine()
            }
        }
    }

    private func tickStandaloneEngine() {
        guard !connectivity.hasWatchAuthority else {
            stopLocalSensorsAndTimers()
            return
        }

        let now = Date()
        let previousPhase = engine.state
        let sample = SampleInput(timestamp: now, movementLevel: localMovementLevel, heartRateBPM: nil)
        engine.process(sample: sample)
        syncFromLocalEngine(now: now)

        if previousPhase == .waitingForSleep,
           engine.state == .sleeping,
           let confirmedWake = engine.targetWakeDate {
            scheduleFallbackNotification(at: confirmedWake)
        }

        if engine.state == .alarming && previousPhase != .alarming {
            cancelFallbackNotification()
            startAlarmFeedback()
        }
    }

    private func syncFromLocalEngine(now: Date) {
        phase = engine.state
        sleepProgress = engine.sleepProgress
        sleepOnsetDate = engine.sleepOnsetDate
        targetWakeDate = engine.targetWakeDate
        wakeWindowStartDate = engine.wakeWindowStartDate
        currentBPM = engine.currentBPM
        movementLevel = engine.movementLevel
        remainingSeconds = engine.remainingSeconds
        statusDetail = engine.statusDetail

        if engine.state == .sleeping || engine.state == .wakeWindow,
           let wake = engine.targetWakeDate {
            remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))
        }
    }

    private func stopLocalSensorsAndTimers() {
        localEvaluationTimer?.invalidate()
        localEvaluationTimer = nil
        motionManager.stopAccelerometerUpdates()
    }

    // MARK: - Fallback UNNotification & Alarm Audio/Haptics

    private func initialFallbackWakeDate(from startDate: Date, config: SleepConfig) -> Date {
        switch config.mode {
        case .nap:
            let minutes = config.napDurationMinutes + 20
            return startDate.addingTimeInterval(TimeInterval(minutes * 60))
        case .nightCycle:
            switch config.nightSchedulingMode {
            case .byCycles:
                let minutes = config.totalNightMinutes + 20
                return startDate.addingTimeInterval(TimeInterval(minutes * 60))
            case .byTargetWakeTime:
                return SleepCycleCalculator.nextTargetWakeDate(
                    after: startDate,
                    hour: config.targetWakeHour,
                    minute: config.targetWakeMinute
                )
            }
        }
    }

    private func scheduleFallbackNotification(at targetDate: Date) {
        let clampedDate = max(Date().addingTimeInterval(5), targetDate)
        if let existing = scheduledNotificationDate, abs(existing.timeIntervalSince(clampedDate)) < 2.0 {
            return
        }
        scheduledNotificationDate = clampedDate

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.fallbackNotificationId])

        let title = "SleepCycle • Bon réveil !"
        let body = config.mode == .nap
            ? "Votre sieste de \(config.napDurationMinutes) min est terminée."
            : "C'est l'heure optimale pour vous réveiller."
        let interval = max(5, clampedDate.timeIntervalSinceNow)

        Self.enqueueFallbackNotification(
            identifier: Self.fallbackNotificationId,
            title: title,
            body: body,
            interval: interval,
            useTimeSensitive: true
        )
    }

    private nonisolated static func enqueueFallbackNotification(
        identifier: String,
        title: String,
        body: String,
        interval: TimeInterval,
        useTimeSensitive: Bool
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if #available(iOS 15.0, *) {
            content.interruptionLevel = useTimeSensitive ? .timeSensitive : .active
        }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if error != nil, useTimeSensitive {
                enqueueFallbackNotification(
                    identifier: identifier,
                    title: title,
                    body: body,
                    interval: interval,
                    useTimeSensitive: false
                )
            }
        }
    }

    private func cancelFallbackNotification() {
        scheduledNotificationDate = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [Self.fallbackNotificationId]
        )
    }

    private func startAlarmFeedback() {
        stopAlarmFeedback()
        triggerSingleAlarmPulse()
        alarmFeedbackTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .alarming else { return }
                self.triggerSingleAlarmPulse()
            }
        }
    }

    private func triggerSingleAlarmPulse() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
        AudioServicesPlaySystemSound(1005)
    }

    private func stopAlarmFeedback() {
        alarmFeedbackTimer?.invalidate()
        alarmFeedbackTimer = nil
    }

    // MARK: - Persistence

    private static func loadPersistedConfig() -> SleepConfig {
        guard let data = UserDefaults.standard.data(forKey: configStorageKey),
              let decoded = try? JSONDecoder().decode(SleepConfig.self, from: data) else {
            return SleepConfig()
        }
        return decoded.validated()
    }

    private func persistConfig(_ config: SleepConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configStorageKey)
        }
    }
}
