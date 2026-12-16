import Foundation

public enum FlowBridgeConstants {
    public static let appGroupIdentifier = "group.com.marcomilanello.flowbridge"
    public static let latestTranscriptKey = "latestTranscriptRecord"
    public static let pendingCommandKey = "pendingCommand"
    public static let queuedAudioPathKey = "queuedAudioPath"
    /// A meeting lasts at most 2 hours.
    public static let maxRecordingSeconds: TimeInterval = 2 * 60 * 60

    /// Darwin notification posted whenever a live transcript snapshot is
    /// written to the App Group. Payload-free; readers reload from the store.
    public static let liveTranscriptDidChangeDarwinName = "com.marcomilanello.flowbridge.liveTranscriptDidChange"

    /// Darwin notification posted whenever a pending command is written, so
    /// the app process reacts immediately even while backgrounded under an
    /// active audio session.
    public static let pendingCommandDidChangeDarwinName = "com.marcomilanello.flowbridge.pendingCommandDidChange"

    /// UserDefaults key: onboarding was completed.
    public static let onboardingCompletedKey = "onboardingCompleted"

    /// How long the "ready" Live Activity stays in the Dynamic Island before
    /// dismissing itself.
    public static let liveActivityIdleDismissSeconds: TimeInterval = 6

    /// File name of the transcript history JSON in the App Group container.
    public static let historyFileName = "TranscriptHistory.json"
    /// Maximum records kept in the local history.
    // Con l'archivio condiviso ci sono anche le registrazioni del Mac: 200 bastavano a una settimana.
    public static let historyCapacity = 1_000

    // MARK: Cloud engine

    public static let cloudProviderName = "ElevenLabs Scribe"
    public static let cloudSpeechToTextURL = "https://api.elevenlabs.io/v1/speech-to-text"
    public static let cloudModelID = "scribe_v3"
    /// The team dictates in Italian: a fixed language beats auto-detect on short takes.
    public static let cloudLanguageCode = "ita"
    /// Idle timeout: after the last byte the provider transcribes up to 2 hours of audio.
    public static let cloudRequestTimeoutSeconds: TimeInterval = 10 * 60
    /// Keychain identifiers for the provider API key (never UserDefaults).
    public static let cloudKeychainService = "com.marcomilanello.flowbridge.cloud"

    /// Minimum interval between Live Activity content updates while
    /// streaming; intermediate snapshots are dropped (the next one lands).
    public static let liveActivityMinUpdateInterval: TimeInterval = 0.3

    /// Keyboard live updates are Darwin-notification driven; this slow
    /// refresh covers a missed notification.
    public static let keyboardSafetyRefreshInterval: TimeInterval = 2.0
    /// Dopo una dettatura il microfono resta pronto (pallino arancione) per la prossima: da sottofondo
    /// iOS lascia ripartire solo un'app che ha gia' l'audio aperto. Come la «Flow session» di Wispr Flow.
    public static let microfonoProntoSecondi: TimeInterval = 5 * 60
    /// Oltre questa eta' un comando di avvio o stop non si esegue piu': nessuno lo aspetta.
    public static let comandoScadeSecondi: TimeInterval = 30
    /// Nella cartella condivisa: la dettatura parte anche dalla tastiera, che li legge da li'.
    public static let paroleKey = "archivioParole"
    public static let contestoKey = "calendarioContesto"
    public static let testoMentreParliKey = "testoMentreParli"
    /// L'ultima dettatura partita dalla tastiera: l'app la riconosce nelle istantanee.
    public static let ultimaDettaturaTastieraKey = "tastieraUltimaDettatura"
    /// Oltre, una dettatura della tastiera «in registrazione» e' rimasta da un processo sospeso.
    public static let dettaturaTastieraMassimaSecondi: TimeInterval = 10 * 60
    /// L'app chiede alla tastiera di fermare la sua dettatura (il tasto Azione premuto per fermare).
    public static let fermaTastieraDarwinName = "com.marcomilanello.flowbridge.fermaTastiera"
    /// La tastiera ha ricevuto lo stop: qui scrive la sua sessione. Se tace, iOS l'ha chiusa a meta'.
    public static let tastieraFermataKey = "tastieraFermata"

    public static let safetyBufferDirectoryName = "SafetyBuffer"
    /// AAC bitrate: transparent for speech, ~29 MB per hour.
    public static let recordingBitRate: Double = 64_000
    public static let safetyBufferFlushInterval: TimeInterval = 1.0
    /// Interrupted recordings shorter than this are discarded instead of
    /// recovered: below ~1s there is no usable speech.
    public static let safetyBufferMinimumRecoverySeconds: TimeInterval = 1.0
    /// How many times an interrupted dictation is retried from the safety
    /// buffer before it is left alone. A file is renamed before each
    /// attempt, so an unrecoverable one (truncated header, engine that
    /// cannot read it, a decode that kills the process) stops being retried
    /// on every launch — and is never deleted: it is still the user's
    /// audio, retried or discarded by hand from Settings.
    public static let safetyBufferMaxRecoveryAttempts = 3
    /// A cloud upload body older than this is an orphan from a kill
    /// mid-upload (the request timeout is far shorter), safe to delete.
    public static let safetyBufferStaleUploadSeconds: TimeInterval = 60 * 60
}
