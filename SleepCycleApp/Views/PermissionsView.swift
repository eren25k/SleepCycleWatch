import SwiftUI

struct PermissionsView: View {
    @ObservedObject var permissions: HealthAndPermissionsManager
    @ObservedObject var connectivity: PhoneConnectivityManager

    @State private var isRequesting = false

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.04, green: 0.05, blue: 0.12),
                        Color(red: 0.06, green: 0.09, blue: 0.19),
                        Color(red: 0.03, green: 0.04, blue: 0.08)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        quickActionsCard
                        healthKitCard
                        coreMotionCard
                        notificationsCard
                        sleepFocusGuideCard
                        watchDiagnosticsCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Capteurs & Santé")
            .navigationBarTitleDisplayMode(.large)
            .refreshable {
                await permissions.refreshAllStatuses()
            }
        }
    }

    // MARK: - Quick Actions

    private var quickActionsCard: some View {
        HStack(spacing: 10) {
            Button {
                guard !isRequesting else { return }
                isRequesting = true
                Task {
                    await permissions.requestAllPermissions()
                    isRequesting = false
                }
            } label: {
                HStack(spacing: 6) {
                    if isRequesting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                    }
                    Text("Tout autoriser")
                        .font(.subheadline.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(isRequesting)

            Button {
                permissions.openAppSettings()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape.fill")
                    Text("Ouvrir Réglages")
                        .font(.subheadline.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - HealthKit

    private var healthKitCard: some View {
        let status = permissions.healthKitStatus
        let statusLabel: String = {
            if status == .checking && permissions.needsHealthKitPrompt {
                return "À autoriser"
            }
            return status.displayLabel
        }()
        let tint = healthKitTint(status)

        return permissionCard(
            icon: "heart.fill",
            iconColor: .pink,
            title: "HealthKit (Pouls & Sommeil)",
            statusText: statusLabel,
            statusColor: tint
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Utilisé pour mesurer votre fréquence cardiaque (lecture) et enregistrer vos sessions de sommeil/repos (écriture).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if status == .missingEntitlementSideload {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Sideload détecté (Apple ID gratuit / iloader) : Apple retire l'entitlement HealthKit lors de la signature gratuite. SleepCycle bascule automatiquement sur les capteurs CoreMotion sans bloquer vos sessions.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                } else if status == .deniedInSettings {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(.red)
                        Text("L'accès écriture Santé a été refusé. Ouvrez Réglages > Santé > Accès aux données et appareils > SleepCycle.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    .padding(10)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                } else if let diagnostic = permissions.lastHealthKitDiagnostic {
                    Text(diagnostic)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await permissions.requestHealthKitAuthorization()
                        }
                    } label: {
                        Text(status == .authorized ? "Revérifier HealthKit" : "Autoriser HealthKit")
                            .font(.footnote.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.pink.opacity(0.20), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.pink)
                    }
                    .buttonStyle(.plain)

                    if status == .deniedInSettings {
                        Button("Réglages") {
                            permissions.openAppSettings()
                        }
                        .font(.footnote.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    // MARK: - CoreMotion

    private var coreMotionCard: some View {
        let tint = motionTint(permissions.motionStatus)

        return permissionCard(
            icon: "gyroscope",
            iconColor: .teal,
            title: "Mouvement & Forme (CoreMotion)",
            statusText: permissions.motionStatus.displayLabel,
            statusColor: tint
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Détecte l'immobilité continue pour confirmer l'endormissement automatiquement et repérer les micro-mouvements de réveil léger. Fonctionne même en sideload.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await permissions.requestMotionAuthorization()
                        }
                    } label: {
                        Text(permissions.motionStatus.isAuthorized ? "Revérifier Mouvement" : "Autoriser Mouvement")
                            .font(.footnote.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.teal.opacity(0.20), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.teal)
                    }
                    .buttonStyle(.plain)

                    if permissions.motionStatus == .denied {
                        Button("Réglages") {
                            permissions.openAppSettings()
                        }
                        .font(.footnote.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsCard: some View {
        let tint = notificationTint(permissions.notificationStatus)

        return permissionCard(
            icon: "bell.badge.fill",
            iconColor: .indigo,
            title: "Notifications (Alarme de secours)",
            statusText: permissions.notificationStatus.displayLabel,
            statusColor: tint
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Garantit un rappel sonore de secours à l'heure optimale de réveil si l'app est en arrière-plan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await permissions.requestNotificationAuthorization()
                        }
                    } label: {
                        Text(permissions.notificationStatus.isAuthorized ? "Revérifier Notifications" : "Autoriser Notifications")
                            .font(.footnote.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.indigo.opacity(0.24), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.indigo)
                    }
                    .buttonStyle(.plain)

                    if permissions.notificationStatus == .denied {
                        Button("Réglages") {
                            permissions.openAppSettings()
                        }
                        .font(.footnote.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    // MARK: - Sleep Focus Guide

    private var sleepFocusGuideCard: some View {
        permissionCard(
            icon: "moon.zzz.fill",
            iconColor: .purple,
            title: "Concentration Sommeil (iOS)",
            statusText: permissions.sleepFocusActive ? "Filtre actif" : "Prêt à lier",
            statusColor: permissions.sleepFocusActive ? .mint : .purple
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Apple n'autorise aucune app tierce à activer le mode Concentration Sommeil en arrière-plan, mais vous pouvez lier le filtre SleepCycle à votre programme Sommeil iOS :")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Ouvrez Réglages > Concentration > Sommeil.")
                    Text("2. Touchez « Filtres de concentration » > Ajouter un filtre.")
                    Text("3. Sélectionnez SleepCycle pour pré-armer votre mode (Nuit ou Sieste).")
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))

                if let updated = permissions.sleepFocusUpdatedAt {
                    Text("Dernière activation Focus : \(updated.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.mint)
                }
            }
        }
    }

    // MARK: - Watch Diagnostics

    private var watchDiagnosticsCard: some View {
        permissionCard(
            icon: "applewatch",
            iconColor: .mint,
            title: "État Apple Watch",
            statusText: connectivity.hasWatchAuthority ? "Autoritaire" : "Autonome iPhone",
            statusColor: connectivity.hasWatchAuthority ? .mint : .secondary
        ) {
            VStack(alignment: .leading, spacing: 6) {
                diagnosticRow("Watch jumelée", value: connectivity.isPaired ? "Oui" : "Non")
                diagnosticRow("App Watch installée", value: connectivity.isWatchAppInstalled ? "Oui" : "Non")
                diagnosticRow("Watch joignable", value: connectivity.isReachable ? "Oui" : "En veille")
                if let syncDate = connectivity.lastSyncDate {
                    diagnosticRow("Dernière synchro", value: syncDate.formatted(date: .omitted, time: .standard))
                }
            }
        }
    }

    // MARK: - Shared Card Builders

    private func permissionCard<Content: View>(
        icon: String,
        iconColor: Color,
        title: String,
        statusText: String,
        statusColor: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(iconColor)
                    .frame(width: 30, height: 30)
                    .background(iconColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))

                Text(title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)

                Spacer()

                Text(statusText)
                    .font(.caption2.bold())
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.16), in: Capsule())
            }

            content()
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private func diagnosticRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
    }

    private func healthKitTint(_ status: HealthKitStatus) -> Color {
        switch status {
        case .authorized: return .mint
        case .deniedInSettings: return .red
        case .missingEntitlementSideload: return .orange
        case .unavailable: return .gray
        case .checking: return .indigo
        }
    }

    private func motionTint(_ status: MotionPermissionStatus) -> Color {
        switch status {
        case .authorized: return .mint
        case .denied, .restricted: return .red
        case .unavailable: return .gray
        case .checking, .notDetermined: return .teal
        }
    }

    private func notificationTint(_ status: NotificationPermissionStatus) -> Color {
        switch status {
        case .authorized, .provisional: return .mint
        case .denied: return .red
        case .checking, .notDetermined: return .indigo
        }
    }
}
