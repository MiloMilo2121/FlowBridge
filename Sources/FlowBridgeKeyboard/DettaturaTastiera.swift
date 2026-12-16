import FlowBridgeShared
import UIKit
import WebKit

/// Una dettatura fatta dalla tastiera, senza l'app: il microfono lo apre una pagina invisibile
/// (`PaginaMicrofono`), l'audio va ad AssemblyAI, e il testo arriva al campo per la stessa strada
/// di quello dell'app, le istantanee di `LiveTranscriptStore`. Il microfono resta acceso solo
/// mentre si parla. Se la rete cade l'audio resta nei recuperi, in Impostazioni dell'app.
@MainActor
final class DettaturaTastiera: NSObject, WKUIDelegate, WKScriptMessageHandler {
    /// Oltre, il microfono non si e' aperto: ci pensa l'app.
    private static let attesaMicrofono: Duration = .seconds(4)
    /// Una dettatura dimenticata accesa si chiude da sola.
    private static let durataMassima: Duration = .seconds(FlowBridgeConstants.dettaturaTastieraMassimaSecondi)
    /// Se la pagina non conferma lo stop, la dettatura si chiude lo stesso.
    private static let attesaFermo: Duration = .seconds(1)
    private static let fineEntro: TimeInterval = 10
    private static let campioniAlSecondo = 16_000.0
    private static let testoRete = "l'audio resta in FlowBridge › Impostazioni"
    private static let ultimaSessioneKey = FlowBridgeConstants.ultimaDettaturaTastieraKey
    /// Le dettature ancora vive in questo processo: una sessione che sta finendo non e' «rimasta».
    private static var vive = Set<UUID>()

    /// Se iOS sospende la tastiera mentre una sua dettatura si chiude, l'istantanea resta «in
    /// registrazione» e nessuno la chiude: la nuvoletta resterebbe blu e il tocco andrebbe all'app.
    /// La chiude la prossima tastiera, con un finale vuoto (il testo, se c'e', e' in cronologia).
    static func chiudiRimasta() {
        guard let ultima = LiveTranscriptStore.latest(), ultima.isRecording, !ultima.isFinal,
              !vive.contains(ultima.sessionID),
              (try? SharedContainer.userDefaults())?.string(forKey: ultimaSessioneKey) == ultima.sessionID.uuidString
        else { return }
        (try? LiveTranscriptStore())?.writeFinal(sessionID: ultima.sessionID, text: "")
    }

    private let sessione = UUID()
    private let inizio = Date()
    private let vista: WKWebView
    private let streaming: Streaming
    private let istantanee: LiveTranscriptStore
    private let codificatore: AACEncoder?
    private let sicurezza: AudioSafetyBuffer?
    private let cartellaSicurezza: URL?
    /// I lavori sul file di sicurezza, uno dopo l'altro e nell'ordine dell'audio.
    private var codifica: Task<Void, Never>?
    private var scadenza: Task<Void, Never>?
    private var aperto = false
    private var fermando = false
    private var conclusa = false
    private let ripiego: () -> Void
    private let fine: (String?) -> Void

    /// nil senza la chiave della dettatura: allora detta l'app.
    /// - Parameters:
    ///   - ripiego: il microfono non si apre nella tastiera; si passa all'app.
    ///   - fine: la dettatura e' chiusa, il testo o l'errore sono gia' scritti; il messaggio, se c'e',
    ///     va mostrato a chi detta.
    init?(in contenitore: UIView, ripiego: @escaping () -> Void, fine: @escaping (String?) -> Void) {
        guard let chiave = KeychainStore.load(.dictation), let istantanee = try? LiveTranscriptStore() else {
            return nil
        }
        self.istantanee = istantanee
        self.ripiego = ripiego
        self.fine = fine
        streaming = Streaming.perDettatura(chiave: chiave)
        if let cartella = try? AudioSafetyBuffer.defaultDirectory(),
           let codificatore = try? AACEncoder(sampleRate: Self.campioniAlSecondo) {
            self.codificatore = codificatore
            sicurezza = AudioSafetyBuffer(directory: cartella)
            cartellaSicurezza = cartella
        } else {
            codificatore = nil
            sicurezza = nil
            cartellaSicurezza = nil
        }
        let impostazioni = WKWebViewConfiguration()
        impostazioni.allowsInlineMediaPlayback = true
        impostazioni.mediaTypesRequiringUserActionForPlayback = []
        vista = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: impostazioni)
        super.init()

        let sessione = sessione
        streaming.scriviParziali(in: istantanee, sessione: sessione)
        // La stretta di mano col motore si fa mentre la pagina apre il microfono.
        streaming.apri()
        Self.vive.insert(sessione)
        if let sicurezza { inCoda { try? await sicurezza.begin(sessionID: sessione) } }

