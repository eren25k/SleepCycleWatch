import SwiftUI

struct HomeView: View {
    @ObservedObject var detector: SleepDetector
    @ObservedObject var alarmManager: AlarmManager
    @ObservedObject var connectivity: WatchConnectivityManager

    @State private var activeParameter: CrownParameter = .numberOfCycles
    @State private var crownValue: Double = 5

    private enum CrownParameter: Equatable {
        case cycleDuration
        case numberOfCycles
        case targetWakeHour
        case targetWakeMinute
        case smartWakeWindow
        case napDuration

        var bounds: ClosedRange<Double> {
            switch self {
            case .cycleDuration:
                return Double(SleepConfig.cycleDurationRange.lowerBound)...Double(SleepConfig.cycleDurationRange.upperBound)
            case .numberOfCycles:
                return Double(SleepConfig.numberOfCyclesRange.lowerBound)...Double(SleepConfig.numberOfCyclesRange.upperBound)
            case .targetWakeHour:
                return Double(SleepConfig.targetWakeHourRange.lowerBound)...Double(SleepConfig.targetWakeHourRange.upperBound)
            case .targetWakeMinute:
                return Double(SleepConfig.targetWakeMinuteRange.lowerBound)...Double(SleepConfig.targetWakeMinuteRange.upperBound)
            case .smartWakeWindow:
                return Double(SleepConfig.smartWakeWindowRange.lowerBound)...Double(SleepConfig.smartWakeWindowRange.upperBound)
            case .napDuration:
                return Double(SleepConfig.napDurationRange.lowerBound)...Double(SleepConfig.napDurationRange.upperBound)
            }
        }

        var step: Double {
            switch self {
            case .cycleDuration, .smartWakeWindow, .napDuration:
                return 5
            case .numberOfCycles, .targetWakeHour, .targetWakeMinute:
                return 1
            }
        }
    }

    private var config: SleepConfig {
        detector.config
    }

