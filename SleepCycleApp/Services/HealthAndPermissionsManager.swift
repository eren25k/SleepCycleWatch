import Foundation
import HealthKit
import CoreMotion
import UserNotifications
import UIKit

public enum MotionPermissionStatus: Equatable, Sendable {
    case checking
    case notDetermined
    case authorized
    case denied
    case restricted
    case unavailable

    public var isAuthorized: Bool {
        self == .authorized
    }

    public var displayLabel: String {
        switch self {
        case .checking:
            return "Vérification…"
        case .notDetermined:
            return "À autoriser"
        case .authorized:
            return "Autorisé"
        case .denied:
            return "Refusé dans Réglages"
        case .restricted:
            return "Restreint"
        case .unavailable:
            return "Indisponible"
        }
    }
}

public enum NotificationPermissionStatus: Equatable, Sendable {
    case checking
    case notDetermined
    case authorized
    case provisional
    case denied

    public var isAuthorized: Bool {
        self == .authorized || self == .provisional
    }

    public var displayLabel: String {
        switch self {
        case .checking:
            return "Vérification…"
        case .notDetermined:
            return "À autoriser"
        case .authorized:
            return "Autorisées"
        case .provisional:
            return "Provisoires"
        case .denied:
            return "Refusées dans Réglages"
        }
    }
}

@MainActor
final class HealthAndPermissionsManager: NSObject, ObservableObject {
    @Published private(set) var healthKitStatus: HealthKitStatus = .checking
    @Published private(set) var needsHealthKitPrompt: Bool = false
    @Published private(set) var motionStatus: MotionPermissionStatus = .checking
    @Published private(set) var notificationStatus: NotificationPermissionStatus = .checking
    @Published private(set) var sleepFocusActive: Bool = false
    @Published private(set) var sleepFocusPreferredModeRaw: String?
    @Published private(set) var sleepFocusAutoArm: Bool = false
    @Published private(set) var sleepFocusUpdatedAt: Date?
    @Published private(set) var lastHealthKitDiagnostic: String?

    private let healthStore = HKHealthStore()
    private let motionActivityManager = CMMotionActivityManager()
    private let motionManager = CMMotionManager()
    private var focusObserver: NSObjectProtocol?

