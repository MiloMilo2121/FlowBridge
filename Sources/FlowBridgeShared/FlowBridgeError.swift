import Foundation

public enum FlowBridgeError: Error, Equatable, LocalizedError, Sendable {
    case microphonePermissionDenied
    case alreadyRecording
    case notRecording
    case appGroupUnavailable(String)
    case emptyTranscript
    case queuedAudioMissing
    case unsupportedShareItem
    case recorderFailed(String)
    case transcriptionFailed(String)
    case liveActivityUnavailable
    case noDictationHandler
    case dictationBusy

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Il microfono non è consentito: Impostazioni → FlowBridge → Microfono."
        case .alreadyRecording:
            return "Sta già registrando."
        case .notRecording:
            return "Non c'è nessuna registrazione in corso."
        case .appGroupUnavailable(let identifier):
            return "Cartella condivisa non disponibile: \(identifier)."
        case .emptyTranscript:
            return "La trascrizione è vuota."
        case .queuedAudioMissing:
            return "Non c'è nessun audio in attesa."
        case .unsupportedShareItem:
            return "Quello che hai condiviso non è un audio o un video."
        case .recorderFailed(let message):
            return "Registrazione non riuscita: \(message)"
        case .transcriptionFailed(let message):
            return "Trascrizione non riuscita: \(message)"
        case .liveActivityUnavailable:
            return "Le Attività in tempo reale sono spente: la dettatura non resta attiva in sottofondo."
        case .noDictationHandler:
            return "La dettatura qui non è disponibile."
        case .dictationBusy:
            return "Sto ancora finendo la dettatura di prima."
        }
    }
}