        impostazioni.userContentController.add(self, name: PaginaMicrofono.canale)
        vista.uiDelegate = self
        contenitore.addSubview(vista)
        // Il microfono si da' solo alle pagine sicure: l'indirizzo non viene mai contattato.
        vista.loadHTMLString(PaginaMicrofono.html, baseURL: URL(string: "https://localhost"))
        scadenza = Task { [weak self] in
            try? await Task.sleep(for: Self.attesaMicrofono)
            guard !Task.isCancelled, let self, !self.aperto else { return }
            self.rinuncia(motivo: "la pagina non ha risposto")
        }
    }

    /// Il tocco che chiude, o il dito che lascia la nuvoletta tenuta premuta.
    func ferma() {
        guard !fermando else { return }
        fermando = true
        (try? SharedContainer.userDefaults())?.set(sessione.uuidString, forKey: FlowBridgeConstants.tastieraFermataKey)
        if aperto { chiediFine() }
    }

    // MARK: - La pagina

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        // Senza questo metodo WebKit mostra un suo avviso, e in una tastiera l'avviso fa cadere il processo.
        .grant
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let corpo = message.body as? [String: Any], let tipo = corpo["tipo"] as? String else { return }
        switch tipo {
        case "pcm":
            guard let dati = (corpo["dati"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return }
            streaming.accoda(pcm: dati)
            guard let codificatore, let sicurezza else { return }
            let campioni = dati.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32_768 } }
            inCoda { try? await sicurezza.append(await codificatore.encode(campioni)) }
        case "pronto":
            // Solo ora la nuvoletta si accende: prima il microfono non sente, e le parole andrebbero perse.
            aperto = true
            try? istantanee.write(LiveTranscriptSnapshot(
                sessionID: sessione, sequence: 1, text: "", previewText: "", isRecording: true, isFinal: false))
            (try? SharedContainer.userDefaults())?.set(sessione.uuidString, forKey: Self.ultimaSessioneKey)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            scadenza?.cancel()
            scadenza = Task { [weak self] in
                try? await Task.sleep(for: Self.durataMassima)
                guard !Task.isCancelled else { return }
                self?.ferma()
            }
            if fermando { chiediFine() }
        case "fermo":
            concludi()
        case "errore":
            rinuncia(motivo: corpo["testo"] as? String ?? "errore della pagina")
        default:
            break
        }
    }

    // MARK: - Dentro

    private func inCoda(_ lavoro: @escaping @Sendable () async -> Void) {
        let prima = codifica
        codifica = Task { await prima?.value; await lavoro() }
    }

    private func chiediFine() {
        vista.evaluateJavaScript("ferma()")
        Task { [weak self] in
            try? await Task.sleep(for: Self.attesaFermo)
            self?.concludi()
        }
    }

    /// Il microfono non si e' aperto nella tastiera: niente audio, niente testo, e nessuna istantanea da
    /// chiudere (la prima si scrive a microfono aperto). Se la dettatura e' ancora voluta la fa l'app;
    /// se chi detta ha gia' lasciato il tasto, almeno sa perche' non e' successo niente.
    private func rinuncia(motivo: String) {
        guard !conclusa else { return }
        conclusa = true
        streaming.annulla()
        chiudiPagina()
        if let sicurezza { inCoda { await sicurezza.completeAndRemove() } }
        Self.vive.remove(sessione)
        if fermando {
            fine("Il microfono non si è aperto: \(motivo)")
        } else {
            fine(nil)
            ripiego()
        }
    }

    /// Un'altra dettatura (dell'app, o della tastiera ricreata) ha preso il posto di questa nelle
    /// istantanee: i suoi messaggi non vanno sovrascritti con la fine di questa.
    private var mia: Bool { istantanee.latest()?.sessionID == sessione }

    private func concludi() {
        guard !conclusa else { return }
        conclusa = true
        scadenza?.cancel()
        Task {
            let esito = await streaming.concludi(entro: Self.fineEntro)
            chiudiPagina()
            let testo = (try? esito.get()).map(DictationTextNormalizer.normalize) ?? ""
            if case .failure(let errore) = esito {
                if let codificatore, let sicurezza, let cartellaSicurezza {
                    let durata = Date().timeIntervalSince(inizio)
                    let file = AudioSafetyBuffer.fileURL(for: sessione, in: cartellaSicurezza)
                    inCoda {
                        try? await sicurezza.append(await codificatore.encode([], endOfStream: true))
                        await sicurezza.closeKeepingFile()
                        // Subito nella lista di Impostazioni, come dice il messaggio.
                        AudioSafetyBuffer.park(.init(url: file, duration: durata))
                    }
                }
                if mia {
                    istantanee.writeError(sessionID: sessione, sequence: Int.max,
                                          message: "Dettatura non riuscita (\(errore))" + (sicurezza == nil ? "" : ": \(Self.testoRete)"))
                }
            } else if testo.isEmpty {
                // Niente parole: niente da tenere.
                if let sicurezza { inCoda { await sicurezza.completeAndRemove() } }
                if mia { istantanee.writeError(sessionID: sessione, sequence: Int.max, message: "Nessuna parola sentita") }
            } else {
                // Prima l'ultima trascrizione, poi il testo al campo: l'osservazione delle correzioni la
                // cerca li'. La cronologia la aggiorna l'app, dalla coda.
                let record = TranscriptRecord(
                    text: testo, language: Locale.current.language.languageCode?.identifier ?? "und",
                    audioDuration: Date().timeIntervalSince(inizio), source: .microphone)
                try? TranscriptStore().save(record)
                let inSalvo = (try? Coda.dettature.accoda(record, nome: record.id.uuidString)) != nil
                // L'audio si toglie solo con il testo in salvo; se no resta in Impostazioni.
                if let sicurezza {
                    inCoda { inSalvo ? await sicurezza.completeAndRemove() : await sicurezza.closeKeepingFile() }
                }
                if mia { istantanee.writeFinal(sessionID: sessione, text: testo) }
            }
            await codifica?.value
            Self.vive.remove(sessione)
            fine(nil)
        }
    }

    /// Toglie la pagina: il microfono si spegne e la pagina smette di trattenere questa dettatura.
    private func chiudiPagina() {
        vista.configuration.userContentController.removeScriptMessageHandler(forName: PaginaMicrofono.canale)
        vista.removeFromSuperview()
    }
}