    override init() {
        super.init()
        reloadFocusFilterState()
        focusObserver = NotificationCenter.default.addObserver(
            forName: .sleepFocusFilterDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadFocusFilterState()
            }
        }
    }

    deinit {
        if let focusObserver {
            NotificationCenter.default.removeObserver(focusObserver)
        }
    }

    var isAccelerometerAvailable: Bool {
        motionManager.isAccelerometerAvailable
    }

    var effectiveSensorMode: SensorCapabilityMode {
        if healthKitStatus == .authorized && isAccelerometerAvailable {
            return .healthKitAndMotion
        } else if isAccelerometerAvailable {
            return .coreMotionFallback
        } else {
            return .timerFallback
        }
    }

    func refreshAllStatuses() async {
        reloadFocusFilterState()
        async let hk: Void = refreshHealthKitStatus()
        async let motion: Void = refreshMotionStatus()
        async let notif: Void = refreshNotificationStatus()
        _ = await (hk, motion, notif)
    }

    func requestAllPermissions() async {
        await requestHealthKitAuthorization()
        await requestMotionAuthorization()
        await requestNotificationAuthorization()
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func reloadFocusFilterState() {
        let state = SleepFocusStorage.readState()
        sleepFocusActive = state.isActive
        sleepFocusPreferredModeRaw = state.preferredModeRaw
        sleepFocusAutoArm = state.autoArm
        sleepFocusUpdatedAt = state.updatedAt
    }

    // MARK: - HealthKit

    private func healthKitShareTypes() -> Set<HKSampleType> {
        var types: Set<HKSampleType> = [HKObjectType.workoutType()]
        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleepType)
        }
        return types
    }

    private func healthKitReadTypes() -> Set<HKObjectType> {
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) {
            types.insert(heartRateType)
        }
        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleepType)
        }
        return types
    }

    func refreshHealthKitStatus() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            healthKitStatus = .unavailable
            needsHealthKitPrompt = false
            lastHealthKitDiagnostic = "Santé non disponible sur cet appareil."
            return
        }

        let shareTypes = healthKitShareTypes()
        let readTypes = healthKitReadTypes()

        do {
            let requestStatus = try await getRequestStatus(toShare: shareTypes, read: readTypes)
            switch requestStatus {
            case .unnecessary:
                needsHealthKitPrompt = false
                healthKitStatus = evaluateShareAuthorizationStatus(shareTypes: shareTypes)
                if healthKitStatus == .deniedInSettings {
                    lastHealthKitDiagnostic = "Autorisation refusée. Activez HealthKit dans Réglages > Santé."
                } else {
                    lastHealthKitDiagnostic = nil
                }
            case .shouldRequest:
                let currentShare = evaluateShareAuthorizationStatus(shareTypes: shareTypes)
                if currentShare == .authorized {
                    needsHealthKitPrompt = false
                    healthKitStatus = .authorized
                    lastHealthKitDiagnostic = nil
                } else {
                    needsHealthKitPrompt = true
                    healthKitStatus = .checking
                    lastHealthKitDiagnostic = "Demande d'autorisation requise."
                }
            case .unknown:
                needsHealthKitPrompt = true
                healthKitStatus = evaluateShareAuthorizationStatus(shareTypes: shareTypes)
            @unknown default:
                needsHealthKitPrompt = true
                healthKitStatus = .checking
            }
        } catch {
            needsHealthKitPrompt = false
            classifyHealthKitError(error, shareTypes: shareTypes)
        }
    }

    @discardableResult
    func requestHealthKitAuthorization() async -> HealthKitStatus {
        guard HKHealthStore.isHealthDataAvailable() else {
            healthKitStatus = .unavailable
            needsHealthKitPrompt = false
            lastHealthKitDiagnostic = "Santé non disponible sur cet appareil."
            return .unavailable
        }

        let shareTypes = healthKitShareTypes()
        let readTypes = healthKitReadTypes()

        do {
            let success = try await performHealthKitAuthorizationRequest(toShare: shareTypes, read: readTypes)
            needsHealthKitPrompt = false
            let evaluated = evaluateShareAuthorizationStatus(shareTypes: shareTypes)
            if evaluated == .authorized {
                healthKitStatus = .authorized
                lastHealthKitDiagnostic = nil
            } else if success {
                healthKitStatus = evaluated
                lastHealthKitDiagnostic = evaluated == .deniedInSettings
                    ? "Accès écriture Santé refusé. Vérifiez Réglages > Santé > SleepCycle."
                    : nil
            } else {
                healthKitStatus = .deniedInSettings
                lastHealthKitDiagnostic = "Autorisation HealthKit non accordée."
            }
        } catch {
            needsHealthKitPrompt = false
            classifyHealthKitError(error, shareTypes: shareTypes)
        }

        return healthKitStatus
    }

    /// Queries authorizationStatus ONLY for share/write types (`workoutType`, `sleepAnalysis`),
    /// NEVER on read-only `heartRate` (Apple returns `.sharingDenied` for read-only types).
    private func evaluateShareAuthorizationStatus(shareTypes: Set<HKSampleType>) -> HealthKitStatus {
        var hasAuthorized = false
        var hasDenied = false

        for type in shareTypes {
            switch healthStore.authorizationStatus(for: type) {
            case .sharingAuthorized:
                hasAuthorized = true
            case .sharingDenied:
                hasDenied = true
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }

        if hasAuthorized {
            return .authorized
        }
        if hasDenied {
            return .deniedInSettings
        }
        return .checking
    }

    private func classifyHealthKitError(_ error: Error, shareTypes: Set<HKSampleType>) {
        let nsError = error as NSError
        let message = "\(nsError.localizedDescription) \(nsError.userInfo)".lowercased()

        let looksLikeEntitlementIssue =
            message.contains("entitlement") ||
            message.contains("com.apple.developer.healthkit") ||
            message.contains("missing") ||
            message.contains("signing") ||
            (nsError.domain == HKError.errorDomain &&
             (nsError.code == HKError.Code.errorHealthDataUnavailable.rawValue ||
              nsError.code == HKError.Code.errorInvalidArgument.rawValue ||
              nsError.code == HKError.Code.errorDatabaseInaccessible.rawValue ||
              nsError.code == HKError.Code.errorAuthorizationNotDetermined.rawValue))

        if looksLikeEntitlementIssue {
            healthKitStatus = .missingEntitlementSideload
            lastHealthKitDiagnostic = "Entitlement HealthKit retiré par le sideload (Apple ID gratuit). Le mode CoreMotion reste actif."
            return
        }

        if nsError.domain == HKError.errorDomain &&
            nsError.code == HKError.Code.errorAuthorizationDenied.rawValue {
            healthKitStatus = .deniedInSettings
            lastHealthKitDiagnostic = "Accès HealthKit refusé dans les réglages iOS."
            return
        }

        let shareStatus = evaluateShareAuthorizationStatus(shareTypes: shareTypes)
        if shareStatus == .authorized {
            healthKitStatus = .authorized
            lastHealthKitDiagnostic = nil
        } else if shareStatus == .deniedInSettings {
            healthKitStatus = .deniedInSettings
            lastHealthKitDiagnostic = nsError.localizedDescription
        } else {
            healthKitStatus = .missingEntitlementSideload
            lastHealthKitDiagnostic = "HealthKit indisponible (\(nsError.localizedDescription)). Secours CoreMotion actif."
        }
    }

    private func getRequestStatus(
        toShare shareTypes: Set<HKSampleType>,
        read readTypes: Set<HKObjectType>
    ) async throws -> HKAuthorizationRequestStatus {
        try await withCheckedThrowingContinuation { continuation in
            healthStore.getRequestStatusForAuthorization(toShare: shareTypes, read: readTypes) { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    private func performHealthKitAuthorizationRequest(
        toShare shareTypes: Set<HKSampleType>,
        read readTypes: Set<HKObjectType>
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: success)
                }
            }
        }
    }

    // MARK: - CoreMotion

    func refreshMotionStatus() async {
        guard CMMotionActivityManager.isActivityAvailable() || motionManager.isAccelerometerAvailable else {
            motionStatus = .unavailable
            return
        }

        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized:
            motionStatus = .authorized
        case .denied:
            motionStatus = .denied
        case .restricted:
            motionStatus = .restricted
        case .notDetermined:
            motionStatus = .notDetermined
        @unknown default:
            motionStatus = .notDetermined
        }
    }

    @discardableResult
    func requestMotionAuthorization() async -> MotionPermissionStatus {
        guard CMMotionActivityManager.isActivityAvailable() else {
            motionStatus = motionManager.isAccelerometerAvailable ? .authorized : .unavailable
            return motionStatus
        }

        let end = Date()
        let start = end.addingTimeInterval(-60)

        await withCheckedContinuation { continuation in
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            motionActivityManager.queryActivityStarting(from: start, to: end, to: queue) { _, _ in
                continuation.resume()
            }
        }

        await refreshMotionStatus()
        return motionStatus
    }

    // MARK: - Notifications

    func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized:
            notificationStatus = .authorized
        case .provisional:
            notificationStatus = .provisional
        case .denied:
            notificationStatus = .denied
        case .notDetermined:
            notificationStatus = .notDetermined
        case .ephemeral:
            notificationStatus = .authorized
        @unknown default:
            notificationStatus = .notDetermined
        }
    }

    @discardableResult
    func requestNotificationAuthorization() async -> NotificationPermissionStatus {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            // Fall through to refresh settings
        }
        await refreshNotificationStatus()
        return notificationStatus
    }
}
