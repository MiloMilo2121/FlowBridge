import FlowBridgeShared
import UIKit

private let finestraDoppioSpazio: TimeInterval = 0.5
private let durataAiuto: Duration = .seconds(2)
private let durataImparato: Duration = .seconds(4)
/// Un errore resta nella barra il tempo di leggerlo, poi torna la barra di sempre.
private let durataErrore: Duration = .seconds(5)
/// L'ultima sessione in cui una tastiera ha gia' scritto. iOS ricrea la tastiera ogni volta che
/// ricompare: senza questo ricordo condiviso, tornando a FlowBridge la dettatura rientrava una seconda volta.
private let sessioneToccataKey = "tastieraSessioneToccata"
private let testoScrittoKey = "tastieraTestoScritto"
private let testoNonScritto = "Il testo completo è in FlowBridge"
/// Una dettatura finita da piu' di cosi' non si inserisce: e' di un altro momento, non di questo campo.
/// L'app viva (microfono pronto) prende il comando in pochi millisecondi: oltre, va aperta.
private let attesaApp: Duration = .milliseconds(500)
private let testoAiuto = "Tieni premuto il tasto Azione per dettare"
private let testoSenzaAccesso = "Per dettare dalla tastiera: Impostazioni → FlowBridge → Tastiere → Accesso completo"
private let urlDetta = "flowbridge://detta"
private let testoAscolto = "Ti ascolto…"
/// Come `OsservaCampo` sul Mac: dopo una dettatura si rilegge il campo ogni 3 s per due minuti.
private let osservaOgni: Duration = .seconds(3)
private let osservaLetture = 40

/// La vista radice: con `UIInputViewAudioFeedback` i tasti fanno il click di sistema.
private final class Fondo: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

final class KeyboardViewController: UIInputViewController {
    private let tastiera = Tastiera()
    private var altezza: NSLayoutConstraint?
    private var ultimoSpazio = Date.distantPast
    private var aiuto: Task<Void, Never>?
    private var osservazione: Task<Void, Never>?
    private var dettatura: DettaturaTastiera?
    private var liveTimer: Timer?
    private var darwinObserver: DarwinNotificationObserver?
    private var fermaObserver: DarwinNotificationObserver?
    private var lastInsertedText = ""
    private var lastSessionID: UUID?
    private var lastSequence = 0
    private var completedSessionID: UUID?
    /// Set when the field no longer matches what we inserted (the user
    /// typed, moved the caret, or the host app auto-corrected): from that
    /// moment we stop touching the field for the rest of the session — the
    /// finished transcript stays in the app's history.
    private var liveInsertAborted = false

    isolated deinit {
        liveTimer?.invalidate()
    }

    override func loadView() {
        view = Fondo(frame: .zero, inputViewStyle: .keyboard)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tastiera.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tastiera)
        NSLayoutConstraint.activate([
            tastiera.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tastiera.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tastiera.topAnchor.constraint(equalTo: view.topAnchor),
            tastiera.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let h = view.heightAnchor.constraint(equalToConstant: Tastiera.altezza(compatta: false))
        h.priority = UILayoutPriority(999)
        h.isActive = true
        altezza = h
        tastiera.comandi = Comandi(
            carattere: { [weak self] in self?.scrivi($0) },
            cancella: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
                self?.aggiornaMaiuscole()
            },
            cancellaParola: { [weak self] in self?.cancellaParola() },
            spazio: { [weak self] in self?.spazio() },
            invio: { [weak self] in self?.invio() },
            nuvoletta: { [weak self] in self?.detta() },
            nuvolettaLasciata: { [weak self] in self?.fermaDettatura() },
            globo: { [weak self] in self?.advanceToNextInputMode() },
            sposta: { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) },
            ricalcola: { [weak self] in self?.aggiornaMaiuscole() }
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Il campo e il globo chiesti prima che la tastiera sia comparsa a volte fanno cadere il processo
        // dentro UIKit, che punta ancora al campo di prima.
        tastiera.mostraGlobo = needsInputModeSwitchKey
        aggiornaCampo()
        // I gesti di sistema ai bordi (Home, Centro di Controllo) trattengono il tocco ~0,3 s prima di
        // passarlo: i tasti vicino al bordo sembravano lenti. Le tastiere di Apple non hanno l'attesa.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // La vibrazione dei tasti, come le altre cose fuori dalla sandbox, vuole l'accesso completo.
        tastiera.aptico = hasFullAccess ? UIImpactFeedbackGenerator(style: .light) : nil
        tastiera.aptico?.prepare()  // anche il primo tasto vibra subito
        aggiornaBarra()
        startLiveUpdates()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // La tastiera sparisce: la dettatura si chiude e il testo resta nella cronologia dell'app.
        dettatura?.ferma()
        stopLiveUpdates()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        altezza?.constant = Tastiera.altezza(compatta: traitCollection.verticalSizeClass == .compact)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        aggiornaCampo()
    }

