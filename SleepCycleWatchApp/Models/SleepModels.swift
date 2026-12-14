import Foundation

enum SleepMode: String, CaseIterable, Identifiable {
    case nightCycle = "Nuit (Cycles)"
    case nap = "Sieste"

    var id: String { rawValue }
}

enum SleepPhaseState: String {
    case idle = "Prêt"
    case calibrating = "Calibration (30s)…"
    case waitingForSleep = "En attente d'endormissement…"
    case sleeping = "Endormi"
    case wakeWindow = "Fenêtre de réveil"
    case alarming = "Réveil !"
}

struct SleepConfig {
    /// Durée d'un cycle de sommeil en minutes (ex: 90 min par défaut)
    var cycleDurationMinutes: Int = 90
    /// Nombre de cycles souhaités (ex: 5 cycles = 7h30)
    var numberOfCycles: Int = 5
    /// Fenêtre de réveil intelligent en minutes avant la fin du dernier cycle (ex: 20 min)
    var smartWakeWindowMinutes: Int = 20

    /// Durée de sieste souhaitée en minutes (ex: 20 min)
    var napDurationMinutes: Int = 20
    /// Démarrer le minuteur de sieste uniquement à l'endormissement détecté
    var napWaitForSleepOnset: Bool = true
}
