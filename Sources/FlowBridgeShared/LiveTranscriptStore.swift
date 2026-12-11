import Foundation

public struct LiveTranscriptSnapshot: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let sequence: Int
    public let text: String
    public let previewText: String
    public let isRecording: Bool
    public let isFinal: Bool
    public let updatedAt: Date

    /// A terminal error snapshot: `writeError` puts the message in
    /// `previewText` and leaves `text` empty. Consumers must surface the
    /// message and stop, never treat the empty text as the transcript.
    ///
    /// Derived from the payload rather than stored as a new field, so the
    /// on-disk format (and every existing writer) is unchanged.
    public var isError: Bool {
        isFinal && !isRecording && text.isEmpty && !previewText.isEmpty
    }

    public init(
        sessionID: UUID,
        sequence: Int,
        text: String,
        previewText: String,
        isRecording: Bool,
        isFinal: Bool,
        updatedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.sequence = sequence
        self.text = text
        self.previewText = previewText
        self.isRecording = isRecording
        self.isFinal = isFinal
        self.updatedAt = updatedAt
    }
}

/// Cosa fa la tastiera la prima volta che vede una sessione. iOS ricrea la tastiera quando
/// ricompare: la nuova istanza non sa cosa c'e' gia' nel campo, glielo dice `scritto`.
public enum PrimaVista: Equatable {
    /// Scrive nel campo, partendo dal testo che c'e' gia' («» se non c'e' niente).
    case scrivi(da: String)
    /// Parole rimaste da una dettatura caduta: questa istantanea si salta, le prossime valgono.
    case ignora
    /// Una dettatura gia' scritta per intero, o finita da tempo: il campo non si tocca e non si
    /// osserva, perche' la tastiera ricreata puo' essere in un altro campo.
    case chiusa
}

extension LiveTranscriptSnapshot {
    public static let finaleRecenteSecondi: TimeInterval = 30
    /// Mentre si parla arriva un'istantanea al secondo: una piu' vecchia e' di una sessione caduta o in pausa.
    public static let parzialeRecenteSecondi: TimeInterval = 5
    public static let ripresaSecondi: TimeInterval = 120

    /// - Parameter scritto: il testo che un'altra istanza della tastiera ha gia' messo nel campo
    ///   per questa sessione; nil se nessuna l'ha toccata.
    public func primaVista(scritto: String?, adesso: Date = Date()) -> PrimaVista {
        let eta = adesso.timeIntervalSince(updatedAt)
        if let scritto {
            if isFinal, scritto == text { return .chiusa }
            return isFinal && eta > Self.ripresaSecondi ? .chiusa : .scrivi(da: scritto)
        }
        if isFinal { return eta > Self.finaleRecenteSecondi ? .chiusa : .scrivi(da: "") }
        return eta > Self.parzialeRecenteSecondi ? .ignora : .scrivi(da: "")
    }
}

public final class LiveTranscriptStore: @unchecked Sendable {
    public static let key = "liveTranscriptSnapshot"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults? = nil) throws {
        self.defaults = try defaults ?? SharedContainer.userDefaults()
    }

    public func write(_ snapshot: LiveTranscriptSnapshot) throws {
        let data = try FlowBridgeJSON.encoder().encode(snapshot)
        defaults.set(data, forKey: Self.key)
        DarwinNotifier.post(FlowBridgeConstants.liveTranscriptDidChangeDarwinName)
    }

    /// Terminal snapshot for a session (max sequence so no stale update can
    /// supersede it). Best-effort: delivery of the transcript itself never
    /// depends on this write.
    public func writeFinal(sessionID: UUID, text: String) {
        try? write(
            LiveTranscriptSnapshot(
                sessionID: sessionID,
                sequence: Int.max,
                text: text,
                previewText: "",
                isRecording: false,
                isFinal: true
            )
        )
    }

    /// Fallback for a caller that passes an empty message: an error snapshot
    /// is recognized by its non-empty preview (`isError`), so an empty one
    /// would be indistinguishable from an empty final.
    public static let genericErrorMessage = "Dictation stopped because of an error."

    /// Terminal error snapshot: the message rides in the preview so the
    /// keyboard can show it without inserting anything. Never empty — see
    /// `genericErrorMessage`.
    public func writeError(sessionID: UUID, sequence: Int, message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        try? write(
            LiveTranscriptSnapshot(
                sessionID: sessionID,
                sequence: sequence,
                text: "",
                previewText: trimmed.isEmpty ? Self.genericErrorMessage : message,
                isRecording: false,
                isFinal: true
            )
        )
    }

    public func latest() -> LiveTranscriptSnapshot? {
        Self.latest(defaults: defaults)
    }

    public static func latest(defaults: UserDefaults? = nil) -> LiveTranscriptSnapshot? {
        let resolvedDefaults: UserDefaults
        if let defaults {
            resolvedDefaults = defaults
        } else if let appGroupDefaults = try? SharedContainer.userDefaults() {
            resolvedDefaults = appGroupDefaults
        } else {
            return nil
        }

        guard let data = resolvedDefaults.data(forKey: Self.key) else {
            return nil
        }

        return try? FlowBridgeJSON.decoder().decode(LiveTranscriptSnapshot.self, from: data)
    }
}

public final class LiveSequenceCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    public init() {}

    public func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
