// Solo sulle piattaforme Apple: la CI compila il pacchetto condiviso anche su Linux, senza AVFoundation.
#if canImport(AVFoundation)
@preconcurrency import AVFoundation
import Foundation

/// Una dettatura con AssemblyAI in streaming, host UE: l'audio parte mentre si
/// parla, al rilascio si chiude la sessione e si prende il testo.
/// La usano l'app (tasto Azione) e la tastiera. Nata come copia di `DettaturaCloud/Streaming.swift`
/// di FlowBridge per Mac; qui ha in piu' il testo mentre si parla e il contesto, che la' non ci sono.
// scorciatoia: la chiave sta nel Keychain del telefono; con lo stack AWS diventa
// un gettone temporaneo chiesto al server, come vuole decision-37.
///
/// Il protocollo e' quello della documentazione «Message Sequence» di
/// AssemblyAI: `Begin`, audio binario, `Turn`, poi `Terminate` → `Termination`.
public final class Streaming: @unchecked Sendable {

    public static let host = "streaming.eu.assemblyai.com"
    static let modello = "assemblyai-stt-3-7-realtime-agent"
    /// Oltre 100 termini il server rifiuta la sessione; oltre 50 caratteri ignora il termine.
    public static let maxTermini = 100
    public static let maxCaratteriTermine = 50
    /// Il formato dei motori Apple della dettatura (16 kHz, Int16, mono): lo
    /// stesso audio va ai due, senza conversione.
    static let campioniAlSecondo = 16_000
    public static let byteAlSecondo = 2 * campioniAlSecondo
    /// Ogni pacchetto deve stare fra 20 e 1000 ms (errore 3007): si spedisce a 50 ms.
    public static let bytePacchetto = 1_600
    public static let byteMinimi = 640
    /// Una sessione rimasta aperta si paga fino a 3 ore: cosi' la chiude il server.
    static let secondiInattivita = 30
    /// Il server chiude da se' un turno dopo questo silenzio, o a 60 s di turno.
    static let silenzioMassimoMs = 60_000
    /// Sotto questa durata nessun turno si e' chiuso da se': il primo finale dopo
    /// la chiusura e' tutto il testo, e non si aspetta `Termination` (0,8 s in piu').
    static let secondiSenzaTurniChiusi = 55.0

    public enum Errore: Error, CustomStringConvertible, Equatable {
        case rete(String), server(String), scaduto, annullata
        public var description: String {
            switch self {
            case .rete(let m): "rete: \(m)"
            case .server(let m): "AssemblyAI: \(m)"
            case .scaduto: "AssemblyAI non ha risposto in tempo"
            case .annullata: "annullata"
            }
        }
    }

    private let richiesta: URLRequest
    private let serrata = NSLock()
    private var compito: URLSessionWebSocketTask?
    private var iniziata = false
    private var annullata = false
    /// I messaggi prima di `Begin`, nell'ordine: audio, e poi la chiusura.
    private var inAttesa: [URLSessionWebSocketTask.Message] = []
    private var pacchetti = Pacchetti()
    private var byteInviati = 0
    private var chiusa = false
    /// L'ultimo testo non vuoto di ogni turno. Su audio debole il server a volte chiude il turno
    /// con un testo vuoto dopo averlo scritto: le parole gia' arrivate restano.
    private var testi: [Int: String] = [:]
    private var esito: Result<String, Errore>?
    private var attesa: CheckedContinuation<Result<String, Errore>, Never>?
    private var parziali = 0
    #if DEBUG
    private var picco = 0
    /// Per l'autoprova: se l'audio parte, se il microfono sente (picco su 32768) e se il motore risponde.
    public var diagnosi: String {
        serrata.withLock { "\(byteInviati) byte, picco \(picco), sessione aperta \(iniziata), parziali \(parziali)" }
    }
    #endif
    /// Il testo mentre si parla, da impostare prima di `apri()`: ogni chiamata porta tutto il
    /// testo fin li' e il suo numero d'ordine. Arriva col lucchetto tenuto, cosi' dopo il
    /// rilascio o un errore non ne parte piu' nessuna.
    public var alParziale: (@Sendable (_ testo: String, _ numero: Int) -> Void)?

    /// - Parameter contesto: testo libero oltre i termini, al piu' `Contesto.maxCaratteri`.
    public init(chiave: String, termini: [String], contesto: String = "") {
        var r = URLRequest(url: Self.indirizzo(termini: Self.termini(termini), contesto: contesto))
        r.setValue(chiave, forHTTPHeaderField: "Authorization")
        richiesta = r
    }

    deinit { compito?.cancel(with: .normalClosure, reason: nil) }

