import Foundation

public enum SleepMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case nightCycle = "Nuit"
    case nap = "Sieste"

    public var id: String { rawValue }
}

public enum NightSchedulingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case byCycles = "Par cycles"
    case byTargetWakeTime = "Heure limite"

    public var id: String { rawValue }
}

public enum SleepPhaseState: String, CaseIterable, Codable, Sendable {
    case idle = "Repos désactivé"
    case waitingForSleep = "Veille active…"
    case sleeping = "Endormi"
    case wakeWindow = "Réveil léger"
    case alarming = "Réveil !"

    public var isActive: Bool {
        self != .idle
    }
}

public enum SensorCapabilityMode: String, CaseIterable, Codable, Sendable {
    case healthKitAndMotion
    case coreMotionFallback
    case timerFallback

    public var displayLabel: String {
        switch self {
        case .healthKitAndMotion:
            return "Santé + Mouvement"
        case .coreMotionFallback:
            return "Mouvement (sans Santé)"
        case .timerFallback:
            return "Minuteur de secours"
        }
    }
}

public enum HealthKitStatus: String, CaseIterable, Codable, Sendable {
    case checking
    case authorized
    case deniedInSettings
    case missingEntitlementSideload
    case unavailable

    public var isAuthorized: Bool {
        self == .authorized
    }

    public var displayLabel: String {
        switch self {
        case .checking:
            return "Vérification…"
        case .authorized:
            return "Autorisé"
        case .deniedInSettings:
            return "Refusé dans Réglages"
        case .missingEntitlementSideload:
            return "Indisponible (sideload)"
        case .unavailable:
            return "Non disponible"
        }
    }
}

public struct SleepConfig: Codable, Equatable, Sendable {
    public static let cycleDurationRange: ClosedRange<Int> = 45...120
    public static let numberOfCyclesRange: ClosedRange<Int> = 1...8
    public static let smartWakeWindowRange: ClosedRange<Int> = 5...45
    public static let targetWakeHourRange: ClosedRange<Int> = 0...23
    public static let targetWakeMinuteRange: ClosedRange<Int> = 0...59
    public static let napDurationRange: ClosedRange<Int> = 5...120
    public static let minOnsetStillnessSeconds: Int = 10

    public var mode: SleepMode

    public var nightSchedulingMode: NightSchedulingMode

    /// Durée d'un cycle de sommeil en minutes (45...120, défaut 90)
    public var cycleDurationMinutes: Int {
        didSet {
            cycleDurationMinutes = Self.clamp(cycleDurationMinutes, to: Self.cycleDurationRange)
        }
    }

    /// Nombre de cycles souhaités (1...8, défaut 5)
    public var numberOfCycles: Int {
        didSet {
            numberOfCycles = Self.clamp(numberOfCycles, to: Self.numberOfCyclesRange)
        }
    }

    /// Fenêtre de réveil intelligent en minutes avant la fin du dernier cycle (5...45, défaut 20)
    public var smartWakeWindowMinutes: Int {
        didSet {
            smartWakeWindowMinutes = Self.clamp(smartWakeWindowMinutes, to: Self.smartWakeWindowRange)
        }
    }

    /// Heure cible pour le mode Heure limite (0...23, défaut 7)
    public var targetWakeHour: Int {
        didSet {
            targetWakeHour = Self.clamp(targetWakeHour, to: Self.targetWakeHourRange)
        }
    }

    /// Minute cible pour le mode Heure limite (0...59, défaut 0)
    public var targetWakeMinute: Int {
        didSet {
            targetWakeMinute = Self.clamp(targetWakeMinute, to: Self.targetWakeMinuteRange)
        }
    }

    /// Durée de sieste souhaitée en minutes (5...120, défaut 20)
    public var napDurationMinutes: Int {
        didSet {
            napDurationMinutes = Self.clamp(napDurationMinutes, to: Self.napDurationRange)
        }
    }

