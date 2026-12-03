import Foundation

// os(iOS) matters: ActivityKit *imports* fine on macOS, but
// `ActivityAttributes` is marked unavailable there, so a canImport-only
// guard breaks `swift build`/`swift test` on the host while the Linux CI
// (no ActivityKit at all) stays green.
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Shared Live Activity contract between the app (which starts and updates
/// the activity) and the widget extension (which renders it in the Dynamic
/// Island and on the Lock Screen).
public struct DictationActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public enum Phase: String, Codable, Hashable, Sendable {
            case recording
            case transcribing
            case ready
            case failed
            /// Microfono pronto fra una dettatura e l'altra: l'isola resta, piccola, perche' senza
            /// un'attivita' visibile iOS spegne l'audio di un'app in sottofondo.
            case pronto
        }

        public var phase: Phase
        /// Last words of the live transcript, kept short: the combined
        /// static + dynamic Live Activity payload must stay under 4KB.
        public var transcriptPreview: String
        public var startedAt: Date

        public init(phase: Phase, transcriptPreview: String, startedAt: Date) {
            self.phase = phase
            self.transcriptPreview = String(transcriptPreview.suffix(220))
            self.startedAt = startedAt
        }
    }

    public var sessionID: UUID
    /// Riunione (il sentiero) o dettatura (la nuvoletta): non cambia durante la sessione.
    public var isMeeting: Bool

    public init(sessionID: UUID, isMeeting: Bool = false) {
        self.sessionID = sessionID
        self.isMeeting = isMeeting
    }
}
#endif
