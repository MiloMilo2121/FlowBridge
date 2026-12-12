import AVFoundation
import os
import FlowBridgeShared
import Foundation

/// Records into the crash-safe AAC file (`AudioSafetyBuffer`) and transcribes
/// in the cloud. A meeting is uploaded on stop to ElevenLabs Scribe; a
/// dictation is also streamed live to AssemblyAI (EU), so the text is ready
/// at release. On any failure the file stays and waits in Settings.
actor CloudEngine {
    private static let log = Logger(subsystem: "com.marcomilanello.flowbridge", category: "audio")
    enum Mode: Sendable {
        case meeting
        case dictation
    }

    /// Seconds to wait for AssemblyAI after release before giving up.
    private static let dictationFinishSeconds: TimeInterval = 10
    static let testoMentreParliKey = "testoMentreParli"

    private var audioEngine: AVAudioEngine?
    private var safetyBuffer: AudioSafetyBuffer?
    private var encoder: AACEncoder?
    private var safetyFlushTask: Task<Void, Never>?
    private var recordingFileURL: URL?
    private var liveSessionID: UUID?
    private var mode = Mode.meeting
    private var streaming: Streaming?
    private nonisolated let sampleAccumulator = CloudSampleAccumulator()
    nonisolated var microphoneLevel: Float { sampleAccumulator.level() }

    func transcribe(recording: RecordedAudio, source: TranscriptRecord.Source) async throws -> TranscriptRecord {
        let text = try await upload(fileURL: recording.url)
        return TranscriptRecord(
            text: text,
            language: Locale.current.language.languageCode?.identifier ?? "und",
            audioDuration: recording.duration,
            source: source
        )
    }

    /// Il microfono acceso senza registrare: tiene viva la sessione audio, cosi' la prossima dettatura
    /// parte anche da sottofondo e senza l'attesa d'avvio.
    private var pronto: AVAudioEngine?

    /// Il motore che ha appena registrato resta acceso con un tap vuoto: niente da rifare alla
    /// prossima dettatura, e iOS non sospende l'app perche' l'audio e' aperto.
    private func tieniProntoIlMicrofono(_ engine: AVAudioEngine) {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4_096, format: input.outputFormat(forBus: 0)) { _, _ in }
        pronto = engine
    }

    #if DEBUG
    private var ultima: Streaming?
    func diagnosi() -> String { ultima?.diagnosi ?? "nessuna sessione col motore della dettatura" }
    #endif

    func spegniIlMicrofono() {
        pronto?.inputNode.removeTap(onBus: 0)
        pronto?.stop()
        pronto = nil
        guard audioEngine == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func startLiveTranscription(sessionID: UUID, mode: Mode) async throws {
        guard audioEngine == nil else {
            throw FlowBridgeError.alreadyRecording
        }
        // No key check here: without one the recording still happens and the file
        // is kept for a later upload, so a meeting is never refused.
        self.mode = mode

        let liveStore = try LiveTranscriptStore()
        liveSessionID = sessionID
        try liveStore.write(
            LiveTranscriptSnapshot(
                sessionID: sessionID,
                sequence: 1,
                text: "",
                previewText: "",
                isRecording: true,
                isFinal: false
            )
        )

        let engine: AVAudioEngine
        if let riusato = pronto {
            // Microfono pronto: sessione e motore sono gia' accesi, si cambia solo il tap.
            pronto = nil
            riusato.inputNode.removeTap(onBus: 0)
            engine = riusato
        } else {
            try Self.apriSessione(mode)
            engine = AVAudioEngine()
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)

        let directory = try AudioSafetyBuffer.defaultDirectory()
        let encoder = try AACEncoder(sampleRate: format.sampleRate)
        let buffer = AudioSafetyBuffer(directory: directory)
        try await buffer.begin(sessionID: sessionID)
        safetyBuffer = buffer
        self.encoder = encoder
        recordingFileURL = AudioSafetyBuffer.fileURL(for: sessionID, in: directory)

        sampleAccumulator.reset(expectedSamplesPerFlush: Int(format.sampleRate * FlowBridgeConstants.safetyBufferFlushInterval))
        safetyFlushTask = Task { [sampleAccumulator] in
            while !Task.isCancelled {
                let pending = sampleAccumulator.drain()
                if !pending.isEmpty {
                    try? await buffer.append(await encoder.encode(pending))
                }
                try? await Task.sleep(for: .seconds(FlowBridgeConstants.safetyBufferFlushInterval))
            }
        }

        // The session opens while the user speaks: the handshake costs nothing at release.
        let live = mode == .dictation ? KeychainStore.load(.dictation).map { chiave -> Streaming in
            let parole = UserDefaults.standard.stringArray(forKey: Archivio.paroleKey) ?? []
            // I primi 100 vanno come termini; gli altri, con le riunioni di oggi, nel contesto.
            let termini = Set(Streaming.termini(parole))
            let contesto = Contesto.prompt(
                riunioni: UserDefaults.standard.stringArray(forKey: Calendario.contestoKey) ?? [],
                parole: parole.filter { !termini.contains($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
            return Streaming(chiave: chiave, termini: parole, contesto: contesto)
        } : nil
        if UserDefaults.standard.object(forKey: Self.testoMentreParliKey) as? Bool ?? true {
            // Le parole compaiono mentre si parla: nell'isola e nel campo, dalla tastiera.
            live?.alParziale = { testo, numero in
                // Il punto in coda a un parziale e' provvisorio: comparirebbe e sparirebbe a ogni secondo.
                var testo = DictationTextNormalizer.normalize(testo)
                if testo.hasSuffix(".") { testo.removeLast() }
                guard !testo.isEmpty else { return }
                try? liveStore.write(LiveTranscriptSnapshot(
                    sessionID: sessionID, sequence: numero + 1, text: testo,
                    previewText: "", isRecording: true, isFinal: false))
            }
        }
        let resampler = try live.map { _ in try PCM16Resampler(from: format) }
        live?.apri()
        streaming = live
        #if DEBUG
        ultima = live
        #endif

        let accumulator = sampleAccumulator
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { pcmBuffer, _ in
            if let channel = pcmBuffer.floatChannelData?.pointee {
                accumulator.append(UnsafeBufferPointer(start: channel, count: Int(pcmBuffer.frameLength)))
            }
            if let live, let pcm = resampler?.convert(pcmBuffer) {
                live.accoda(pcm: pcm)
            }
        }

        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        audioEngine = engine
    }

    /// La dettatura parte quasi sempre dal tasto Azione, cioe' da sottofondo: li' iOS rifiuta una
    /// sessione esclusiva (!int), quindi si apre subito quella che si mescola, in un passo solo.
    /// La riunione parte con l'app aperta e prende il microfono in esclusiva.
    private static func apriSessione(_ mode: Mode) throws {
        let session = AVAudioSession.sharedInstance()
        if mode == .dictation {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.allowBluetoothHFP, .mixWithOthers, .defaultToSpeaker])
        } else {
            // .spokenAudio e .duckOthers valgono per la riproduzione: sul telefono vero danno OSStatus -50.
            try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        }
        try session.setActive(true, options: [])
    }

    /// Ferma e chiude il file senza trascriverlo: la riunione va alla pipeline del Mac.
    func stopKeepingRecording() async throws -> URL {
        streaming?.annulla()
        streaming = nil
        return try await closeRecording().fileURL
    }

    func stopLiveTranscription(duration: TimeInterval) async throws -> TranscriptRecord {
        let (sessionID, fileURL) = try await closeRecording()
        let liveStore = try LiveTranscriptStore()
        let live = streaming
        streaming = nil
        do {
            let text: String
            if let live {
                text = try await finishStreaming(live)
            } else {
                text = try await upload(fileURL: fileURL)
            }
            liveStore.writeFinal(sessionID: sessionID, text: text)
            try? FileManager.default.removeItem(at: fileURL)
            return TranscriptRecord(
                text: text,
                language: Locale.current.language.languageCode?.identifier ?? "und",
                audioDuration: duration,
                source: mode == .meeting ? .meeting : .microphone
            )
        } catch {
            // Upload failed (offline, key revoked, provider down): the file
            // stays in the safety folder and waits in Settings for the user to
            // transcribe or discard it. Nothing is lost.
            let motivo = (error as? FlowBridgeError) == .emptyTranscript ? "nessuna parola sentita" : "\(error)"
            liveStore.writeError(sessionID: sessionID, sequence: Int.max,
                                 message: "Dettatura non riuscita (\(motivo)): l'audio resta in Impostazioni")
            throw FlowBridgeError.transcriptionFailed(error.localizedDescription)
        }
    }

    private func closeRecording() async throws -> (sessionID: UUID, fileURL: URL) {
        guard let sessionID = liveSessionID else {
            throw FlowBridgeError.notRecording
        }

        // Subito, prima della trascrizione: senza audio acceso iOS sospende l'app in sottofondo.
        if mode == .dictation, let engine = audioEngine {
            tieniProntoIlMicrofono(engine)
            audioEngine = nil
        } else {
            stopCapture()
        }
        liveSessionID = nil

        // Let the flush in progress land first: frames must reach the file in order.
        safetyFlushTask?.cancel()
        await safetyFlushTask?.value
        safetyFlushTask = nil

        guard let buffer = safetyBuffer, let fileURL = recordingFileURL else {
            throw FlowBridgeError.transcriptionFailed("nessun file di registrazione")
        }
        try? await finishEncoding(into: buffer)
        // Close but KEEP the file: it is both the upload payload and the
        // crash/offline net.
        await buffer.closeKeepingFile()
        safetyBuffer = nil
        recordingFileURL = nil
        return (sessionID, fileURL)
    }

    func unload() async {
        stopCapture()
        streaming?.annulla()
        streaming = nil
        // Let the flush in progress land first: frames must reach the file in order.
        safetyFlushTask?.cancel()
        await safetyFlushTask?.value
        safetyFlushTask = nil
        if let buffer = safetyBuffer {
            try? await finishEncoding(into: buffer)
            // Interrupted session: keep the file for recovery.
            await buffer.closeKeepingFile()
        }
        safetyBuffer = nil
        recordingFileURL = nil
        liveSessionID = nil
    }

    /// Encodes what the tap left and flushes the encoder, so the last words
    /// reach the file.
    private func finishEncoding(into buffer: AudioSafetyBuffer) async throws {
        defer { encoder = nil }
        guard let encoder else { return }
        try await buffer.append(await encoder.encode(sampleAccumulator.drain(), endOfStream: true))
    }

    // scorciatoia: a dictation that fails here is retried later by the Scribe
    // upload, not by AssemblyAI; the team pipeline replaces both.
    private func finishStreaming(_ live: Streaming) async throws -> String {
        switch await live.concludi(entro: Self.dictationFinishSeconds) {
        case .success(let text):
            let normalized = DictationTextNormalizer.normalize(text)
            guard !normalized.isEmpty else { throw FlowBridgeError.emptyTranscript }
            return normalized
        case .failure(let error):
            throw FlowBridgeError.transcriptionFailed(error.description)
        }
    }

    private func stopCapture() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        spegniIlMicrofono()
    }

    // MARK: - Upload

    private func upload(fileURL: URL) async throws -> String {
        guard let apiKey = KeychainStore.load(.meetings) else {
            throw FlowBridgeError.transcriptionFailed("manca la chiave in Impostazioni")
        }
        guard let endpoint = URL(string: FlowBridgeConstants.cloudSpeechToTextURL) else {
            throw FlowBridgeError.transcriptionFailed("indirizzo del fornitore non valido")
        }

        let boundary = "flowbridge-\(UUID().uuidString)"

        // The multipart body goes to disk and is uploaded with
        // `upload(for:fromFile:)`: a 2-hour meeting is ~60 MB of AAC, and
        // holding the body in memory (plus URLSession's copy) is a jetsam
        // risk. The temp file is removed on every exit.
        // Launch-time recovery sweeps bodies orphaned by a kill mid-upload.
        let bodyURL = AudioSafetyBuffer.uploadBodyURL(for: fileURL)
        defer { try? FileManager.default.removeItem(at: bodyURL) }
        try writeMultipartBody(
            to: bodyURL,
            boundary: boundary,
            audioURL: fileURL
        )

        var request = URLRequest(url: endpoint, timeoutInterval: FlowBridgeConstants.cloudRequestTimeoutSeconds)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        // Ephemeral session: no caches, no cookies, nothing persisted.
        let session = URLSession(configuration: .ephemeral)
        let (data, response) = try await session.upload(for: request, fromFile: bodyURL)

        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw FlowBridgeError.transcriptionFailed("il fornitore ha risposto \(status)")
        }

        struct ScribeResponse: Decodable {
            let text: String
            let words: [Voci.Parola]?
        }
        let decoded = try JSONDecoder().decode(ScribeResponse.self, from: data)
        let text = decoded.words.flatMap { Voci.testo($0, pulisci: DictationTextNormalizer.normalize) }
            ?? DictationTextNormalizer.normalize(decoded.text)
        guard !text.isEmpty else {
            throw FlowBridgeError.emptyTranscript
        }
        return text
    }

    /// Streams the multipart body to `bodyURL`: the small fields and headers
    /// in memory, the audio in 1 MB chunks straight from the file. Never holds
    /// the whole payload.
    private func writeMultipartBody(to bodyURL: URL, boundary: String, audioURL: URL) throws {
        FileManager.default.createFile(atPath: bodyURL.path, contents: nil)
        let output = try FileHandle(forWritingTo: bodyURL)
        defer { try? output.close() }

        func append(_ string: String) throws {
            try output.write(contentsOf: Data(string.utf8))
        }

        try append("--\(boundary)\r\nContent-Disposition: form-data; name=\"model_id\"\r\n\r\n\(FlowBridgeConstants.cloudModelID)\r\n")
        try append("--\(boundary)\r\nContent-Disposition: form-data; name=\"language_code\"\r\n\r\n\(FlowBridgeConstants.cloudLanguageCode)\r\n")
        try append("--\(boundary)\r\nContent-Disposition: form-data; name=\"diarize\"\r\n\r\ntrue\r\n")
        try append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.aac\"\r\nContent-Type: audio/aac\r\n\r\n")

        let input = try FileHandle(forReadingFrom: audioURL)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }

        try append("\r\n--\(boundary)--\r\n")
    }
}

