import Foundation

/// Una voce del diario condiviso con il Mac (CONTRATTO-DIARIO.md di trascrittore-auto): come un
/// record del telefono diventa una voce, e come una voce del Mac diventa un record.
public struct VoceDiario: Codable, Equatable, Sendable {
    public var schema = 1
    public let id: UUID
    public var quando: String?
    public var dispositivo: String?
    public var tipo: String?
    public var testo: String?
    public var titolo: String?
    public var durataS: Double?
    public var lingua: String?
    public var motore: String?
    /// Lo sha256 dell'audio: lega il testo della pipeline alla riunione caricata dal telefono.
    public var impronta: String?
    /// C'e' solo nelle lapidi: la voce con questo id e' stata cancellata.
    public var cancellataIl: String?
    /// Solo nelle correzioni: la parola sbagliata, quella giusta, e la dettatura dov'era.
    public var da: String?
    public var a: String?
    public var call: String?

    enum CodingKeys: String, CodingKey {
        case schema, id, quando, dispositivo, tipo, testo, titolo, lingua, motore, impronta, da, a, call
        case durataS = "durata_s", cancellataIl = "cancellata_il"
    }

    // ISO8601DateFormatter e' thread-safe (documentazione Apple): un'istanza condivisa basta.
    private nonisolated(unsafe) static let data: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current  // «l'ora che era lì», con il fuso
        return f
    }()

    private nonisolated(unsafe) static let dataFrazioni: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Una registrazione del telefono come voce: le riunioni sono «call» con il testo.
    public init(_ record: TranscriptRecord) {
        id = record.id
        quando = Self.data.string(from: record.createdAt)
        dispositivo = "iphone"
        tipo = record.source == .meeting || record.source == .recovered ? "call" : "dettatura"
        testo = record.text
        durataS = record.audioDuration
        lingua = record.language
        motore = "cloud"
    }

    /// Una parola corretta a mano: il Mac la scrive in memorie.jsonl. `call` dice dove e' stata
    /// corretta: `dettatura:<uuid>` dopo una dettatura, `voce:<uuid>` nel testo di una riunione.
    public init(correzione: Correzioni.Coppia, call: String, quando data: Date = Date()) {
        id = UUID()
        quando = Self.data.string(from: data)
        dispositivo = "iphone"
        tipo = "correzione"
        da = correzione.da
        a = correzione.a
        self.call = call
    }

    public var eLapide: Bool { cancellataIl != nil }

    private static let tipiDaMostrare: Set<String> = ["call", "dettatura", "nota"]

    /// Il record da mostrare, o nil per una lapide, una call senza testo (che resta sul Mac), una
    /// correzione o l'elenco delle parole.
    public var record: TranscriptRecord? {
        guard !eLapide, Self.tipiDaMostrare.contains(tipo ?? ""), let testo, !testo.isEmpty, let quando,
              let data = Self.data.date(from: quando) ?? Self.dataFrazioni.date(from: quando) else { return nil }
        return TranscriptRecord(
            id: id, text: testo, language: lingua ?? "it", createdAt: data,
            audioDuration: durataS ?? 0, source: tipo == "call" ? .meeting : .microphone, title: titolo,
            fingerprint: impronta
        )
    }

    /// Le parole del vocabolario che il Mac pubblica (una per riga), per la dettatura del telefono.
    public var parole: [String]? {
        guard tipo == "parole", let testo else { return nil }
        return testo.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Una riunione rifatta con «Ripassa» arriva come una seconda call con la stessa impronta: si
    /// tiene l'ultima arrivata, e si tolgono le altre gia' in cronologia.
    public static func ultimePerImpronta(_ nuovi: [TranscriptRecord], esistenti: [TranscriptRecord])
        -> (tenere: [TranscriptRecord], togliere: Set<UUID>) {
        var ultima: [String: UUID] = [:]
        for r in nuovi { if let f = r.fingerprint { ultima[f] = r.id } }
        let tenere = nuovi.filter { r in r.fingerprint.map { ultima[$0] == r.id } ?? true }
        let togliere = (esistenti + nuovi).filter { r in
            r.fingerprint.flatMap { ultima[$0] }.map { $0 != r.id } ?? false
        }
        return (tenere, Set(togliere.map(\.id)))
    }
}
