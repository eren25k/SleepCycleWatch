import Foundation
import HealthKit
import CoreMotion
import Combine

final class SleepDetector: NSObject, ObservableObject {
    @Published var state: SleepPhaseState = .idle
    @Published var currentBPM: Double = 0
    @Published var baselineBPM: Double = 0
    @Published var movementLevel: Double = 0
    @Published var sleepOnsetDate: Date?
    @Published var targetWakeDate: Date?
    @Published var wakeWindowStartDate: Date?
    @Published var remainingSeconds: Int = 0
    @Published var statusDetail: String = ""

    private let healthStore = HKHealthStore()
    private let motionManager = CMMotionManager()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?

    private var evaluationTimer: Timer?
    private var sessionStartDate: Date?
    private var calibrationSamples: [Double] = []
    private var stillnessSeconds: Int = 0
    private var lastAccelMagnitude: Double = 1.0

    private var currentMode: SleepMode = .nightCycle
    private var currentConfig = SleepConfig()
    private weak var alarmManager: AlarmManager?

    // Seuils de détection (ajustés pour poignet immobile + baisse cardiaque)
    private let calibrationDuration: TimeInterval = 30
    private let stillnessThreshold: Double = 0.035
    private let requiredStillnessForSleepSeconds: Int = 180 // 3 minutes d'immobilité continue + baisse FC

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false)
            return
        }
        let readTypes: Set<HKObjectType> = [
            HKObjectType.quantityType(forIdentifier: .heartRate)!
        ]
        let shareTypes: Set<HKSampleType> = [
            HKObjectType.workoutType()
        ]
        healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { success, _ in
            DispatchQueue.main.async {
                completion(success)
            }
        }
    }

    func startSession(mode: SleepMode, config: SleepConfig, alarmManager: AlarmManager) {
        stopSession()

        self.currentMode = mode
        self.currentConfig = config
        self.alarmManager = alarmManager

        self.sessionStartDate = Date()
        self.calibrationSamples = []
        self.stillnessSeconds = 0
        self.sleepOnsetDate = nil
        self.targetWakeDate = nil
        self.wakeWindowStartDate = nil
        self.baselineBPM = 0
        self.remainingSeconds = 0

        if mode == .nap && !config.napWaitForSleepOnset {
            // Mode sieste avec démarrage immédiat sans attendre l'endormissement
            let now = Date()
            let wake = now.addingTimeInterval(TimeInterval(config.napDurationMinutes * 60))
            self.sleepOnsetDate = now
            self.targetWakeDate = wake
            self.wakeWindowStartDate = wake
            self.state = .sleeping
            self.statusDetail = "Minuteur lancé immédiatement"
            alarmManager.scheduleSmartAlarm(at: wake)
        } else {
            self.state = .calibrating
            self.statusDetail = "Restez calme 30s pour calibrer votre pouls…"
        }

        startWorkoutKeepAlive()
        startAccelerometer()
        startEvaluationLoop()
    }

    func markAsleepNow() {
        guard state == .calibrating || state == .waitingForSleep else { return }
        confirmSleepOnset(at: Date())
    }

    func stopSession() {
        evaluationTimer?.invalidate()
        evaluationTimer = nil

        motionManager.stopAccelerometerUpdates()

        workoutSession?.end()
        workoutSession = nil
        workoutBuilder = nil

        alarmManager?.stopAlarm()

        DispatchQueue.main.async {
            self.state = .idle
            self.statusDetail = ""
            self.remainingSeconds = 0
        }
    }

    // MARK: - Keep-Alive via HKWorkoutSession

    private func startWorkoutKeepAlive() {
        let config = HKWorkoutConfiguration()
        config.activityType = .mindAndBody
        config.locationType = .indoor

        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)

            session.delegate = self
            builder.delegate = self

            self.workoutSession = session
            self.workoutBuilder = builder

            let now = Date()
            session.startActivity(with: now)
            builder.beginCollection(withStart: now) { _, _ in }
        } catch {
            DispatchQueue.main.async {
                self.statusDetail = "Erreur capteur: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Accéléromètre

    private func startAccelerometer() {
        guard motionManager.isAccelerometerAvailable else { return }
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
            // Lissage exponentiel du niveau de mouvement
            self.movementLevel = (self.movementLevel * 0.7) + (delta * 0.3)
        }
    }

    // MARK: - Boucle d'évaluation (1 Hz)

    private func startEvaluationLoop() {
        evaluationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let now = Date()

        switch state {
        case .calibrating:
            if currentBPM > 0 {
                calibrationSamples.append(currentBPM)
            }
            if let start = sessionStartDate, now.timeIntervalSince(start) >= calibrationDuration {
                if !calibrationSamples.isEmpty {
                    baselineBPM = calibrationSamples.reduce(0, +) / Double(calibrationSamples.count)
                }
                state = .waitingForSleep
                statusDetail = "Détection d'endormissement active…"
            }

        case .waitingForSleep:
            let isStill = movementLevel < stillnessThreshold
            let hrDropped = (baselineBPM <= 0) || (currentBPM <= 0) || (currentBPM <= baselineBPM * 0.94)

            if isStill && hrDropped {
                stillnessSeconds += 1
            } else if !isStill {
                stillnessSeconds = max(0, stillnessSeconds - 5)
            }

            let progress = Int((Double(stillnessSeconds) / Double(requiredStillnessForSleepSeconds)) * 100)
            statusDetail = "Immobilité: \(min(progress, 100))%"

            if stillnessSeconds >= requiredStillnessForSleepSeconds {
                confirmSleepOnset(at: now)
            }

        case .sleeping:
            guard let wake = targetWakeDate else { return }
            remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))

            if let windowStart = wakeWindowStartDate, now >= windowStart, currentMode == .nightCycle {
                state = .wakeWindow
                statusDetail = "Fenêtre de réveil léger ouverte"
            } else if now >= wake {
                triggerWakeUp()
            }

        case .wakeWindow:
            guard let wake = targetWakeDate else { return }
            remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))

            // Réveil anticipé si micro-mouvement ou remontée cardiaque (= sommeil léger)
            let lightSleepMovement = movementLevel > 0.045
            let lightSleepHR = (baselineBPM > 0 && currentBPM >= baselineBPM * 0.98)

            if lightSleepMovement || lightSleepHR || now >= wake {
                triggerWakeUp()
            }

        case .alarming, .idle:
            break
        }
    }

    private func confirmSleepOnset(at onset: Date) {
        self.sleepOnsetDate = onset

        if currentMode == .nap {
            let duration = TimeInterval(currentConfig.napDurationMinutes * 60)
            let wake = onset.addingTimeInterval(duration)
            self.targetWakeDate = wake
            self.wakeWindowStartDate = wake
            self.remainingSeconds = Int(duration)
            self.state = .sleeping
            self.statusDetail = "Endormi • Minuteur sieste lancé"
            alarmManager?.scheduleSmartAlarm(at: wake)
        } else {
            let totalMinutes = currentConfig.cycleDurationMinutes * currentConfig.numberOfCycles
            let wake = onset.addingTimeInterval(TimeInterval(totalMinutes * 60))
            let windowSec = TimeInterval(currentConfig.smartWakeWindowMinutes * 60)
            let windowStart = max(onset, wake.addingTimeInterval(-windowSec))

            self.targetWakeDate = wake
            self.wakeWindowStartDate = windowStart
            self.remainingSeconds = Int(wake.timeIntervalSince(onset))
            self.state = .sleeping
            self.statusDetail = "\(currentConfig.numberOfCycles) cycles programmés"
            alarmManager?.scheduleSmartAlarm(at: wake)
        }
    }

    private func triggerWakeUp() {
        state = .alarming
        statusDetail = "Bon réveil !"
        remainingSeconds = 0
        alarmManager?.triggerImmediateAlarm()
    }
}

// MARK: - HKWorkoutSessionDelegate & HKLiveWorkoutBuilderDelegate

extension SleepDetector: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {}

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    func workoutBuilder(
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
        DispatchQueue.main.async {
            self.currentBPM = bpm
        }
    }
}
