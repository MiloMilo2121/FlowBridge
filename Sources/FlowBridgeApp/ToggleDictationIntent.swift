import AppIntents
import FlowBridgeShared
import Foundation

struct ToggleDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Detta con l'app aperta"
    static let description = IntentDescription("Apre FlowBridge e avvia o ferma la dettatura.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        try PendingCommandStore().write(.toggleRecording)
        return .result()
    }
}

struct TranscribeQueuedAudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Trascrivi l'audio condiviso"
    static let description = IntentDescription("Trascrive l'ultimo audio condiviso con FlowBridge.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        try PendingCommandStore().write(.transcribeQueuedAudio)
        return .result()
    }
}

struct FlowBridgeShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: [
                "Detta con \(.applicationName)",
                "Dettatura \(.applicationName)"
            ],
            shortTitle: "Detta",
            systemImageName: "waveform"
        )

        AppShortcut(
            intent: ToggleDictationIntent(),
            phrases: [
                "Apri \(.applicationName) e detta"
            ],
            shortTitle: "Detta nell'app",
            systemImageName: "mic.fill"
        )

        AppShortcut(
            intent: TranscribeQueuedAudioIntent(),
            phrases: [
                "Trascrivi con \(.applicationName)"
            ],
            shortTitle: "Trascrivi",
            systemImageName: "waveform"
        )
    }
}

