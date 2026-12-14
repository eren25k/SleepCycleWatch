import SwiftUI
import UIKit

struct SessionDashboardView: View {
    @ObservedObject var sleepManager: PhoneSleepManager
    @ObservedObject var connectivity: PhoneConnectivityManager
    @ObservedObject var permissions: HealthAndPermissionsManager

    private var accentColor: Color {
        sleepManager.config.mode == .nightCycle ? .indigo : .teal
    }

    var body: some View {
        NavigationStack {
            ZStack {
                nocturnalBackground
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        statusBadgesRow

                        if sleepManager.phase.isActive {
                            activeSessionCard
                        } else {
                            configurationView
                            previewTimelineCard
                            launchSessionButton
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("SleepCycle")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    // MARK: - Background & Header Badges

    private var nocturnalBackground: some View {
        LinearGradient(
            colors: [
                Color(red: 0.04, green: 0.05, blue: 0.12),
                sleepManager.config.mode == .nightCycle
                    ? Color(red: 0.08, green: 0.10, blue: 0.24)
                    : Color(red: 0.04, green: 0.15, blue: 0.20),
                Color(red: 0.03, green: 0.04, blue: 0.08)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var statusBadgesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                watchStatusBadge
                sensorCapabilityBadge
                if permissions.sleepFocusActive {
                    sleepFocusBadge
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var watchStatusBadge: some View {
        let label: String
        let icon: String
        let tint: Color

        if connectivity.hasWatchAuthority && connectivity.isReachable {
            label = "Watch connectée"
            icon = "applewatch.radiowaves.left.and.right"
            tint = .mint
        } else if connectivity.hasWatchAuthority {
            label = "Watch jumelée"
            icon = "applewatch"
            tint = .indigo
        } else {
            label = "iPhone autonome"
            icon = "iphone"
            tint = .teal
        }

        return HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Image(systemName: icon)
                .font(.caption2.bold())
            Text(label)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.32), lineWidth: 1))
    }

    private var sensorCapabilityBadge: some View {
        let icon: String
        let tint: Color
        switch sleepManager.sensorMode {
        case .healthKitAndMotion:
            icon = "heart.fill"
            tint = .pink
        case .coreMotionFallback:
            icon = "gyroscope"
            tint = .teal
        case .timerFallback:
            icon = "timer"
            tint = .orange
        }

        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.bold())
            Text(sleepManager.sensorMode.displayLabel)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(.white.opacity(0.88))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
    }

    private var sleepFocusBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "moon.zzz.fill")
                .font(.caption2)
            Text("Focus Sommeil actif")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.purple)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Color.purple.opacity(0.16), in: Capsule())
        .overlay(Capsule().stroke(Color.purple.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Idle Configuration

    private var configurationView: some View {
        VStack(spacing: 14) {
            modeSegmentedPicker

            if sleepManager.config.mode == .nightCycle {
                nightConfigurationCard
            } else {
                napConfigurationCard
            }
        }
    }

    private var modeSegmentedPicker: some View {
        HStack(spacing: 8) {
            ForEach(SleepMode.allCases) { mode in
                let isSelected = sleepManager.config.mode == mode
                let modeColor: Color = mode == .nightCycle ? .indigo : .teal

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        sleepManager.config.mode = mode
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: mode == .nightCycle ? "moon.stars.fill" : "powersleep")
                            .font(.subheadline.bold())
                        Text(mode.rawValue)
                            .font(.subheadline.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        isSelected ? modeColor.opacity(0.88) : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 14)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(isSelected ? modeColor : Color.white.opacity(0.10), lineWidth: 1)
                    )
                    .foregroundStyle(isSelected ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var nightConfigurationCard: some View {
        VStack(spacing: 16) {
            // Scheduling Mode Picker
            VStack(alignment: .leading, spacing: 8) {
                Text("Planification du réveil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    ForEach(NightSchedulingMode.allCases) { schedMode in
                        let selected = sleepManager.config.nightSchedulingMode == schedMode
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                sleepManager.config.nightSchedulingMode = schedMode
                            }
                        } label: {
                            Text(schedMode.rawValue)
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? Color.indigo.opacity(0.35) : Color.white.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(selected ? Color.indigo : Color.white.opacity(0.10), lineWidth: 1)
                                )
                                .foregroundStyle(selected ? .white : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.10))

            // Cycle duration (45-120m, step 5)
            stepperSliderRow(
                title: "Durée d'un cycle",
                valueText: "\(sleepManager.config.cycleDurationMinutes) min",
                value: Binding(
                    get: { Double(sleepManager.config.cycleDurationMinutes) },
                    set: { sleepManager.config.cycleDurationMinutes = Int(($0 / 5.0).rounded()) * 5 }
                ),
                range: 45...120,
                step: 5,
                tint: .indigo,
                onDecrement: { sleepManager.config.cycleDurationMinutes -= 5 },
                onIncrement: { sleepManager.config.cycleDurationMinutes += 5 }
            )

            Divider().overlay(Color.white.opacity(0.10))

            // Cycles OR Target Wake Time
            if sleepManager.config.nightSchedulingMode == .byCycles {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Nombre de cycles")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(sleepManager.config.numberOfCycles) cycles • \(formattedHoursMinutes(sleepManager.config.totalNightMinutes))")
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(.indigo)
                    }

                    HStack(spacing: 6) {
                        ForEach(SleepConfig.numberOfCyclesRange, id: \.self) { count in
                            let selected = sleepManager.config.numberOfCycles == count
                            Button {
                                sleepManager.config.numberOfCycles = count
                            } label: {
                                Text("\(count)")
                                    .font(.footnote.bold().monospacedDigit())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        selected ? Color.indigo : Color.white.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 9)
                                    )
                                    .foregroundStyle(selected ? .white : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heure limite de réveil")
                            .font(.subheadline.weight(.medium))
                        Text("Complète le maximum de cycles entiers avant l'échéance")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    DatePicker(
                        "Heure limite",
                        selection: targetWakeTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .tint(.indigo)
                }
            }

            Divider().overlay(Color.white.opacity(0.10))

            // Smart wake window (5-45m, step 5)
            stepperSliderRow(
                title: "Fenêtre de réveil léger",
                valueText: "\(sleepManager.config.smartWakeWindowMinutes) min",
                value: Binding(
                    get: { Double(sleepManager.config.smartWakeWindowMinutes) },
                    set: { sleepManager.config.smartWakeWindowMinutes = Int(($0 / 5.0).rounded()) * 5 }
                ),
                range: 5...45,
                step: 5,
                tint: .mint,
                onDecrement: { sleepManager.config.smartWakeWindowMinutes -= 5 },
                onIncrement: { sleepManager.config.smartWakeWindowMinutes += 5 }
            )
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private var napConfigurationCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Durée de la sieste")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(sleepManager.config.napDurationMinutes)")
                        .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.teal)
                    Text("min")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            // Quick presets
            HStack(spacing: 8) {
                ForEach([15, 20, 30, 45, 90], id: \.self) { preset in
                    let selected = sleepManager.config.napDurationMinutes == preset
                    Button {
                        sleepManager.config.napDurationMinutes = preset
                    } label: {
                        Text("\(preset)m")
                            .font(.caption.bold().monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                selected ? Color.teal : Color.white.opacity(0.07),
                                in: Capsule()
                            )
                            .foregroundStyle(selected ? .white : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            stepperSliderRow(
                title: "Ajustement précis",
                valueText: "\(sleepManager.config.napDurationMinutes) min",
                value: Binding(
                    get: { Double(sleepManager.config.napDurationMinutes) },
                    set: { sleepManager.config.napDurationMinutes = Int(($0 / 5.0).rounded()) * 5 }
                ),
                range: 5...120,
                step: 5,
                tint: .teal,
                onDecrement: { sleepManager.config.napDurationMinutes -= 5 },
                onIncrement: { sleepManager.config.napDurationMinutes += 5 }
            )

            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(.teal)
                Text("Le minuteur démarre automatiquement à la détection de votre endormissement.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    // MARK: - Visual Cycle Timeline Preview

    private var previewTimelineCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let plan = sleepManager.previewWakePlan(from: context.date)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Aperçu du réveil optimal", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                    Spacer()
                    Text("Endormissement ~\(plan.sleepOnsetDate.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.optimalWakeDate.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                        if sleepManager.config.mode == .nightCycle {
                            if plan.plannedCycles > 0 {
                                Text("\(plan.plannedCycles) cycles complets (\(plan.cycleDurationMinutes) min/cycle)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Avant l'heure limite (\(sleepManager.config.formattedTargetWakeTime))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Sieste de \(sleepManager.config.napDurationMinutes) min après endormissement")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    if sleepManager.config.mode == .nightCycle && plan.wakeWindowStartDate < plan.optimalWakeDate {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Fenêtre légère")
                                .font(.caption2)
                                .foregroundStyle(.mint)
                            Text("\(plan.wakeWindowStartDate.formatted(date: .omitted, time: .shortened)) – \(plan.optimalWakeDate.formatted(date: .omitted, time: .shortened))")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(.mint)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                // Cycle timeline bar
                cycleTimelineBar(plan: plan)
            }
            .padding(16)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.09), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func cycleTimelineBar(plan: WakePlan) -> some View {
        if sleepManager.config.mode == .nightCycle && plan.plannedCycles > 0 {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(0..<plan.plannedCycles, id: \.self) { index in
                        let isLast = index == plan.plannedCycles - 1
                        GeometryReader { geo in
                            ZStack(alignment: .trailing) {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Color.indigo.opacity(0.55 + Double(index % 2) * 0.15))
                                if isLast {
                                    let windowRatio = min(
                                        0.6,
                                        max(0.15, Double(sleepManager.config.smartWakeWindowMinutes) / Double(max(1, plan.cycleDurationMinutes)))
                                    )
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(Color.mint.opacity(0.85))
                                        .frame(width: geo.size.width * windowRatio)
                                }
                            }
                        }
                        .frame(height: 10)
                    }
                }

                HStack {
                    Text(plan.sleepOnsetDate.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    if plan.plannedCycles > 1, let midDate = plan.cycleEndDates[safe: plan.plannedCycles / 2 - 1] {
                        Text(midDate.formatted(date: .omitted, time: .shortened))
                        Spacer()
                    }
                    Text(plan.optimalWakeDate.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(.mint)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        } else {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(
                        LinearGradient(
                            colors: [.teal.opacity(0.6), .mint.opacity(0.9)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 10)

                HStack {
                    Text(plan.sleepOnsetDate.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(plan.optimalWakeDate.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(.mint)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var launchSessionButton: some View {
        Button {
            let impact = UIImpactFeedbackGenerator(style: .medium)
            impact.impactOccurred()
            sleepManager.startSession()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bed.double.fill")
                    .font(.headline)
                Text("Lancer la session")
                    .font(.headline.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                LinearGradient(
                    colors: sleepManager.config.mode == .nightCycle
                        ? [Color.indigo, Color(red: 0.32, green: 0.28, blue: 0.85)]
                        : [Color.teal, Color(red: 0.08, green: 0.65, blue: 0.62)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 18)
            )
            .foregroundStyle(.white)
            .shadow(color: accentColor.opacity(0.4), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Active Session View

    private var activeSessionCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let progress = activeRingProgress(at: now)
            let stateTint = phaseColor(sleepManager.phase)

            VStack(spacing: 20) {
                // Phase pill
                HStack(spacing: 8) {
                    Circle()
                        .fill(stateTint)
                        .frame(width: 9, height: 9)
                    Text(sleepManager.phase.rawValue)
                        .font(.subheadline.bold())
                        .foregroundStyle(stateTint)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(stateTint.opacity(0.16), in: Capsule())

                if sleepManager.phase == .alarming {
                    alarmingContent
                } else {
                    // Ring
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.08), lineWidth: 14)

                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(
                                stateTint.gradient,
                                style: StrokeStyle(lineWidth: 14, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.45), value: progress)

                        VStack(spacing: 6) {
                            if sleepManager.phase == .waitingForSleep {
                                Image(systemName: "moon.zzz.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.teal)
                                Text("\(Int(sleepManager.sleepProgress * 100))%")
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                Text("Immobilité détectée")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                let remaining = activeRemainingSeconds(at: now)
                                Text(formatCountdown(remaining))
                                    .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                                if let wake = sleepManager.targetWakeDate {
                                    Text("Réveil \(wake.formatted(date: .omitted, time: .shortened))")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(width: 220, height: 220)
                    .padding(.vertical, 6)
                }

                // Metadata badges
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if let onset = sleepManager.sleepOnsetDate {
                            infoTile(
                                title: "Endormi à",
                                value: onset.formatted(date: .omitted, time: .shortened),
                                icon: "moon.fill",
                                tint: .indigo
                            )
                        }
                        if let windowStart = sleepManager.wakeWindowStartDate,
                           let wake = sleepManager.targetWakeDate,
                           sleepManager.config.mode == .nightCycle,
                           windowStart < wake {
                            infoTile(
                                title: "Fenêtre légère",
                                value: "\(windowStart.formatted(date: .omitted, time: .shortened))–\(wake.formatted(date: .omitted, time: .shortened))",
                                icon: "sunrise.fill",
                                tint: .mint
                            )
                        }
                    }

                    HStack(spacing: 12) {
                        if sleepManager.currentBPM > 0 {
                            Label("\(Int(sleepManager.currentBPM)) bpm", systemImage: "heart.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.pink)
                        }

                        Label(
                            sleepManager.movementLevel < SleepOnsetEngine.stillnessThreshold ? "Immobile" : "Mouvement",
                            systemImage: "gyroscope"
                        )
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(sleepManager.movementLevel < SleepOnsetEngine.stillnessThreshold ? .mint : .orange)
                    }

                    if !sleepManager.statusDetail.isEmpty {
                        Text(sleepManager.statusDetail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Text(
                        sleepManager.isUsingWatchAuthority
                            ? "Autorité de détection : Apple Watch (l'iPhone ne confirme pas l'endormissement à sa place)."
                            : "Mode autonome iPhone actif (aucune Watch jumelée avec l'app installée)."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                }

                // Action buttons
                if sleepManager.phase == .alarming {
                    VStack(spacing: 10) {
                        Button {
                            sleepManager.snooze(minutes: 5)
                        } label: {
                            Label("Snooze 5 min", systemImage: "zzz")
                                .font(.headline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 16))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            sleepManager.stopSession()
                        } label: {
                            Text("Arrêter")
                                .font(.headline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(Color.red, in: RoundedRectangle(cornerRadius: 16))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        sleepManager.stopSession()
                    } label: {
                        Text("Arrêter")
                            .font(.headline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.red.opacity(0.45), lineWidth: 1)
                            )
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.10), lineWidth: 1))
        }
    }

    private var alarmingContent: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.yellow.opacity(0.18))
                    .frame(width: 110, height: 110)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.yellow)
            }
            Text("Bon réveil !")
                .font(.title.bold())
            Text("Réveil déclenché au moment optimal.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
    }

    // MARK: - Helpers

    private func infoTile(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(.white)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func stepperSliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        tint: Color,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                HStack(spacing: 10) {
                    Button(action: onDecrement) {
                        Image(systemName: "minus")
                            .font(.caption.bold())
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Text(valueText)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(tint)
                        .frame(minWidth: 56)

                    Button(action: onIncrement) {
                        Image(systemName: "plus")
                            .font(.caption.bold())
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Slider(value: value, in: range, step: step)
                .tint(tint)
        }
    }

    private var targetWakeTimeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                components.hour = sleepManager.config.targetWakeHour
                components.minute = sleepManager.config.targetWakeMinute
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                sleepManager.config.targetWakeHour = comps.hour ?? 7
                sleepManager.config.targetWakeMinute = comps.minute ?? 0
            }
        )
    }

    private func activeRemainingSeconds(at now: Date) -> Int {
        if let wake = sleepManager.targetWakeDate {
            return max(0, Int(wake.timeIntervalSince(now)))
        }
        return sleepManager.remainingSeconds
    }

    private func activeRingProgress(at now: Date) -> Double {
        switch sleepManager.phase {
        case .waitingForSleep:
            return max(0.05, sleepManager.sleepProgress)
        case .sleeping, .wakeWindow:
            guard let onset = sleepManager.sleepOnsetDate,
                  let wake = sleepManager.targetWakeDate else {
                return 0.5
            }
            let total = max(1, wake.timeIntervalSince(onset))
            let elapsed = now.timeIntervalSince(onset)
            return min(1.0, max(0.02, elapsed / total))
        case .alarming:
            return 1.0
        case .idle:
            return 0.0
        }
    }

    private func phaseColor(_ phase: SleepPhaseState) -> Color {
        switch phase {
        case .idle: return .gray
        case .waitingForSleep: return .teal
        case .sleeping: return .indigo
        case .wakeWindow: return .mint
        case .alarming: return .yellow
        }
    }

    private func formattedHoursMinutes(_ totalMinutes: Int) -> String {
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return m == 0 ? "\(h)h" : "\(h)h\(String(format: "%02d", m))"
    }

    private func formatCountdown(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
