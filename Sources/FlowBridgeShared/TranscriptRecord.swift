import Foundation

public struct TranscriptRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// A dictation (Action Button, intents).
        case microphone
        /// A meeting recorded in the app.
        case meeting
        case sharedAudio
        /// Rebuilt from the crash-safe audio buffer after an interrupted
        /// live session (see `AudioSafetyBuffer`).
        case recovered
    }

    public let id: UUID
    public let text: String
    public let language: String
    public let createdAt: Date
    public let audioDuration: TimeInterval
    public let source: Source
    /// Il titolo della call che arriva dal Mac; le riunioni del telefono non ne hanno.
    public let title: String?
    /// Lo sha256 dell'audio, per le riunioni trascritte dal Mac: due testi della stessa registrazione
    /// (dopo «Ripassa») hanno la stessa impronta, e se ne mostra uno solo.
    public let fingerprint: String?

    public init(
        id: UUID = UUID(),
        text: String,
        language: String,
        createdAt: Date = Date(),
        audioDuration: TimeInterval,
        source: Source,
        title: String? = nil,
        fingerprint: String? = nil
    ) {
        self.id = id
        self.text = text
        self.language = language
        self.createdAt = createdAt
        self.audioDuration = audioDuration
        self.source = source
        self.title = title
        self.fingerprint = fingerprint
    }
}

