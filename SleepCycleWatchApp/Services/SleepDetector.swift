import Foundation
import HealthKit
import CoreMotion
import Combine

final class SleepDetector: NSObject, ObservableObject {
    @Published var state: SleepPhaseState = .idle
    @Published var currentBPM: Double = 0
    @Published var baselineBPM: Double = 0
    @Published var movementLevel: Double = 0
    @Published var sleepProgress: Double = 0 // 0.0 -> 1.0 vers l'endormissement
    @Published var sleepOnsetDate: Date?
    @Published var targetWakeDate: Date?
    @Published var wakeWindowStartDate: Date?
    @Published var remainingSeconds: Int = 0
    @Published var healthKitActive: Bool = false
    @Published var statusDetail: String = ""

    private let healthStore = HKHealthStore()
    private let motionManager = CMMotionManager()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?

    private var evaluationTimer: Timer?
    private var sessionStartDate: Date?
    private var calibrationSamples: [Double] = []
    private var stillnessSeconds: Int = 0
    private var stillnessStartDate: Date?
    private var lastAccelMagnitude: Double = 1.0

    private var currentMode: SleepMode = .nightCycle
    private var currentConfig = SleepConfig()
    private weak var alarmManager: AlarmManager?

    // Seuils optimisés pour détecter l'endormissement réel et rétro-dater l'heure exacte
    private let stillnessThreshold: Double = 0.032
    private let requiredStillnessForSleepSeconds: Int = 150 // 2m30 d'immobilité continue (rétro-daté au début de l'immobilité)

    func startSession(mode: SleepMode, config: SleepConfig, alarmManager: AlarmManager) {
        stopSession()

        self.currentMode = mode
        self.currentConfig = config
        self.alarmManager = alarmManager

        let now = Date()
        self.sessionStartDate = now
        self.calibrationSamples = []
        self.stillnessSeconds = 0
        self.stillnessStartDate = nil
        self.sleepOnsetDate = nil
        self.targetWakeDate = nil
        self.wakeWindowStartDate = nil
        self.baselineBPM = 0
        self.remainingSeconds = 0
        self.sleepProgress = 0
        self.state = .waitingForSleep
        self.statusDetail = "Détection automatique active…"

        // Alarme de secours maximale au cas où l'app serait suspendue sans HealthKit
        let fallbackMinutes = mode == .nap
            ? config.napDurationMinutes + 20
            : (config.cycleDurationMinutes * config.numberOfCycles) + 20
        alarmManager.scheduleSmartAlarm(at: now.addingTimeInterval(TimeInterval(fallbackMinutes * 60)))

        // Démarre l'accéléromètre immédiatement (ne nécessite aucun entitlement payant)
        startAccelerometer()
        startEvaluationLoop()

        // Tente d'activer HealthKit en bonus (pouls + maintien en arrière-plan) sans jamais bloquer si absent
        tryStartHealthKitIfAvailable()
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
            self.sleepProgress = 0
        }
    }

    // MARK: - HealthKit optionnel (ne bloque jamais l'app si absent en sideload)

    private func tryStartHealthKitIfAvailable() {
        guard HKHealthStore.isHealthDataAvailable(),
              let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            DispatchQueue.main.async { self.healthKitActive = false }
            return
        }

        let readTypes: Set<HKObjectType> = [hrType]
        let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType()]

        healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { [weak self] success, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                self.healthKitActive = success
                if success {
                    self.startWorkoutKeepAlive()
                }
            }
        }
    }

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
                self.healthKitActive = false
            }
        }
    }

    // MARK: - Accéléromètre (CoreMotion)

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
        case .waitingForSleep:
            // Calibration continue du pouls de base pendant les premières 30s si HealthKit est actif
            if let start = sessionStartDate, now.timeIntervalSince(start) <= 30, currentBPM > 0 {
                calibrationSamples.append(currentBPM)
                baselineBPM = calibrationSamples.reduce(0, +) / Double(calibrationSamples.count)
            }

            let isStill = movementLevel < stillnessThreshold
            let hrDropped = !healthKitActive || baselineBPM <= 0 || currentBPM <= 0 || (currentBPM <= baselineBPM * 0.95)

            if isStill && hrDropped {
                if stillnessStartDate == nil {
                    stillnessStartDate = now
                }
                stillnessSeconds += 1
            } else if !isStill {
                stillnessSeconds = max(0, stillnessSeconds - 6)
                if stillnessSeconds == 0 {
                    stillnessStartDate = nil
                }
            }

            sleepProgress = min(1.0, Double(stillnessSeconds) / Double(requiredStillnessForSleepSeconds))
            let pct = Int(sleepProgress * 100)
            statusDetail = isStill ? "Endormissement détecté à \(pct)%" : "Mouvement détecté…"

            if stillnessSeconds >= requiredStillnessForSleepSeconds {
                // Rétro-date l'endormissement au moment exact où l'immobilité a commencé
                let exactOnset = stillnessStartDate ?? now.addingTimeInterval(-TimeInterval(requiredStillnessForSleepSeconds))
                confirmSleepOnset(at: exactOnset)
            }

        case .sleeping:
            guard let wake = targetWakeDate else { return }
            remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))

            if let windowStart = wakeWindowStartDate, now >= windowStart, currentMode == .nightCycle {
                state = .wakeWindow
                statusDetail = "Fenêtre de réveil léger"
            } else if now >= wake {
                triggerWakeUp()
            }

        case .wakeWindow:
            guard let wake = targetWakeDate else { return }
            remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))

            let lightSleepMovement = movementLevel > 0.045
            let lightSleepHR = (healthKitActive && baselineBPM > 0 && currentBPM >= baselineBPM * 0.98)

            if lightSleepMovement || lightSleepHR || now >= wake {
                triggerWakeUp()
            }

        case .alarming, .idle:
            break
        }
    }

    private func confirmSleepOnset(at onset: Date) {
        self.sleepOnsetDate = onset
        let now = Date()

        if currentMode == .nap {
            let duration = TimeInterval(currentConfig.napDurationMinutes * 60)
            let wake = max(now.addingTimeInterval(5), onset.addingTimeInterval(duration))
            self.targetWakeDate = wake
            self.wakeWindowStartDate = wake
            self.remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))
            self.state = .sleeping
            self.statusDetail = "Sieste en cours (\(currentConfig.napDurationMinutes) min)"
            alarmManager?.scheduleSmartAlarm(at: wake)
        } else {
            let totalMinutes = currentConfig.cycleDurationMinutes * currentConfig.numberOfCycles
            let wake = max(now.addingTimeInterval(5), onset.addingTimeInterval(TimeInterval(totalMinutes * 60)))
            let windowSec = TimeInterval(currentConfig.smartWakeWindowMinutes * 60)
            let windowStart = max(now, wake.addingTimeInterval(-windowSec))

            self.targetWakeDate = wake
            self.wakeWindowStartDate = windowStart
            self.remainingSeconds = max(0, Int(wake.timeIntervalSince(now)))
            self.state = .sleeping
            self.statusDetail = "\(currentConfig.numberOfCycles) cycles • réveil optimal"
            alarmManager?.scheduleSmartAlarm(at: wake)
        }
    }

    private func triggerWakeUp() {
        state = .alarming
        statusDetail = "Réveil en phase légère"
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

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.healthKitActive = false
        }
    }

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
