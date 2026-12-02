import CryptoKit
import FlowBridgeShared
import Foundation

/// L'archivio condiviso con il Mac (server/archivio.py): il telefono carica l'audio delle riunioni,
/// che la pipeline del Mac trascrive; manda le sue dettature; scarica i testi del Mac.
/// Indirizzo e gettone stanno nel portachiavi: il repo e' pubblico.
actor Archivio {
    typealias Accesso = (base: URL, gettone: String)

    struct InAttesa: Identifiable, Sendable {
        let impronta: String
        let inizio: Date
        let durata: TimeInterval
        /// Caricata: aspetta il testo dal Mac. Altrimenti e' ancora solo sul telefono.
        let caricata: Bool
        var id: String { impronta }
    }

    private static let cartellaNome = "RiunioniInAttesa"
    private static let cursoreKey = "archivioCursore"
    private static let inviateKey = "archivioInviate"
    /// Le parole del vocabolario dal Mac: le legge la dettatura come keyterms.
    static let paroleKey = "archivioParole"
    private static let pezzo = 1 << 20
    private let session = URLSession(configuration: .ephemeral)
    private var inCorso = false

    static var configurato: Bool { accesso != nil }

    private static var accesso: Accesso? {
        guard let indirizzo = KeychainStore.load(.archivioIndirizzo), let base = URL(string: indirizzo),
              let gettone = KeychainStore.load(.archivio) else { return nil }
        return (base, gettone)
    }

    static func cartella() throws -> URL {
        let url = try SharedContainer.containerURL().appendingPathComponent(cartellaNome, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Riunioni da caricare

    /// Porta la registrazione fuori dalla cartella dei recuperi (che al prossimo avvio la manderebbe
    /// a Scribe) e le scrive accanto il sidecar della pipeline. Il nome e' lo sha256 dell'audio.
    static func accoda(_ file: URL, inizio: Date, durata: TimeInterval) throws {
        let sha = try impronta(file)
        let dir = try cartella()
        let audio = dir.appendingPathComponent("\(sha).aac")
        if FileManager.default.fileExists(atPath: audio.path) {
            try FileManager.default.removeItem(at: file)
        } else {
            try FileManager.default.moveItem(at: file, to: audio)
        }
        let versione = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        // Lo stesso sidecar di prove/dati/sidecar_iphone.json in trascrittore-auto.
        let sidecar: [String: Any] = [
            "source": "iphone", "layout": "mono_mic", "channels": ["1": "mic"],
            "system_audio_present": false, "duration_seconds": durata,
            "started_at": ISO8601DateFormatter().string(from: inizio), "recorder_version": versione,
            "trial_mode": false, "crosstalk": NSNull(), "warnings": [], "marcatori": [],
            "dispositivo": "iphone", "partecipanti": [],
        ]
        let dati = try JSONSerialization.data(withJSONObject: sidecar, options: [.sortedKeys])
        try dati.write(to: dir.appendingPathComponent("\(sha).rec.json"), options: .atomic)
    }

    static func inAttesa() -> [InAttesa] {
        guard let dir = try? cartella(),
              let nomi = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return nomi.filter { $0.hasSuffix(".rec.json") }.compactMap { nome in
            let sha = String(nome.dropLast(".rec.json".count))
            guard let dati = try? Data(contentsOf: dir.appendingPathComponent(nome)),
                  let campi = try? JSONSerialization.jsonObject(with: dati) as? [String: Any],
                  let inizio = (campi["started_at"] as? String).flatMap(ISO8601DateFormatter().date(from:))
            else { return nil }
            let segno = dir.appendingPathComponent("\(sha).caricata")
            let caricata = FileManager.default.fileExists(atPath: segno.path)
            return InAttesa(impronta: sha, inizio: inizio,
                            durata: campi["duration_seconds"] as? Double ?? 0, caricata: caricata)
        }
        .sorted { $0.inizio > $1.inizio }
    }

    static func impronta(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let dati = try handle.read(upToCount: pezzo), !dati.isEmpty { sha.update(data: dati) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Sincronizzazione

    /// Un giro completo; true se la cronologia e' cambiata. Ogni pezzo che fallisce (rete, server
    /// addormentato) si riprova al giro dopo: niente si cancella prima che il server l'abbia.
    func sincronizza(storia: TranscriptHistoryStore) async -> Bool {
        guard !inCorso, let accesso = Self.accesso else { return false }
        inCorso = true
        defer { inCorso = false }
        await caricaRiunioni(accesso)
        await inviaRegistrazioni(storia, accesso)
        await inviaCorrezioni(accesso)
        return (try? await scarica(storia, accesso)) ?? false
    }

    private func caricaRiunioni(_ accesso: Accesso) async {
        guard let dir = try? Self.cartella() else { return }
        for riunione in Self.inAttesa() where !riunione.caricata {
            let sha = riunione.impronta
            // Prima l'audio, poi il sidecar: e' il sidecar a far partire la pipeline.
            guard await metti("/audio/\(sha).aac", file: dir.appendingPathComponent("\(sha).aac"), accesso),
                  await metti("/audio/\(sha).rec.json", file: dir.appendingPathComponent("\(sha).rec.json"), accesso)
            else { return }
            let segno = dir.appendingPathComponent("\(sha).caricata")
            FileManager.default.createFile(atPath: segno.path, contents: nil)
        }
    }

    private func inviaRegistrazioni(_ storia: TranscriptHistoryStore, _ accesso: Accesso) async {
        var inviate = Set(UserDefaults.standard.stringArray(forKey: Self.inviateKey) ?? [])
        defer { UserDefaults.standard.set(Array(inviate), forKey: Self.inviateKey) }
        for entry in await storia.all() where !inviate.contains(entry.id.uuidString) {
            guard let corpo = try? JSONEncoder().encode(VoceDiario(entry.record)),
                  await metti("/voci/\(entry.id.uuidString.lowercased()).json", dati: corpo, accesso) else { return }
            inviate.insert(entry.id.uuidString)
        }
    }

    /// Le parole corrette dopo una dettatura, trovate dalla tastiera: il Mac le mette in memorie.jsonl.
    private func inviaCorrezioni(_ accesso: Accesso) async {
        for (file, voce) in CodaCorrezioni.inAttesa() {
            guard let corpo = try? JSONEncoder().encode(voce),
                  await metti("/voci/\(voce.id.uuidString.lowercased()).json", dati: corpo, accesso) else { return }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private struct Pagina: Decodable {
        let voci: [VoceDiario]
        let cursore: Int
        let altre: Bool
    }

    private func scarica(_ storia: TranscriptHistoryStore, _ accesso: Accesso) async throws -> Bool {
        var cursore = UserDefaults.standard.integer(forKey: Self.cursoreKey)
        var cambiata = false
        var altre = true
        while altre {
            var richiesta = Self.richiesta("GET", "/voci", accesso)
            richiesta.url = richiesta.url.flatMap {
                var c = URLComponents(url: $0, resolvingAgainstBaseURL: false)
                c?.queryItems = [URLQueryItem(name: "dopo", value: String(cursore))]
                return c?.url
            }
            let (dati, risposta) = try await session.data(for: richiesta)
            guard (risposta as? HTTPURLResponse)?.statusCode == 200 else { return cambiata }
            let pagina = try JSONDecoder().decode(Pagina.self, from: dati)
            let esistenti = await storia.all().map(\.record)
            let (records, rifatte) = VoceDiario.ultimePerImpronta(pagina.voci.compactMap(\.record), esistenti: esistenti)
            let cancellate = Set(pagina.voci.filter(\.eLapide).map(\.id)).union(rifatte)
            if try await storia.merge(records, removing: cancellate) { cambiata = true }
            if let parole = pagina.voci.last(where: { $0.parole != nil })?.parole {
                UserDefaults.standard.set(parole, forKey: Self.paroleKey)
            }
            // Arrivate da fuori: non vanno rimandate al server.
            var inviate = UserDefaults.standard.stringArray(forKey: Self.inviateKey) ?? []
            inviate += pagina.voci.map(\.id.uuidString)
            UserDefaults.standard.set(inviate, forKey: Self.inviateKey)
            // Il testo della riunione e' arrivato: l'audio sul telefono non serve piu'.
            for sha in pagina.voci.compactMap(\.impronta) { Self.togli(sha) }
            cursore = pagina.cursore
            UserDefaults.standard.set(cursore, forKey: Self.cursoreKey)
            altre = pagina.altre
        }
        return cambiata
    }

    private static func togli(_ sha: String) {
        guard let dir = try? cartella() else { return }
        for estensione in ["aac", "rec.json", "caricata"] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(sha).\(estensione)"))
        }
    }

    // MARK: - HTTP

    private static func richiesta(_ metodo: String, _ percorso: String,
                                  _ accesso: Accesso) -> URLRequest {
        var r = URLRequest(url: accesso.base.appendingPathComponent(percorso),
                           timeoutInterval: FlowBridgeConstants.cloudRequestTimeoutSeconds)
        r.httpMethod = metodo
        r.setValue("Bearer \(accesso.gettone)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// Un PUT; vero anche con 409, che vuol dire «c'e' gia'».
    private func metti(_ percorso: String, file: URL? = nil, dati: Data? = nil,
                       _ accesso: Accesso) async -> Bool {
        let r = Self.richiesta("PUT", percorso, accesso)
        let risposta: URLResponse?
        if let file {
            risposta = try? await session.upload(for: r, fromFile: file).1
        } else {
            risposta = try? await session.upload(for: r, from: dati ?? Data()).1
        }
        let stato = (risposta as? HTTPURLResponse)?.statusCode
        return stato == 201 || stato == 409
    }
}
