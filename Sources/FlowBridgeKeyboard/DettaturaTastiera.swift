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
    private static let durataMassima: Duration = .seconds(10 * 60)
    /// Se la pagina non conferma lo stop, la dettatura si chiude lo stesso.
    private static let attesaFermo: Duration = .seconds(1)
    private static let fineEntro: TimeInterval = 10
    private static let campioniAlSecondo = 16_000.0
    private static let testoRete = "l'audio resta in FlowBridge › Impostazioni"
    private static let ultimaSessioneKey = "tastieraUltimaDettatura"

    /// Se iOS sospende la tastiera mentre una sua dettatura si chiude, l'istantanea resta «in
    /// registrazione» e nessuno la chiude: la nuvoletta resterebbe blu e il tocco andrebbe all'app.
    /// La chiude la prossima tastiera, con un finale vuoto (il testo, se c'e', e' in cronologia).
    static func chiudiRimasta() {
        guard let ultima = LiveTranscriptStore.latest(), ultima.isRecording, !ultima.isFinal,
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
    /// I lavori sul file di sicurezza, uno dopo l'altro e nell'ordine dell'audio.
    private var codifica: Task<Void, Never>?
    private var scadenza: Task<Void, Never>?
    private var aperto = false
    private var fermando = false
    private var conclusa = false
    private let ripiego: () -> Void
    private let fine: () -> Void

    /// nil senza la chiave della dettatura: allora detta l'app.
    /// - Parameters:
    ///   - ripiego: il microfono non si apre nella tastiera; si passa all'app.
    ///   - fine: la dettatura e' chiusa, il testo o l'errore sono gia' scritti.
    init?(in contenitore: UIView, ripiego: @escaping () -> Void, fine: @escaping () -> Void) {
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
        } else {
            codificatore = nil
            sicurezza = nil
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
        try? istantanee.write(LiveTranscriptSnapshot(
            sessionID: sessione, sequence: 1, text: "", previewText: "", isRecording: true, isFinal: false))
        (try? SharedContainer.userDefaults())?.set(sessione.uuidString, forKey: Self.ultimaSessioneKey)
        if let sicurezza { inCoda { try? await sicurezza.begin(sessionID: sessione) } }

        impostazioni.userContentController.add(self, name: PaginaMicrofono.canale)
        vista.uiDelegate = self
        contenitore.addSubview(vista)
        // Il microfono si da' solo alle pagine sicure: l'indirizzo non viene mai contattato.
        vista.loadHTMLString(PaginaMicrofono.html, baseURL: URL(string: "https://localhost"))
        scadenza = Task { [weak self] in
            try? await Task.sleep(for: Self.attesaMicrofono)
            guard !Task.isCancelled, let self, !self.aperto else { return }
            self.rinuncia()
        }
    }

    /// Il tocco che chiude, o il dito che lascia la nuvoletta tenuta premuta.
    func ferma() {
        guard !fermando else { return }
        fermando = true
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
            aperto = true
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
            rinuncia()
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

    /// Il microfono non si e' aperto nella tastiera: niente audio, niente testo. Se il dito e' ancora
    /// sul tasto, o la dettatura e' accesa, la fa l'app.
    private func rinuncia() {
        guard !conclusa else { return }
        conclusa = true
        streaming.annulla()
        chiudiPagina()
        if let sicurezza { inCoda { await sicurezza.completeAndRemove() } }
        istantanee.writeFinal(sessionID: sessione, text: "")
        fine()
        if !fermando { ripiego() }
    }

    private func concludi() {
        guard !conclusa else { return }
        conclusa = true
        scadenza?.cancel()
        Task {
            let esito = await streaming.concludi(entro: Self.fineEntro)
            chiudiPagina()
            let testo = (try? esito.get()).map(DictationTextNormalizer.normalize) ?? ""
            if case .failure(let errore) = esito {
                if let codificatore, let sicurezza {
                    inCoda {
                        try? await sicurezza.append(await codificatore.encode([], endOfStream: true))
                        await sicurezza.closeKeepingFile()
                    }
                }
                istantanee.writeError(sessionID: sessione, sequence: Int.max,
                                      message: "Dettatura non riuscita (\(errore)): \(Self.testoRete)")
            } else {
                if let sicurezza { inCoda { await sicurezza.completeAndRemove() } }
                if testo.isEmpty {
                    istantanee.writeError(sessionID: sessione, sequence: Int.max, message: "Nessuna parola sentita")
                } else {
                    // Prima la cronologia, poi il testo al campo: l'osservazione delle correzioni la cerca.
                    let record = TranscriptRecord(
                        text: testo, language: Locale.current.language.languageCode?.identifier ?? "und",
                        audioDuration: Date().timeIntervalSince(inizio), source: .microphone)
                    try? TranscriptStore().save(record)
                    try? await TranscriptHistoryStore().add(record)
                    istantanee.writeFinal(sessionID: sessione, text: testo)
                }
            }
            await codifica?.value
            fine()
        }
    }

    /// Toglie la pagina: il microfono si spegne e la pagina smette di trattenere questa dettatura.
    private func chiudiPagina() {
        vista.configuration.userContentController.removeScriptMessageHandler(forName: PaginaMicrofono.canale)
        vista.removeFromSuperview()
    }
}
