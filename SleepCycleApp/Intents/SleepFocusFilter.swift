import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

public extension Notification.Name {
    static let sleepFocusFilterDidChange = Notification.Name("SleepCycle.sleepFocusFilterDidChange")
}

public enum SleepFocusStorage {
    public static let isActiveKey = "sleepFocusFilter.isActive"
    public static let preferredModeKey = "sleepFocusFilter.preferredMode"
    public static let autoArmKey = "sleepFocusFilter.autoArm"
    public static let updatedAtKey = "sleepFocusFilter.updatedAt"

    public static func readState(defaults: UserDefaults = .standard) -> (isActive: Bool, preferredModeRaw: String?, autoArm: Bool, updatedAt: Date?) {
        let isActive = defaults.bool(forKey: isActiveKey)
        let mode = defaults.string(forKey: preferredModeKey)
        let autoArm = defaults.bool(forKey: autoArmKey)
        let timestamp = defaults.object(forKey: updatedAtKey) as? TimeInterval
        let updatedAt = timestamp.map { Date(timeIntervalSince1970: $0) }
        return (isActive, mode, autoArm, updatedAt)
    }

    public static func writeState(
        isActive: Bool,
        preferredModeRaw: String?,
        autoArm: Bool,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(isActive, forKey: isActiveKey)
        if let preferredModeRaw {
            defaults.set(preferredModeRaw, forKey: preferredModeKey)
        } else {
            defaults.removeObject(forKey: preferredModeKey)
        }
        defaults.set(autoArm, forKey: autoArmKey)
        defaults.set(Date().timeIntervalSince1970, forKey: updatedAtKey)
    }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
public enum SleepFocusModeOption: String, AppEnum, Sendable {
    case nightCycle = "Nuit"
    case nap = "Sieste"

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Mode de sommeil")
    }

    public static var caseDisplayRepresentations: [SleepFocusModeOption: DisplayRepresentation] {
        [
            .nightCycle: DisplayRepresentation(title: "Nuit (Cycles)"),
            .nap: DisplayRepresentation(title: "Sieste")
        ]
    }
}

@available(iOS 16.0, *)
public struct SleepCycleFocusFilter: SetFocusFilterIntent {
    public static var title: LocalizedStringResource = "Configurer SleepCycle"
    public static var description: IntentDescription? = IntentDescription(
        "Pré-arme SleepCycle et sélectionne votre mode de suivi lorsque Concentration Sommeil s'active."
    )

    @Parameter(title: "Mode préféré", default: .nightCycle)
    public var preferredMode: SleepFocusModeOption

    @Parameter(title: "Pré-armer le suivi", default: true)
    public var autoArmSession: Bool

    public init() {}

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "SleepCycle • \(preferredMode.rawValue)",
            subtitle: autoArmSession ? "Suivi prêt au lancement" : "Notification uniquement"
        )
    }

    public func perform() async throws -> some IntentResult {
        SleepFocusStorage.writeState(
            isActive: true,
            preferredModeRaw: preferredMode.rawValue,
            autoArm: autoArmSession
        )
        await MainActor.run {
            NotificationCenter.default.post(name: .sleepFocusFilterDidChange, object: nil)
        }
        return .result()
    }
}
#endif