    private var accentColor: Color {
        config.mode == .nightCycle ? .indigo : .teal
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        config.mode == .nightCycle
                            ? Color(red: 0.07, green: 0.08, blue: 0.24)
                            : Color(red: 0.04, green: 0.16, blue: 0.21),
                        Color.black
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 8) {
                        statusBadgeRow

                        modeSelector

                        if config.mode == .nightCycle {
                            nightSchedulingSelector
                            nightCard
                        } else {
                            napCard
                        }

                        wakePreviewCard

                        startSessionButton
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 10)
                }
                .focusable(true)
                .digitalCrownRotation(
                    $crownValue,
                    from: activeParameter.bounds.lowerBound,
                    through: activeParameter.bounds.upperBound,
                    by: activeParameter.step,
                    sensitivity: .medium,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )
                .onChange(of: crownValue) { _, newValue in
                    applyCrownValue(newValue)
                }
                .onChange(of: config) { _, _ in
                    syncCrownFromConfig()
                }
                .onAppear {
                    ensureValidActiveParameter()
                    syncCrownFromConfig()
                }
            }
            .navigationTitle("SleepCycle")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Status Badge

    private var statusBadgeRow: some View {
        Button {
            if detector.healthKitStatus != .authorized {
                detector.refreshAndRequestHealthKitAuthorization()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: detector.healthKitStatus.isAuthorized ? "heart.fill" : "gyroscope")
                    .font(.system(size: 10))
                    .foregroundStyle(detector.healthKitStatus.isAuthorized ? .pink : .mint)

                VStack(alignment: .leading, spacing: 0) {
                    Text(detector.sensorMode.displayLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text("Santé : \(detector.healthKitStatus.displayLabel)")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Circle()
                    .fill(connectivity.isReachable ? Color.green : Color.gray.opacity(0.5))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minHeight: 32)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Mode & Scheduling Toggles

    private var modeSelector: some View {
        HStack(spacing: 6) {
            ForEach(SleepMode.allCases) { mode in
                let isSelected = config.mode == mode
                Button {
                    var updated = config
                    updated.mode = mode
                    detector.updateConfig(updated)
                    ensureValidActiveParameter()
                    syncCrownFromConfig()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode == .nightCycle ? "moon.stars.fill" : "powersleep")
                            .font(.caption2)
                        Text(mode.rawValue)
                            .font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(
                        isSelected
                            ? (mode == .nightCycle ? Color.indigo : Color.teal)
                            : Color.white.opacity(0.10),
                        in: Capsule()
                    )
                    .foregroundStyle(isSelected ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var nightSchedulingSelector: some View {
        HStack(spacing: 5) {
            ForEach(NightSchedulingMode.allCases) { sched in
                let isSelected = config.nightSchedulingMode == sched
                Button {
                    var updated = config
                    updated.nightSchedulingMode = sched
                    detector.updateConfig(updated)
                    ensureValidActiveParameter()
                    syncCrownFromConfig()
                } label: {
                    Text(sched.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(
                            isSelected ? Color.indigo.opacity(0.65) : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Parameter Cards

    private var nightCard: some View {
        VStack(spacing: 6) {
            metricRow(
                title: "Cycle",
                value: "\(config.cycleDurationMinutes) min",
                parameter: .cycleDuration,
                onMinus: { adjustCycleDuration(-5) },
                onPlus: { adjustCycleDuration(5) }
            )

            Divider().opacity(0.18)

            if config.nightSchedulingMode == .byCycles {
                metricRow(
                    title: "Cycles",
                    value: "\(config.numberOfCycles) (\(formattedTotalDuration))",
                    parameter: .numberOfCycles,
                    onMinus: { adjustNumberOfCycles(-1) },
                    onPlus: { adjustNumberOfCycles(1) }
                )
            } else {
                metricRow(
                    title: "Heure",
                    value: String(format: "%02dh", config.targetWakeHour),
                    parameter: .targetWakeHour,
                    onMinus: { adjustTargetHour(-1) },
                    onPlus: { adjustTargetHour(1) }
                )

                Divider().opacity(0.18)

                metricRow(
                    title: "Minutes",
                    value: String(format: "%02d", config.targetWakeMinute),
                    parameter: .targetWakeMinute,
                    onMinus: { adjustTargetMinute(-5) },
                    onPlus: { adjustTargetMinute(5) }
                )
            }

            Divider().opacity(0.18)

            metricRow(
                title: "Fenêtre",
                value: "\(config.smartWakeWindowMinutes) min",
                parameter: .smartWakeWindow,
                onMinus: { adjustWakeWindow(-5) },
                onPlus: { adjustWakeWindow(5) }
            )
        }
        .padding(8)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var napCard: some View {
        VStack(spacing: 8) {
            Button {
                selectParameter(.napDuration)
            } label: {
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(config.napDurationMinutes)")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(.teal)
                        Text("min")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                    Text("Couronne active")
                        .font(.system(size: 9))
                        .foregroundStyle(activeParameter == .napDuration ? .teal : .secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.plain)

            HStack(spacing: 14) {
                adjustButton(systemName: "minus") {
                    selectParameter(.napDuration)
                    adjustNapDuration(-5)
                }
                adjustButton(systemName: "plus") {
                    selectParameter(.napDuration)
                    adjustNapDuration(5)
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg")
                    .font(.caption2)
                    .foregroundStyle(.teal)
                Text("Démarre pile à l'endormissement")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(activeParameter == .napDuration ? Color.teal.opacity(0.5) : Color.clear, lineWidth: 1)
                )
        )
    }

    // MARK: - Live Wake Preview

    private var wakePreviewCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let estimatedOnset = context.date.addingTimeInterval(TimeInterval(config.onsetStillnessSeconds))
            let plan = SleepCycleCalculator.computeWakePlan(onset: estimatedOnset, config: config)
            let wakeText = plan.optimalWakeDate.formatted(date: .omitted, time: .shortened)

            HStack(spacing: 6) {
                Image(systemName: "alarm.fill")
                    .font(.caption2)
                    .foregroundStyle(accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Réveil estimé ~\(wakeText)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                    if config.mode == .nightCycle {
                        if config.nightSchedulingMode == .byTargetWakeTime {
                            Text(plan.plannedCycles > 0
                                 ? "\(plan.plannedCycles) cycles complets (limite \(config.formattedTargetWakeTime))"
                                 : "Moins d'1 cycle avant \(config.formattedTargetWakeTime)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        } else {
                            let winText = plan.wakeWindowStartDate.formatted(date: .omitted, time: .shortened)
                            Text("Fenêtre \(winText) – \(wakeText)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Sieste \(config.napDurationMinutes) min après endormissement")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Primary CTA

    private var startSessionButton: some View {
        Button {
            detector.startSession(config: config, alarmManager: alarmManager)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "bed.double.fill")
                    .font(.caption)
                Text("Lancer la session")
                    .font(.caption.bold())
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(accentColor.gradient, in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func metricRow(
        title: String,
        value: String,
        parameter: CrownParameter,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        let isFocused = activeParameter == parameter
        return HStack(spacing: 4) {
            Button {
                selectParameter(parameter)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(title)
                            .font(.system(size: 10))
                            .foregroundStyle(isFocused ? accentColor : .secondary)
                        if isFocused {
                            Image(systemName: "digitalcrown.arrow.clockwise.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(accentColor)
                        }
                    }
                    Text(value)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                adjustButton(systemName: "minus") {
                    selectParameter(parameter)
                    onMinus()
                }
                adjustButton(systemName: "plus") {
                    selectParameter(parameter)
                    onPlus()
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            isFocused ? accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private func adjustButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption2.bold())
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.16), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var formattedTotalDuration: String {
        let total = config.cycleDurationMinutes * config.numberOfCycles
        let h = total / 60
        let m = total % 60
        return m == 0 ? "\(h)h" : "\(h)h\(String(format: "%02d", m))"
    }

    private func selectParameter(_ parameter: CrownParameter) {
        activeParameter = parameter
        syncCrownFromConfig()
    }

    private func ensureValidActiveParameter() {
        if config.mode == .nap {
            activeParameter = .napDuration
        } else if config.nightSchedulingMode == .byCycles {
            if activeParameter == .napDuration || activeParameter == .targetWakeHour || activeParameter == .targetWakeMinute {
                activeParameter = .numberOfCycles
            }
        } else {
            if activeParameter == .napDuration || activeParameter == .numberOfCycles {
                activeParameter = .targetWakeHour
            }
        }
    }

    private func syncCrownFromConfig() {
        switch activeParameter {
        case .cycleDuration:
            crownValue = Double(config.cycleDurationMinutes)
        case .numberOfCycles:
            crownValue = Double(config.numberOfCycles)
        case .targetWakeHour:
            crownValue = Double(config.targetWakeHour)
        case .targetWakeMinute:
            crownValue = Double(config.targetWakeMinute)
        case .smartWakeWindow:
            crownValue = Double(config.smartWakeWindowMinutes)
        case .napDuration:
            crownValue = Double(config.napDurationMinutes)
        }
    }

    private func applyCrownValue(_ newValue: Double) {
        let rounded = Int(newValue.rounded())
        var updated = config
        switch activeParameter {
        case .cycleDuration:
            let snapped = (rounded / 5) * 5
            updated.cycleDurationMinutes = snapped
        case .numberOfCycles:
            updated.numberOfCycles = rounded
        case .targetWakeHour:
            updated.targetWakeHour = rounded
        case .targetWakeMinute:
            updated.targetWakeMinute = rounded
        case .smartWakeWindow:
            let snapped = (rounded / 5) * 5
            updated.smartWakeWindowMinutes = snapped
        case .napDuration:
            let snapped = (rounded / 5) * 5
            updated.napDurationMinutes = snapped
        }
        if updated != config {
            detector.updateConfig(updated)
        }
    }

    private func adjustCycleDuration(_ delta: Int) {
        var updated = config
        updated.cycleDurationMinutes += delta
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }

    private func adjustNumberOfCycles(_ delta: Int) {
        var updated = config
        updated.numberOfCycles += delta
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }

    private func adjustTargetHour(_ delta: Int) {
        var updated = config
        let next = (updated.targetWakeHour + delta + 24) % 24
        updated.targetWakeHour = next
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }

    private func adjustTargetMinute(_ delta: Int) {
        var updated = config
        let next = (updated.targetWakeMinute + delta + 60) % 60
        updated.targetWakeMinute = next
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }

    private func adjustWakeWindow(_ delta: Int) {
        var updated = config
        updated.smartWakeWindowMinutes += delta
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }

    private func adjustNapDuration(_ delta: Int) {
        var updated = config
        updated.napDurationMinutes += delta
        detector.updateConfig(updated)
        syncCrownFromConfig()
    }
}
