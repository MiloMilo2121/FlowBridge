import AVFoundation
import FlowBridgeShared
import SwiftUI
import ActivityKit
import UIKit
import os

@MainActor
final class FlowBridgeCoordinator: ObservableObject {
    /// Single instance shared by the SwiftUI scene and by App Intents, which
    /// the system executes in this same process (AudioRecordingIntent /
    /// LiveActivityIntent) and which must reach the live audio session.
    static let shared = FlowBridgeCoordinator()

    enum State: Equatable {
        case idle
        /// Set before the first await of a start, so a second start
        /// (double tap, Action Button pressed twice) is refused.
        case starting
        case recording(startedAt: Date)
        case transcribing
        case ready
        case failed(String)

        /// No work in flight: a new start or job may begin.
        var isSettled: Bool {
            switch self {
            case .idle, .ready, .failed: true
            case .starting, .recording, .transcribing: false
            }
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastTranscript: TranscriptRecord?
    @Published private(set) var statusMessage: String?
    @Published private(set) var recordingElapsed: TimeInterval?
    @Published private(set) var microphoneLevel: Float = 0
    /// Which flow is recording or transcribing, nil when idle.
    @Published private(set) var activeMode: CloudEngine.Mode?
    /// Safety-buffer recordings automatic recovery gave up on; listed in
    /// Settings so the audio is never stranded on disk.
    @Published private(set) var unrecoveredDictations: [AudioSafetyBuffer.PendingRecording] = []

    private let transcriber = CloudEngine()
    private let activityController = DictationActivityController()
    private var transcriptStore: TranscriptStore?
    private var historyStore: TranscriptHistoryStore?
    private var pendingCommandStore: PendingCommandStore?
    private var elapsedTask: Task<Void, Never>?
    private var maxDurationTask: Task<Void, Never>?
    private var commandObserver: DarwinNotificationObserver?
    private var interruzioni: [NSObjectProtocol] = []
    private var liveSnapshotObserver: DarwinNotificationObserver?
    private var lastActivityPreview = ""
    private var lastActivityPushAt = Date.distantPast
    /// Per misurare: dal tocco al microfono acceso, e dal rilascio al testo.
    static let tempiKey = "ultimiTempi"
    private var comandoCreato: Date?
    private var fermaAppenaParte = false
    private var microfonoInMs = 0
    /// Bumped whenever history changes, so lists reload.
    @Published private(set) var historyRevision = 0
    /// Le riunioni partite per la pipeline del Mac, finche' il testo non torna.
    @Published private(set) var riunioniInAttesa: [Archivio.InAttesa] = []
    private let archivio = Archivio()
    private var microfonoProntoTask: Task<Void, Never>?

    init() {
        // Handlers go in here, not in `bootstrap()`: an intent can be the
        // very first code to run in this process, and a start request that
        // finds no handler throws, which opens the app instead of just
        // dictating. `AppDelegate` touches `.shared` at launch so this runs
        // before any intent can.
        registerCommandHub()
        osservaInterruzioni()
    }

    /// Una telefonata, Siri o una sveglia fermano il microfono senza dirlo: alla fine si riparte nella
    /// stessa registrazione. Lo stesso dopo un cambio della configurazione audio; se il microfono e'
    /// cambiato davvero (le AirPods in una dettatura), si chiude con quello che c'e'.
    private func osservaInterruzioni() {
        let centro = NotificationCenter.default
        interruzioni = [
            centro.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { nota in
                let tipo = (nota.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                guard tipo == .ended else { return }
                Task { @MainActor in await FlowBridgeCoordinator.shared.riprendiDopoInterruzione() }
            },
            centro.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { _ in
                Task { @MainActor in await FlowBridgeCoordinator.shared.riprendiDopoInterruzione() }
            },
        ]
    }

    private func riprendiDopoInterruzione() async {
        guard case .recording = state else { return }
        guard !(await transcriber.riprendi()) else { return }
        // Non si riparte: si chiude con quello che c'e', invece di mostrare «Registro» a microfono spento.
        await stopRecordingAndTranscribe()
        if case .failed = state { return }
        statusMessage = "La registrazione si è fermata per un'interruzione: la parte fatta è salva"
    }

    deinit {
        elapsedTask?.cancel()
        maxDurationTask?.cancel()
    }

    func bootstrap() async {
        activityController.chiudiOrfane()
        // Dalla versione con la dettatura nella tastiera: chiavi e vocabolario stanno dove la tastiera li legge.
        KeychainStore.condividi()
        if let condivise = try? SharedContainer.userDefaults() {
            for chiave in [FlowBridgeConstants.paroleKey, FlowBridgeConstants.testoMentreParliKey]
            where condivise.object(forKey: chiave) == nil {
                condivise.set(UserDefaults.standard.object(forKey: chiave), forKey: chiave)
            }
        }
        transcriptStore = try? TranscriptStore()
        historyStore = try? TranscriptHistoryStore()
        pendingCommandStore = try? PendingCommandStore()
        lastTranscript = transcriptStore?.latest()
        historyRevision += 1
        await recoverInterruptedDictationIfNeeded()
        // Observers come up only after recovery so a user trigger that fires
        // mid-recovery is deferred (see consumePendingCommand), not raced.
        registerObservers()
        await consumePendingCommand()
        await processQueuedAudioIfNeeded()
        await sincronizzaArchivio()
        #if DEBUG
        if let secondi = ProcessInfo.processInfo.environment[Self.autoprovaVariabile].flatMap(Double.init) {
            await autoprova(secondi)
        }
        if ProcessInfo.processInfo.environment["FLOWBRIDGE_SCHERMATA"] == "registrando" { registrazioneFinta() }
        #endif
    }

    /// Quanto si aspetta la tastiera che conferma lo stop (il Darwin arriva in pochi millisecondi).
    private static let attesaTastiera: Duration = .seconds(1)

    #if DEBUG
    /// Per le foto e il video nel simulatore: la schermata di registrazione si muove senza aprire il
    /// microfono del Mac. Nessun audio, nessun file: solo lo stato e un'onda calcolata.
    private func registrazioneFinta() {
        let inizio = Date().addingTimeInterval(-12 * 60 - 34)
        activeMode = .meeting
        state = .recording(startedAt: inizio)
        startElapsedTimer(from: inizio)
        Task { @MainActor [weak self] in
            var t = 0.0
            while let self, self.activeMode != nil {
                t += 0.1
                self.microphoneLevel = Float(0.08 + 0.18 * abs(sin(t * 2.3) * cos(t * 0.7)))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    #endif

    #if DEBUG
    private static let autoprovaVariabile = "FLOWBRIDGE_AUTOPROVA"

    /// Una dettatura fatta da sola e raccontata sulla console: lanciata dal Mac con
    /// `devicectl ... --console -e '{"FLOWBRIDGE_AUTOPROVA":"8"}'`, prova microfono, motore e
    /// testo sul telefono vero senza toccarlo.
    private func autoprova(_ secondi: Double) async {
        func dici(_ riga: String) { FileHandle.standardError.write(Data("AUTOPROVA \(riga)\n".utf8)) }
        dici("attività in tempo reale aperte: \(Activity<DictationActivityAttributes>.activities.count)")
        await toggleRecording()
        dici("avviata: stato \(state), \(statusMessage ?? "")")
        try? await Task.sleep(for: .seconds(secondi))
        dici("prima del rilascio: \(LiveTranscriptStore.latest()?.text.count ?? 0) caratteri nel campo")
        await toggleRecording()
        let fine = LiveTranscriptStore.latest()
        dici("motore: \(await transcriber.diagnosi())")
        dici("fine: stato \(state), \(statusMessage ?? ""), \(UserDefaults.standard.string(forKey: Self.tempiKey) ?? "")")
        // Il testo non si stampa: il microfono sente anche la stanza.
        dici(fine?.isError == true ? "errore: \(fine?.previewText ?? "")" : "testo: \(fine?.text.count ?? 0) caratteri")
    }
    #endif

    /// Il testo di una riunione corretto a mano resta su questo telefono; le parole cambiate vanno
    /// al Mac come correzioni, e da li' nel vocabolario.
    func correggi(_ id: UUID, testo: String, imparate: [Correzioni.Coppia]) async {
        try? await historyStore?.aggiorna(testo: testo, id: id)
        historyRevision += 1
        for coppia in imparate {
            let voce = VoceDiario(correzione: coppia, call: "voce:\(id.uuidString)")
            try? Coda.correzioni.accoda(voce, nome: voce.id.uuidString)
        }
        if !imparate.isEmpty { await sincronizzaArchivio() }
    }

    /// Un giro con l'archivio condiviso. Chiede a iOS qualche secondo in piu' se l'app va in
    /// sottofondo a meta' caricamento.
    // scorciatoia: una riunione lunga che non finisce di salire in quei secondi riparte da capo alla
    // prossima apertura; se succede spesso, serve una URLSession in background.
    func sincronizzaArchivio() async {
        await raccogliDettatureDellaTastiera()
        let compito = UIApplication.shared.beginBackgroundTask(withName: "archivio")
        defer { UIApplication.shared.endBackgroundTask(compito) }
        if let historyStore, await archivio.sincronizza(storia: historyStore) { historyRevision += 1 }
        riunioniInAttesa = Archivio.inAttesa()
    }

    /// Le dettature fatte dalla tastiera entrano nella cronologia, e da li' nell'archivio. Le aggiunge
    /// solo l'app: la tastiera ha poca memoria per riscrivere il file intero.
    private func raccogliDettatureDellaTastiera() async {
        let coda = Coda<TranscriptRecord>.dettature.inAttesa()
        guard let historyStore, !coda.isEmpty, (try? await historyStore.merge(coda.map(\.voce))) != nil else { return }
        coda.forEach { try? FileManager.default.removeItem(at: $0.file) }
        historyRevision += 1
    }

    /// Wires App Intents to this coordinator.
    private func registerCommandHub() {
        DictationCommandHub.shared.startHandler = { [weak self] in
            try await self?.startBackgroundDictation()
        }
        DictationCommandHub.shared.stopHandler = { [weak self] in
            await self?.stopIfRecording()
        }
        DictationCommandHub.shared.toggleHandler = { [weak self] in
            await self?.toggleRecording()
        }
    }

    private func registerObservers() {
        // Pending commands can be written while the app is backgrounded under
        // an active audio session (e.g. from the keyboard or a fallback
        // intent path); react immediately instead of waiting for foreground.
        commandObserver = DarwinNotificationObserver(
            name: FlowBridgeConstants.pendingCommandDidChangeDarwinName
        ) {
            Task { @MainActor in
                await FlowBridgeCoordinator.shared.consumePendingCommand()
            }
        }

        // Mirror live transcript snapshots into the Live Activity so the
        // Dynamic Island shows the words as they stream.
        liveSnapshotObserver = DarwinNotificationObserver(
            name: FlowBridgeConstants.liveTranscriptDidChangeDarwinName
        ) {
            Task { @MainActor in
                FlowBridgeCoordinator.shared.pushLiveSnapshotToActivity()
            }
        }
    }

    /// Start requested by `StartDictationIntent` while the app may be
    /// backgrounded: no permission prompt is possible there, and the Live
    /// Activity must be up for as long as the recording runs (the system
    /// stops background audio otherwise). Throws when the background path is
    /// not viable so the intent can fall back to opening the app.
    func startBackgroundDictation() async throws {
        switch state {
        case .recording where activeMode == .dictation:
            // Il tasto Azione ha un solo controllo: la seconda pressione ferma la dettatura.
            await stopRecordingAndTranscribe()
            return
        case .recording, .starting:
            // Una riunione in corso non si ferma dal tasto Azione; un avvio a meta' e' gia' servito.
            return
        case .transcribing:
            // La dettatura di prima sta finendo: la pressione si ignora. Un errore qui farebbe chiedere
            // a iOS di continuare in FlowBridge, cioe' aprirebbe l'app per niente.
            return
        case .idle, .ready, .failed:
            break
        }
        // La tastiera sta dettando: la pressione la ferma, come la seconda pressione ferma una dettatura
        // dell'app. Una seconda dettatura in parallelo scriverebbe il testo due volte.
        if let ultima = LiveTranscriptStore.latest(), ultima.isRecording, !ultima.isFinal,
           Date().timeIntervalSince(ultima.updatedAt) < FlowBridgeConstants.dettaturaTastieraMassimaSecondi,
           (try? SharedContainer.userDefaults())?.string(forKey: FlowBridgeConstants.ultimaDettaturaTastieraKey)
               == ultima.sessionID.uuidString {
            DarwinNotifier.post(FlowBridgeConstants.fermaTastieraDarwinName)
            try? await Task.sleep(for: Self.attesaTastiera)
            if (try? SharedContainer.userDefaults())?.string(forKey: FlowBridgeConstants.tastieraFermataKey)
                == ultima.sessionID.uuidString { return }
            // Nessuna risposta: iOS ha chiuso la tastiera a meta'. Si chiude la sua istantanea e si detta da qui.
            (try? LiveTranscriptStore())?.writeFinal(sessionID: ultima.sessionID, text: "")
        }
        guard MicrophonePermission.isGranted else {
            throw FlowBridgeError.microphonePermissionDenied
        }
        // Without a Live Activity the system stops background audio, so this
        // path is only viable if the activity can actually go up.
        guard activityController.isAvailable else {
            Self.log.error("attività in tempo reale non autorizzate per FlowBridge")
            throw FlowBridgeError.liveActivityUnavailable
        }

        await startRecording(.dictation, requestPermission: false, requiresActivity: true)

        guard case .recording = state else {
            throw FlowBridgeError.recorderFailed(statusMessage ?? "avvio in sottofondo non riuscito")
        }
    }

    func handleScenePhase(_ phase: ScenePhase) async {
        switch phase {
        case .active:
            await consumePendingCommand()
            await processQueuedAudioIfNeeded()
            await sincronizzaArchivio()
        case .background:
            switch state {
            case .recording:
                statusMessage = "Registro in sottofondo"
            case .idle, .starting, .ready, .failed, .transcribing:
                break
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    func consumePendingCommand() async {
        if case .transcribing = state {
            // A toggle/stop that lands while the previous dictation is being
            // transcribed has already been satisfied: the recording stopped.
            // Replaying it afterwards would START a new dictation the user
            // never asked for, so drop it. Queued-audio work is real and
            // stays stored for the drain at the end of the transcription.
            if let stale = pendingCommandStore?.peek()?.command,
               stale == .toggleRecording || stale == .stopRecording {
                _ = pendingCommandStore?.consume()
            }
            return
        }

        // Un comando che nessuno ha eseguito subito (l'app era chiusa e non si e' aperta) non deve
        // far partire una dettatura minuti dopo, alla prossima apertura.
        guard let pending = pendingCommandStore?.consume(),
              pending.command == .transcribeQueuedAudio
                || Date().timeIntervalSince(pending.createdAt) < FlowBridgeConstants.comandoScadeSecondi
        else { return }
        let command = pending.command

        switch command {
        case .toggleRecording:
            comandoCreato = pending.createdAt
            await toggleRecording()
            comandoCreato = nil
        case .stopRecording:
            if activeMode != .meeting { await stopIfRecording() }
        case .transcribeQueuedAudio:
            await processQueuedAudioIfNeeded()
        }
    }

    /// Action Button, intents and the keyboard: start or stop a dictation.
    func toggleRecording() async {
        // La tastiera e le scorciatoie dettano: una riunione in corso si ferma solo dal suo «Ferma».
        guard activeMode != .meeting else { return }
        await toggle(.dictation)
    }

    /// The Record button in the app: start or stop a meeting.
    func toggleMeeting() async {
        await toggle(.meeting)
    }

    private func toggle(_ mode: CloudEngine.Mode) async {
        switch state {
        case .recording:
            await stopRecordingAndTranscribe()
        case .starting, .transcribing:
            break
        case .idle, .ready, .failed:
            await startRecording(mode)
        }
    }

    func requestMicrophonePermission() async -> Bool {
        await MicrophonePermission.request()
    }

    var history: TranscriptHistoryStore? { historyStore }

    /// - Parameter requiresActivity: background starts only. Without a
    ///   visible Live Activity the system tears the audio down, so a refused
    ///   activity request fails the start.
    private func startRecording(_ mode: CloudEngine.Mode, requestPermission: Bool = true, requiresActivity: Bool = false) async {
        // Only a settled coordinator may start: during recording or
        // transcription (including recovery) a start would overwrite the
        // state of the work in flight.
        guard state.isSettled else { return }
        state = .starting
        fermaAppenaParte = false
        activeMode = mode
        let startedAt = Date()
        let sessionID = UUID()
        do {
            if requestPermission {
                guard await MicrophonePermission.request() else {
                    throw FlowBridgeError.microphonePermissionDenied
                }
            } else {
                guard MicrophonePermission.isGranted else {
                    throw FlowBridgeError.microphonePermissionDenied
                }
            }

            lastActivityPreview = ""
            lastActivityPushAt = .distantPast
            // The Live Activity goes up first: background starts via
            // AudioRecordingIntent require a visible activity to keep audio.
            let activityStarted = activityController.start(sessionID: sessionID, startedAt: startedAt, isMeeting: mode == .meeting)
            if requiresActivity, !activityStarted {
                if let motivo = activityController.lastRefusal {
                    throw FlowBridgeError.recorderFailed("iOS non apre l'attività in tempo reale (\(motivo))")
                }
                throw FlowBridgeError.liveActivityUnavailable
            }
            do {
                try await transcriber.startLiveTranscription(sessionID: sessionID, mode: mode)
            } catch let error as FlowBridgeError {
                throw error
            } catch {
                throw FlowBridgeError.recorderFailed(error.localizedDescription)
            }
            microfonoInMs = Int(Date().timeIntervalSince(comandoCreato ?? startedAt) * 1000)

            state = .recording(startedAt: startedAt)
            statusMessage = nil
            startElapsedTimer(from: startedAt)
            startMaxDurationTimer()
            HapticPlayer.listeningStarted()
            UIAccessibility.post(notification: .announcement, argument: "Listening")
            if fermaAppenaParte { await stopRecordingAndTranscribe() }
        } catch {
            activityController.end(immediately: true)
            activeMode = nil
            fail(error)
            await transcriber.unload()
        }
    }

    private func stopRecordingAndTranscribe() async {
        elapsedTask?.cancel()
        maxDurationTask?.cancel()
        recordingElapsed = nil
        HapticPlayer.listeningStopped()
        if activeMode == .dictation { tieniProntoIlMicrofono() }

        let recordingStartedAt: Date
        if case .recording(let startedAt) = state {
            recordingStartedAt = startedAt
        } else {
            recordingStartedAt = Date()
        }

        do {
            let duration = Date().timeIntervalSince(recordingStartedAt)
            state = .transcribing
            activityController.update(
                phase: .transcribing,
                transcriptPreview: LiveTranscriptStore.latest()?.text ?? "",
                startedAt: recordingStartedAt
            )

            if activeMode == .meeting, Archivio.configurato {
                // La riunione la trascrive la pipeline del Mac: vocabolario, correzione, cancello.
                let file = try await transcriber.stopKeepingRecording()
                try Archivio.accoda(file, inizio: recordingStartedAt, durata: duration)
                statusMessage = "Riunione inviata al Mac per la trascrizione"
                state = .ready
                activityController.finish(transcriptPreview: "", startedAt: recordingStartedAt)
                HapticPlayer.transcriptReady()
                activeMode = nil
                refreshUnrecoveredDictations()
                await sincronizzaArchivio()
                await consumePendingCommand()
                return
            }
            var copiato = false
            let rilascio = Date()
            let record = try await transcriber.stopLiveTranscription(duration: duration)
            UserDefaults.standard.set(
                "microfono in \(microfonoInMs) ms, testo in \(Int(Date().timeIntervalSince(rilascio) * 1000)) ms",
                forKey: Self.tempiKey)
            // Fuori dalla partenza: chi detta solo dal tasto Azione non apre mai l'app.
            Calendario.aggiornaContesto()
            try? await historyStore?.add(record)
            if record.source == .meeting {
                statusMessage = "Riunione trascritta"
            } else {
                // Only dictations go to the clipboard and the keyboard.
                try transcriptStore?.save(record)
                lastTranscript = record
                copiato = Self.copia(record.text)
                statusMessage = copiato ? "Copiato" : "Pronta: la inserisce la tastiera FlowBridge"
            }
            state = .ready
            historyRevision += 1
            activityController.finish(transcriptPreview: record.text, startedAt: recordingStartedAt,
                                      avvisa: record.source != .meeting, copiato: copiato,
                                      restaPronta: record.source != .meeting)
            HapticPlayer.transcriptReady()
            UIAccessibility.post(notification: .announcement, argument: "Trascrizione pronta")
        } catch {
            microfonoProntoTask?.cancel()
            await transcriber.spegniIlMicrofono()
            activityController.finish(transcriptPreview: "", startedAt: recordingStartedAt, failed: true)
            fail(error)
        }
        activeMode = nil
        refreshUnrecoveredDictations()
        Task { await sincronizzaArchivio() }

        // Queued-audio work (share extension) that arrived while this
        // transcription ran was left in the store: drain it now that the
        // coordinator is free, instead of waiting for the next activation.
        await consumePendingCommand()
    }

    /// Il microfono resta pronto qualche minuto dopo una dettatura (lo accende il motore allo stop),
    /// e allo scadere si spegne.
    private func tieniProntoIlMicrofono() {
        microfonoProntoTask?.cancel()
        microfonoProntoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(FlowBridgeConstants.microfonoProntoSecondi))
            // Anche se l'app sta trascrivendo altro: una dettatura nuova avrebbe gia' annullato l'attesa.
            guard !Task.isCancelled, let self else { return }
            self.activityController.chiudiPronta()
            await self.transcriber.spegniIlMicrofono()
        }
    }

    /// Streams the latest live snapshot into the Live Activity while
    /// recording (triggered by the Darwin notification the engine posts on
    /// every snapshot write).
    private func pushLiveSnapshotToActivity() {
        guard case .recording(let startedAt) = state, activityController.isActive else { return }
        guard let snapshot = LiveTranscriptStore.latest(), snapshot.isRecording else { return }

        // Engines can emit many snapshots per second; the island only needs
        // changed content at a human cadence. Dropped frames are fine — the
        // next snapshot supersedes them.
        let now = Date()
        guard snapshot.text != lastActivityPreview,
              now.timeIntervalSince(lastActivityPushAt) >= FlowBridgeConstants.liveActivityMinUpdateInterval else {
            return
        }
        lastActivityPreview = snapshot.text
        lastActivityPushAt = now

        activityController.update(
            phase: .recording,
            transcriptPreview: snapshot.text,
            startedAt: startedAt
        )
    }

    private func processQueuedAudioIfNeeded() async {
        // Never start a file transcription while a live session runs: it
        // would clobber the .recording state, orphaning the Live Activity
        // and the audio session.
        guard state.isSettled else { return }

        guard let url = QueuedAudioStore.latestQueuedAudioURL() else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            try? QueuedAudioStore.clear(removeFile: false)
            fail(FlowBridgeError.queuedAudioMissing)
            return
        }

        state = .transcribing
        statusMessage = url.lastPathComponent

        do {
            let duration = await AudioFileDurationReader.duration(of: url) ?? 0
            let recording = RecordedAudio(url: url, duration: duration)
            let record = try await transcriber.transcribe(recording: recording, source: .sharedAudio)
            try? await historyStore?.add(record)
            historyRevision += 1
            try transcriptStore?.save(record)
            try? QueuedAudioStore.clear(removeFile: true)
            lastTranscript = record
            UIPasteboard.general.string = record.text
            state = .ready
            statusMessage = "Copiato"
        } catch {
            fail(error)
        }
    }

    private func recoverInterruptedDictationIfNeeded() async {
        guard case .idle = state else { return }
        guard let directory = try? AudioSafetyBuffer.defaultDirectory() else { return }

        // Cloud upload bodies orphaned by a kill mid-upload: a copy of a recording
        // that is still here, so only disk space is at stake.
        AudioSafetyBuffer.removeStaleUploadBodies(in: directory)
        defer { refreshUnrecoveredDictations() }

        let pending = AudioSafetyBuffer.pendingRecordings(in: directory)
        guard !pending.isEmpty else { return }

        // Nothing leaves the phone on its own: an interrupted recording may be
        // one the user did not want transcribed. It waits in Settings.
        for recording in pending where !recording.isExhausted {
            guard recording.duration >= FlowBridgeConstants.safetyBufferMinimumRecoverySeconds else {
                // Sub-second holds no speech: nothing worth keeping.
                AudioSafetyBuffer.remove(recording)
                continue
            }
            AudioSafetyBuffer.park(recording)
            statusMessage = "Una registrazione interrotta aspetta in Impostazioni"
        }
    }

    /// Transcribes a safety-buffer recording and, only once the transcript is
    /// safely stored, deletes it. On failure the file stays: it is still the
    /// user's dictation and the only copy of it.
    private func transcribeRecovered(_ recording: AudioSafetyBuffer.PendingRecording) async -> Bool {
        do {
            let audio = RecordedAudio(url: recording.url, duration: recording.duration)
            let record = try await transcriber.transcribe(recording: audio, source: .recovered)
            try? await historyStore?.add(record)
            historyRevision += 1
            try transcriptStore?.save(record)
            lastTranscript = record
            UIPasteboard.general.string = record.text
            state = .ready
            HapticPlayer.transcriptReady()
            AudioSafetyBuffer.remove(recording)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Unrecovered dictations (Settings)

    /// Re-reads the interrupted recordings waiting for the user.
    func refreshUnrecoveredDictations() {
        guard let directory = try? AudioSafetyBuffer.defaultDirectory() else {
            unrecoveredDictations = []
            return
        }
        unrecoveredDictations = AudioSafetyBuffer.exhaustedRecordings(in: directory)
    }

    /// User-initiated retry of an exhausted recording. The attempt counter
    /// restarts: this is a deliberate retry, not the launch loop. Returns
    /// false (and leaves the file) when the coordinator is busy or the
    /// transcription fails again.
    @discardableResult
    func retryUnrecoveredDictation(_ recording: AudioSafetyBuffer.PendingRecording) async -> Bool {
        guard state.isSettled else {
            statusMessage = FlowBridgeError.dictationBusy.errorDescription
            return false
        }
        defer { refreshUnrecoveredDictations() }

        guard let reset = AudioSafetyBuffer.resetRecoveryAttempts(recording),
              let attempt = AudioSafetyBuffer.recordRecoveryAttempt(reset) else {
            statusMessage = "La registrazione non si apre"
            return false
        }

        state = .transcribing
        statusMessage = "Trascrivo la registrazione salvata"
        if await transcribeRecovered(attempt) {
            statusMessage = "Registrazione trascritta e copiata"
            return true
        }
        // Back among the exhausted: the user retried by hand, so the
        // launch loop should not pick it up again on its own.
        AudioSafetyBuffer.park(attempt)
        state = .idle
        statusMessage = "La registrazione salvata non si è potuta trascrivere"
        return false
    }

    /// Deletes an exhausted recording at the user's explicit request — the
    /// only path, besides a stored transcript, that removes audio.
    func discardUnrecoveredDictation(_ recording: AudioSafetyBuffer.PendingRecording) {
        AudioSafetyBuffer.remove(recording)
        refreshUnrecoveredDictations()
    }

    private func stopIfRecording() async {
        switch state {
        case .recording:
            await stopRecordingAndTranscribe()
        case .starting:
            // Il dito ha lasciato il tasto prima che il microfono fosse acceso: si ferma appena parte.
            fermaAppenaParte = true
        case .idle, .ready, .failed:
            // «Ferma» sull'attivita' di un'app morta mentre registrava: qui non c'e' niente da fermare.
            activityController.chiudiOrfane()
        case .transcribing:
            break
        }
    }

    private func startElapsedTimer(from startDate: Date) {
        elapsedTask?.cancel()
        elapsedTask = Task { [weak self] in
            while !Task.isCancelled {
                await MainActor.run {
                    self?.recordingElapsed = Date().timeIntervalSince(startDate)
                    self?.microphoneLevel = self?.transcriber.microphoneLevel ?? 0
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func startMaxDurationTimer() {
        maxDurationTask?.cancel()
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(FlowBridgeConstants.maxRecordingSeconds))
            await self?.stopIfRecording()
        }
    }

    /// Negli appunti solo con l'app in primo piano: da sottofondo iOS li nega (PBErrorDomain 10) e
    /// il vecchio contenuto resterebbe li', mentre l'isola direbbe «Copiato».
    private static func copia(_ testo: String) -> Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        UIPasteboard.general.string = testo
        return true
    }

    private static let log = Logger(subsystem: "com.marcomilanello.flowbridge", category: "dettatura")

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        state = .failed(message)
        statusMessage = message
        HapticPlayer.failed()
        Self.log.error("\(message, privacy: .public)")
    }
}