    // MARK: - Scrivere

    private func aggiornaCampo() {
        let proxy = textDocumentProxy
        view.overrideUserInterfaceStyle = proxy.keyboardAppearance == .dark ? .dark : .unspecified
        tastiera.invio = Self.invio(proxy.returnKeyType ?? .default)
        aggiornaMaiuscole()
    }

    private func scrivi(_ c: String) {
        textDocumentProxy.insertText(c)
        // Come iOS: dopo l'apostrofo si torna alle lettere.
        if c == "'", tastiera.pagina != .lettere { tastiera.vaiA(.lettere) }
        // Dopo un carattere la maiuscola automatica si spegne: si sa senza rileggere il campo. Una
        // lettura per tasto rallenta chi scrive veloce; il resto lo sistema `textDidChange`.
        if tastiera.maiuscole == .una, textDocumentProxy.autocapitalizationType != .allCharacters {
            tastiera.maiuscole = .no
        }
    }

    private func spazio() {
        let prima = textDocumentProxy.documentContextBeforeInput ?? ""
        let ora = Date()
        // Doppio spazio dopo una parola: il primo diventa un punto, come iOS.
        if ora.timeIntervalSince(ultimoSpazio) < finestraDoppioSpazio, prima.hasSuffix(" "),
           let c = prima.dropLast().last, c.isLetter || c.isNumber {
            textDocumentProxy.deleteBackward()
            textDocumentProxy.insertText(". ")
            ultimoSpazio = .distantPast
        } else {
            textDocumentProxy.insertText(" ")
            ultimoSpazio = ora
        }
        if tastiera.pagina != .lettere { tastiera.vaiA(.lettere) }
        aggiornaMaiuscole()
    }

    private func invio() {
        textDocumentProxy.insertText("\n")
        if tastiera.pagina != .lettere { tastiera.vaiA(.lettere) }
        aggiornaMaiuscole()
    }

    private func cancellaParola() {
        let prima = textDocumentProxy.documentContextBeforeInput ?? ""
        let spazi = prima.reversed().prefix { $0.isWhitespace }.count
        let parola = prima.dropLast(spazi).reversed().prefix { !$0.isWhitespace }.count
        for _ in 0..<max(1, spazi + parola) { textDocumentProxy.deleteBackward() }
        aggiornaMaiuscole()
    }

    private func aggiornaMaiuscole() {
        guard tastiera.maiuscole != .bloccate else { return }
        let tipo = textDocumentProxy.autocapitalizationType ?? .sentences
        let prima = textDocumentProxy.documentContextBeforeInput ?? ""
        tastiera.maiuscole = Self.maiuscolaAutomatica(tipo, prima: prima) ? .una : .no
    }

    /// Le regole delle maiuscole automatiche di iOS, sul testo prima del cursore.
    static func maiuscolaAutomatica(_ tipo: UITextAutocapitalizationType, prima: String) -> Bool {
        switch tipo {
        case .none: return false
        case .allCharacters: return true
        case .words: return prima.last.map(\.isWhitespace) ?? true
        default:
            guard let ultimo = prima.last else { return true }
            if ultimo.isNewline { return true }
            guard ultimo == " " else { return false }
            return prima.reversed().first { $0 != " " }.map { ".?!\n".contains($0) } ?? true
        }
    }