    /// Una dettatura col vocabolario e le riunioni di oggi, letti dalla cartella condivisa: i primi
    /// 100 vanno come termini, gli altri nel contesto.
    public static func perDettatura(chiave: String) -> Streaming {
        let condivise = try? SharedContainer.userDefaults()
        let parole = condivise?.stringArray(forKey: FlowBridgeConstants.paroleKey) ?? []
        let termini = Set(termini(parole))
        let contesto = Contesto.prompt(
            riunioni: condivise?.stringArray(forKey: FlowBridgeConstants.contestoKey) ?? [],
            parole: parole.filter { !termini.contains($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        return Streaming(chiave: chiave, termini: parole, contesto: contesto)
    }

    /// Il testo mentre si parla va nelle istantanee condivise, da cui lo prendono la tastiera e
    /// l'isola; niente se in Impostazioni e' spento. Da chiamare prima di `apri()`.
    public func scriviParziali(in istantanee: LiveTranscriptStore, sessione: UUID) {
        guard (try? SharedContainer.userDefaults())?.object(forKey: FlowBridgeConstants.testoMentreParliKey) as? Bool ?? true
        else { return }
        alParziale = { testo, numero in
            let testo = DictationTextNormalizer.parziale(testo)
            guard !testo.isEmpty else { return }
            try? istantanee.write(LiveTranscriptSnapshot(
                sessionID: sessione, sequence: numero + 1, text: testo,
                previewText: "", isRecording: true, isFinal: false))
        }
    }

    /// Apre la sessione senza aspettarla: la stretta di mano si fa mentre si parla.
    public func apri() {
        let t = URLSession.shared.webSocketTask(with: richiesta)
        guard serrata.withLock({ () -> Bool in
            guard !annullata, esito == nil, compito == nil else { return false }
            compito = t
            return true
        }) else { return }
        t.resume()
        ricevi(t)
    }

    /// Byte PCM 16 bit, 16 kHz, mono.
    public func accoda(pcm dati: Data) {
        serrata.withLock {
            byteInviati += dati.count
            #if DEBUG
            picco = dati.withUnsafeBytes { $0.bindMemory(to: Int16.self).reduce(picco) { max($0, Int($1.magnitude)) } }
            #endif
            for p in pacchetti.metti(dati) { manda(.data(p)) }
        }
    }

    /// Fine dell'audio: chiude la sessione e aspetta il testo, al piu' `limite` secondi.
    public func concludi(entro limite: TimeInterval) async -> Result<String, Errore> {
        serrata.withLock {
            if let resto = pacchetti.resto() { manda(.data(resto)) }
            chiusa = true
            // ForceEndpoint: un finale subito per il turno aperto; Terminate chiude la sessione.
            manda(.string(#"{"type":"ForceEndpoint"}"#))
            manda(.string(#"{"type":"Terminate"}"#))
        }

        let orologio = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(limite * 1e9))
            self?.finisci(.failure(.scaduto))
        }
        defer { orologio.cancel() }
        return await withCheckedContinuation { c in
            let pronto = serrata.withLock { () -> Result<String, Errore>? in
                if esito == nil { attesa = c }
                return esito
            }
            if let pronto { c.resume(returning: pronto) }
        }
    }

    /// Butta la sessione: niente testo, e la connessione si chiude subito.
    public func annulla() {
        serrata.withLock { annullata = true }
        finisci(.failure(.annullata))
    }

    // MARK: - Dentro

    /// Da chiamare col lucchetto tenuto: tiene l'ordine fra i blocchi in coda
    /// prima di `Begin` e quelli dopo. `send` mette in fila e torna subito.
    private func manda(_ m: URLSessionWebSocketTask.Message) {
        guard esito == nil else { return }
        guard iniziata, let compito else { inAttesa.append(m); return }
        // Un errore di invio torna anche dalla ricezione, con il codice del server.
        compito.send(m) { _ in }
    }

    private func ricevi(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .failure(let e):
                let motivo = t.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                let codice = t.closeCode == .invalid ? "" : " (\(t.closeCode.rawValue))"
                finisci(.failure(motivo.map { .server($0 + codice) } ?? .rete(e.localizedDescription)))
            case .success(let m):
                let testo: String? = switch m {
                case .string(let s): s
                case .data(let d): String(data: d, encoding: .utf8)
                @unknown default: nil
                }
                gestisci(Evento.leggi(testo ?? ""))
                if serrata.withLock({ esito == nil }) { ricevi(t) }
            }
        }
    }

    private func gestisci(_ e: Evento) {
        switch e {
        case .inizio:
            serrata.withLock {
                iniziata = true
                let arretrati = inAttesa
                inAttesa = []
                for m in arretrati { manda(m) }
            }
        case .turno(let ordine, let testo, let finale):
            let basta = serrata.withLock { () -> String? in
                if !testo.isEmpty { testi[ordine] = testo }
                if !chiusa, esito == nil, let alParziale {
                    parziali += 1
                    alParziale(Self.unisci(testi), parziali)
                }
                return finale && Self.bastaIlFinale(chiusa: chiusa, byteInviati: byteInviati) ? Self.unisci(testi) : nil
            }
            if let basta { finisci(.success(basta)) }
        case .fine:
            // Chiusa dal server prima del rilascio: il testo dopo non c'e', scrive il locale.
            let (fatta, testo) = serrata.withLock { (chiusa, Self.unisci(testi)) }
            finisci(fatta ? .success(testo) : .failure(.server("sessione chiusa prima del rilascio")))
        case .errore(let m):
            finisci(.failure(.server(m)))
        case .altro:
            break
        }
    }

    /// Il primo esito vince; la connessione si chiude sempre, perche' si paga finche' e' aperta.
    private func finisci(_ r: Result<String, Errore>) {
        let (c, t) = serrata.withLock { () -> (CheckedContinuation<Result<String, Errore>, Never>?, URLSessionWebSocketTask?) in
            guard esito == nil else { return (nil, nil) }
            esito = r
            defer { attesa = nil }
            return (attesa, compito)
        }
        t?.cancel(with: .normalClosure, reason: nil)
        c?.resume(returning: r)
    }

    // MARK: - La logica pura, provata da ProveMotore

    public static func indirizzo(termini: [String], contesto: String = "") -> URL {
        var c = URLComponents()
        c.scheme = "wss"
        c.host = host
        c.path = "/v3/ws"
        c.queryItems = [
            URLQueryItem(name: "speech_model", value: modello),
            URLQueryItem(name: "sample_rate", value: String(campioniAlSecondo)),
            URLQueryItem(name: "encoding", value: "pcm_s16le"),
            // Il turno lo chiude il rilascio del tasto, non una pausa.
            URLQueryItem(name: "mode", value: "manual"),
            URLQueryItem(name: "max_turn_silence", value: String(silenzioMassimoMs)),
            URLQueryItem(name: "language_codes", value: json(["it", "en"])),
            URLQueryItem(name: "inactivity_timeout", value: String(secondiInattivita)),
        ] + (termini.isEmpty ? [] : [URLQueryItem(name: "keyterms_prompt", value: json(termini))])
          + (contesto.isEmpty ? [] : [URLQueryItem(name: "prompt", value: contesto)])
        // `URLComponents` lascia il «+», che nella query molti server leggono come spazio.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    static func json(_ a: [String]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: a)) ?? Data("[]".utf8), as: UTF8.self)
    }

    /// I termini nei limiti dell'API, nell'ordine dato (prima i canonici), senza doppioni.
    public static func termini(_ tutti: [String]) -> [String] {
        var visti = Set<String>()
        return Array(tutti.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= maxCaratteriTermine && visti.insert($0.lowercased()).inserted }
            .prefix(maxTermini))
    }

    /// I byte da spedire, o nil se il blocco non e' nel formato dichiarato al server.
    public static func pcm16(_ b: AVAudioPCMBuffer) -> Data? {
        let f = b.format
        guard f.commonFormat == .pcmFormatInt16, f.channelCount == 1,
              f.sampleRate == Double(campioniAlSecondo), let canale = b.int16ChannelData?[0]
        else { return nil }
        return Data(bytes: canale, count: Int(b.frameLength) * MemoryLayout<Int16>.size)
    }

    /// Dopo la chiusura, e sotto il minuto, il primo finale e' tutto il testo.
    public static func bastaIlFinale(chiusa: Bool, byteInviati: Int) -> Bool {
        chiusa && Double(byteInviati) / Double(byteAlSecondo) < secondiSenzaTurniChiusi
    }

    public static func unisci(_ testi: [Int: String]) -> String {
        testi.sorted { $0.key < $1.key }.map(\.value)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ")
    }
}

/// L'audio a pacchetti da 50 ms; l'ultimo allungato col silenzio fino a 20 ms.
public struct Pacchetti {
    private var accumulo = Data()

    public init() {}

    public mutating func metti(_ d: Data) -> [Data] {
        accumulo.append(d)
        var pronti: [Data] = []
        while accumulo.count >= Streaming.bytePacchetto {
            pronti.append(Data(accumulo.prefix(Streaming.bytePacchetto)))
            accumulo.removeFirst(Streaming.bytePacchetto)
        }
        return pronti
    }

    public mutating func resto() -> Data? {
        guard !accumulo.isEmpty else { return nil }
        defer { accumulo = Data() }
        return accumulo + Data(count: max(0, Streaming.byteMinimi - accumulo.count))
    }
}

/// I messaggi del server che servono alla dettatura.
public enum Evento: Equatable {
    case inizio
    case turno(ordine: Int, testo: String, finale: Bool)
    case fine
    case errore(String)
    case altro

    public static func leggi(_ s: String) -> Evento {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
        else { return .altro }
        switch o["type"] as? String {
        case "Begin": return .inizio
        case "Turn":
            return .turno(ordine: o["turn_order"] as? Int ?? 0, testo: o["transcript"] as? String ?? "",
                          finale: o["end_of_turn"] as? Bool ?? false)
        case "Termination": return .fine
        case "Error": return .errore("\(o["error_code"] ?? "?") \(o["error"] ?? "")")
        default: return .altro
        }
    }
}
#endif