/// Same shape as the Apple engine's accumulator (single realtime producer,
/// single draining consumer, pre-reserved, O(1) swap under the lock).
private final class CloudSampleAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var reservedCapacity = 0
    private var peak: Float = 0

    func append(_ buffer: UnsafeBufferPointer<Float>) {
        let bufferPeak = buffer.reduce(0) { max($0, abs($1)) }
        lock.lock()
        samples.append(contentsOf: buffer)
        peak = bufferPeak
        lock.unlock()
    }

    /// Il picco dell'ultimo blocco del microfono, da 0 a 1: solo per far vedere che sente.
    func level() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return peak
    }

    func drain() -> [Float] {
        var drained: [Float] = []
        drained.reserveCapacity(reservedCapacity)
        lock.lock()
        swap(&drained, &samples)
        lock.unlock()
        return drained
    }

    func reset(expectedSamplesPerFlush: Int) {
        lock.lock()
        reservedCapacity = max(expectedSamplesPerFlush * 2, 4_096)
        samples.removeAll(keepingCapacity: false)
        samples.reserveCapacity(reservedCapacity)
        lock.unlock()
    }
}

/// Turns microphone buffers into the 16 kHz Int16 mono PCM AssemblyAI expects.
/// Runs on the audio thread, one buffer at a time.
private final class PCM16Resampler: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat

    init(from input: AVAudioFormat) throws {
        guard let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else {
            throw FlowBridgeError.recorderFailed("conversione dell'audio non disponibile")
        }
        self.output = output
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, converted.frameLength > 0 else { return nil }
        return Streaming.pcm16(converted)
    }
}