    private static func invio(_ tipo: UIReturnKeyType) -> Invio {
        switch tipo {
        case .go: Invio(etichetta: "vai", blu: true)
        case .google, .yahoo, .search: Invio(etichetta: "cerca", blu: true)
        case .join: Invio(etichetta: "accedi", blu: true)
        case .next: Invio(etichetta: "avanti")
        case .route: Invio(etichetta: "percorso", blu: true)
        case .send: Invio(etichetta: "invia", blu: true)
        case .done: Invio(etichetta: "fine", blu: true)
        case .emergencyCall: Invio(etichetta: "SOS", blu: true)
        case .continue: Invio(etichetta: "continua", blu: true)
        default: Invio()
        }
    }

    // MARK: - La barra sopra i tasti

    /// La nuvoletta avvia o ferma la dettatura, nella tastiera stessa. Una dettatura partita dall'app
    /// (tasto Azione) si ferma da qui come prima.
    private func detta() {
        guard hasFullAccess else { return mostraMessaggioBreve(testoSenzaAccesso) }
        if let dettatura { return dettatura.ferma() }
        DettaturaTastiera.chiudiRimasta()
        aggiornaBarra()
        guard !tastiera.ascolto, let nuova = DettaturaTastiera(
            in: view,
            ripiego: { [weak self] in self?.dettaConLApp() },
            fine: { [weak self] messaggio in
                self?.dettatura = nil
                if let messaggio { self?.mostraMessaggioBreve(messaggio, per: durataErrore) }
            }
        ) else { return dettaConLApp() }
        dettatura = nuova
    }