    /// Durée d'immobilité continue requise pour confirmer l'endormissement (>= 10s, défaut 150s)
    public var onsetStillnessSeconds: Int {
        didSet {
            onsetStillnessSeconds = max(Self.minOnsetStillnessSeconds, onsetStillnessSeconds)
        }
    }

    public init(
        mode: SleepMode = .nightCycle,
        nightSchedulingMode: NightSchedulingMode = .byCycles,
        cycleDurationMinutes: Int = 90,
        numberOfCycles: Int = 5,
        smartWakeWindowMinutes: Int = 20,
        targetWakeHour: Int = 7,
        targetWakeMinute: Int = 0,
        napDurationMinutes: Int = 20,
        onsetStillnessSeconds: Int = 150
    ) {
        self.mode = mode
        self.nightSchedulingMode = nightSchedulingMode
        self.cycleDurationMinutes = Self.clamp(cycleDurationMinutes, to: Self.cycleDurationRange)
        self.numberOfCycles = Self.clamp(numberOfCycles, to: Self.numberOfCyclesRange)
        self.smartWakeWindowMinutes = Self.clamp(smartWakeWindowMinutes, to: Self.smartWakeWindowRange)
        self.targetWakeHour = Self.clamp(targetWakeHour, to: Self.targetWakeHourRange)
        self.targetWakeMinute = Self.clamp(targetWakeMinute, to: Self.targetWakeMinuteRange)
        self.napDurationMinutes = Self.clamp(napDurationMinutes, to: Self.napDurationRange)
        self.onsetStillnessSeconds = max(Self.minOnsetStillnessSeconds, onsetStillnessSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case nightSchedulingMode
        case cycleDurationMinutes
        case numberOfCycles
        case smartWakeWindowMinutes
        case targetWakeHour
        case targetWakeMinute
        case napDurationMinutes
        case onsetStillnessSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try container.decodeIfPresent(SleepMode.self, forKey: .mode) ?? .nightCycle
        let nightSchedulingMode = try container.decodeIfPresent(NightSchedulingMode.self, forKey: .nightSchedulingMode) ?? .byCycles
        let cycleDuration = try container.decodeIfPresent(Int.self, forKey: .cycleDurationMinutes) ?? 90
        let numberOfCycles = try container.decodeIfPresent(Int.self, forKey: .numberOfCycles) ?? 5
        let smartWakeWindow = try container.decodeIfPresent(Int.self, forKey: .smartWakeWindowMinutes) ?? 20
        let targetHour = try container.decodeIfPresent(Int.self, forKey: .targetWakeHour) ?? 7
        let targetMinute = try container.decodeIfPresent(Int.self, forKey: .targetWakeMinute) ?? 0
        let napDuration = try container.decodeIfPresent(Int.self, forKey: .napDurationMinutes) ?? 20
        let onsetStillness = try container.decodeIfPresent(Int.self, forKey: .onsetStillnessSeconds) ?? 150

        self.init(
            mode: mode,
            nightSchedulingMode: nightSchedulingMode,
            cycleDurationMinutes: cycleDuration,
            numberOfCycles: numberOfCycles,
            smartWakeWindowMinutes: smartWakeWindow,
            targetWakeHour: targetHour,
            targetWakeMinute: targetMinute,
            napDurationMinutes: napDuration,
            onsetStillnessSeconds: onsetStillness
        )
    }

    public var totalNightMinutes: Int {
        cycleDurationMinutes * numberOfCycles
    }

    public var formattedTargetWakeTime: String {
        String(format: "%02d:%02d", targetWakeHour, targetWakeMinute)
    }

    public func validated() -> SleepConfig {
        SleepConfig(
            mode: mode,
            nightSchedulingMode: nightSchedulingMode,
            cycleDurationMinutes: cycleDurationMinutes,
            numberOfCycles: numberOfCycles,
            smartWakeWindowMinutes: smartWakeWindowMinutes,
            targetWakeHour: targetWakeHour,
            targetWakeMinute: targetWakeMinute,
            napDurationMinutes: napDurationMinutes,
            onsetStillnessSeconds: onsetStillnessSeconds
        )
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
