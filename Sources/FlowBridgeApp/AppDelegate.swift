import FlowBridgeShared
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Build the coordinator now, not when SwiftUI first reads it: its
        // init registers the App Intent handlers, and an intent can be the
        // first thing this process runs.
        _ = FlowBridgeCoordinator.shared
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated { Calendario.registraCategoria() }
        return true
    }

    /// «Registra» sull'avviso della riunione: apre l'app e parte, se non sta gia' registrando.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let azione = response.actionIdentifier
        await MainActor.run {
            guard azione == Calendario.azioneRegistra else { return }
            let coordinator = FlowBridgeCoordinator.shared
            guard coordinator.activeMode == nil, coordinator.state.isSettled else { return }
            Task { await coordinator.toggleMeeting() }
        }
    }

    /// Con l'app aperta l'avviso si vede lo stesso: e' l'unico modo di sapere che la riunione comincia.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