    /// Il giro di prima, per quando il microfono non si apre nella tastiera: la tastiera chiede la
    /// dettatura all'app con un comando. Se l'app e' viva lo prende subito; se il comando e' ancora
    /// li', l'app e' ferma o chiusa: si apre un attimo FlowBridge, che lo esegue.
    private func dettaConLApp() {
        guard let comandi = try? PendingCommandStore(), (try? comandi.write(.toggleRecording)) != nil
        else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: attesaApp)
            guard let self, comandi.peek() != nil else { return }
            if !self.apriApp() { self.mostraMessaggioBreve(testoAiuto) }
        }
    }

    /// La nuvoletta lasciata dopo averla tenuta: la dettatura si ferma. Se il comando d'avvio e' ancora
    /// li', l'app non era viva e si sta aprendo: la dettatura resta accesa e la ferma il prossimo tocco.
    private func fermaDettatura() {
        if let dettatura { return dettatura.ferma() }
        guard let comandi = try? PendingCommandStore(), comandi.peek() == nil else { return }
        try? comandi.write(.stopRecording)
    }

    /// Le estensioni non hanno `UIApplication.shared`: l'app si raggiunge risalendo la catena dei responder.
    private func apriApp() -> Bool {
        guard let url = URL(string: urlDetta) else { return false }
        let selettore = NSSelectorFromString("openURL:options:completionHandler:")
        var r: UIResponder? = self
        while let corrente = r {
            if let app = corrente as? UIApplication, app.responds(to: selettore) {
                typealias Apri = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                unsafeBitCast(app.method(for: selettore), to: Apri.self)(app, selettore, url as NSURL, [:], nil)
                return true
            }
            r = corrente.next
        }
        return false
    }

    private func mostraMessaggioBreve(_ testo: String, per durata: Duration = durataAiuto) {
        aiuto?.cancel()
        tastiera.mostraMessaggio(testo)
        aiuto = Task { [weak self] in
            try? await Task.sleep(for: durata)
            guard !Task.isCancelled else { return }
            self?.aiuto = nil
            self?.aggiornaBarra()
        }
    }

    private func aggiornaBarra(_ snapshot: LiveTranscriptSnapshot? = LiveTranscriptStore.latest()) {
        // Un'istantanea rimasta «in registrazione» da una sessione caduta non deve accendere la nuvoletta.
        let recente = Date().addingTimeInterval(-FlowBridgeConstants.maxRecordingSeconds)
        let ascolto = snapshot.map { $0.isRecording && !$0.isFinal && !$0.isError && $0.updatedAt > recente }
        tastiera.ascolto = ascolto ?? false
        guard aiuto == nil else { return }
        tastiera.mostraMessaggio(ascolto == true ? testoAscolto : nil)
    }

    // MARK: - La dettatura che arriva dall'app

    /// Live updates are push-based: the app posts a Darwin notification after
    /// every snapshot write and the keyboard reloads on delivery. A slow
    /// timer covers a missed notification without burning CPU.
    private func startLiveUpdates() {
        darwinObserver = DarwinNotificationObserver(
            name: FlowBridgeConstants.liveTranscriptDidChangeDarwinName
        ) { [weak self] in
            MainActor.assumeIsolated {
                self?.applyLiveSnapshotIfNeeded()
            }
        }
        // Il tasto Azione premuto mentre la tastiera detta: la ferma, come la nuvoletta.
        fermaObserver = DarwinNotificationObserver(name: FlowBridgeConstants.fermaTastieraDarwinName) { [weak self] in
            MainActor.assumeIsolated { self?.dettatura?.ferma() }
        }

        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(
            withTimeInterval: FlowBridgeConstants.keyboardSafetyRefreshInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyLiveSnapshotIfNeeded()
            }
        }
    }

    private func stopLiveUpdates() {
        darwinObserver = nil
        fermaObserver = nil
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func applyLiveSnapshotIfNeeded() {
        let latest = LiveTranscriptStore.latest()
        guard let snapshot = latest else { return aggiornaBarra(nil) }
        aggiornaBarra(snapshot)
        // Never dictate into password/secure fields.
        guard textDocumentProxy.isSecureTextEntry != true else { return }
        guard !(snapshot.isFinal && completedSessionID == snapshot.sessionID) else { return }

        if snapshot.sessionID != lastSessionID {
            // La dettatura di prima non si osserva piu': nel campo ora entrano parole nuove.
            osservazione?.cancel()
            lastInsertedText = ""
            lastSequence = 0
            completedSessionID = nil
            liveInsertAborted = false
            lastSessionID = snapshot.sessionID
            let scritto = Self.scritto.flatMap { $0.sessione == snapshot.sessionID ? $0.testo : nil }
            switch snapshot.primaVista(scritto: scritto) {
            case .scrivi(let da):
                lastInsertedText = da
            case .ignora:
                lastSequence = snapshot.sequence
                return
            case .chiusa:
                liveInsertAborted = true
                completedSessionID = snapshot.sessionID
                return
            }
        }

        // An error snapshot carries the message in `previewText` and an
        // EMPTY text. It must never reach the diff: the field holds the
        // words already inserted for this session, so diffing "" against it
        // would delete the user's dictation. Show the message, close the
        // session, touch nothing.
        //
        // An empty FINAL (the engine heard nothing it would commit) gets the
        // same treatment: it would otherwise erase the volatile words the
        // user watched appear. Stale words are easy to fix by hand; words
        // deleted by the keyboard are not.
        if snapshot.isError || (snapshot.isFinal && snapshot.text.isEmpty) {
            if snapshot.isError { mostraMessaggioBreve(snapshot.previewText, per: durataErrore) }
            lastSequence = max(lastSequence, snapshot.sequence)
            completedSessionID = snapshot.sessionID
            return
        }

        guard !liveInsertAborted else {
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
                mostraMessaggioBreve(testoNonScritto)
            }
            return
        }

        guard snapshot.sequence > lastSequence else { return }
        lastSequence = snapshot.sequence

        let nextText = snapshot.text
        guard nextText != lastInsertedText else {
            // Il caso piu' comune: a fine dettatura le parole sono gia' tutte nel campo.
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
                osservaCorrezioni(inserito: nextText)
            }
            return
        }

        // Desync guard: only delete when the text before the caret still
        // ends with what we inserted. If it doesn't, deleting would eat the
        // user's own characters — stop live insertion for this session.
        guard fieldStillMatchesInsertedText() else {
            liveInsertAborted = true
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
                mostraMessaggioBreve(testoNonScritto)
            }
            return
        }

        insertDictatedText(nextText, isFinal: snapshot.isFinal, sessionID: snapshot.sessionID)
    }

    /// L'unico punto in cui il testo dettato entra nel campo: a pezzi mentre arriva, e per
    /// l'ultima volta con `isFinal`. Il controllo delle correzioni si aggancia qui.
    /// Cosa c'e' nel campo per una sessione: lo legge l'istanza che iOS crea quando la tastiera ricompare.
    private static var scritto: (sessione: UUID, testo: String)? {
        get {
            guard let d = try? SharedContainer.userDefaults(),
                  let sessione = d.string(forKey: sessioneToccataKey).flatMap(UUID.init) else { return nil }
            return (sessione, d.string(forKey: testoScrittoKey) ?? "")
        }
        set {
            let d = try? SharedContainer.userDefaults()
            d?.set(newValue?.sessione.uuidString, forKey: sessioneToccataKey)
            d?.set(newValue?.testo, forKey: testoScrittoKey)
        }
    }

    private func insertDictatedText(_ text: String, isFinal: Bool, sessionID: UUID) {
        // Il primo pezzo di una dettatura non si attacca alla parola prima («okCiao»).
        if lastInsertedText.isEmpty, let prima = textDocumentProxy.documentContextBeforeInput?.last, !prima.isWhitespace {
            textDocumentProxy.insertText(" ")
        }
        Self.scritto = (sessionID, text)
        applyIncrementalDiff(from: lastInsertedText, to: text)
        lastInsertedText = text
        if isFinal {
            completedSessionID = sessionID
            osservaCorrezioni(inserito: text)
        }
        aggiornaMaiuscole()
    }

    /// Dopo una dettatura, una parola corretta a mano diventa da sola una memoria: l'app la porta
    /// all'archivio e il Mac la scrive in memorie.jsonl. Il testo del campo resta in memoria e
    /// non va mai su disco: ne esce al piu' la coppia.
    private func osservaCorrezioni(inserito: String) {
        osservazione?.cancel()
        let documento = textDocumentProxy.documentIdentifier
        osservazione = Task { [weak self] in
            var salvate = Set<Correzioni.Coppia>()
            var proposta = Correzioni.Proposta(note: salvate)
            for _ in 0..<osservaLetture {
                do { try await Task.sleep(for: osservaOgni) } catch { return }
                guard let self, self.textDocumentProxy.isSecureTextEntry != true else { return }
                let campo = (self.textDocumentProxy.documentContextBeforeInput ?? "")
                    + (self.textDocumentProxy.documentContextAfterInput ?? "")
                // Campo vuoto (il messaggio e' partito) o un altro campo: da qui in poi e' un altro testo, e
                // un messaggio simile scritto dopo non e' una correzione.
                guard !campo.isEmpty, self.textDocumentProxy.documentIdentifier == documento else { return }
                guard let coppia = proposta.leggi(Correzioni.coppie(prima: inserito, dopo: campo)) else { continue }
                // La voce del diario della dettatura: e' l'ultima trascrizione salvata, se e' questa.
                let ultima = TranscriptStore.latest()
                let dettatura = ultima?.text == inserito ? ultima?.id : nil
                let voce = VoceDiario(correzione: coppia, call: "dettatura:\((dettatura ?? UUID()).uuidString)")
                try? Coda.correzioni.accoda(voce, nome: voce.id.uuidString)
                salvate.insert(coppia)
                proposta = Correzioni.Proposta(note: salvate)
                self.mostraMessaggioBreve("✓ Imparato: \(coppia.da) → \(coppia.a)", per: durataImparato)
                // La vibrazione si sente anche guardando il testo e non la tastiera.
                if self.hasFullAccess { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            }
        }
    }

    /// True when the host field's context before the caret is consistent
    /// with `lastInsertedText`. The proxy context window is truncated (a few
    /// hundred chars), so when it's shorter we verify the visible tail;
    /// conservative failures abort live insertion rather than risk deleting
    /// user text.
    private func fieldStillMatchesInsertedText() -> Bool {
        guard !lastInsertedText.isEmpty else { return true }
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        guard !context.isEmpty else { return false }
        if context.count >= lastInsertedText.count {
            return context.hasSuffix(lastInsertedText)
        }
        return lastInsertedText.hasSuffix(context)
    }

    /// Replaces only the unstable tail instead of delete-all/reinsert: the
    /// committed prefix never flickers and long dictations stay smooth.
    private func applyIncrementalDiff(from old: String, to new: String) {
        let oldChars = Array(old)
        let newChars = Array(new)

        var commonPrefix = 0
        let limit = min(oldChars.count, newChars.count)
        while commonPrefix < limit, oldChars[commonPrefix] == newChars[commonPrefix] {
            commonPrefix += 1
        }

        for _ in 0..<(oldChars.count - commonPrefix) {
            textDocumentProxy.deleteBackward()
        }

        if commonPrefix < newChars.count {
            textDocumentProxy.insertText(String(newChars[commonPrefix...]))
        }
    }
}
