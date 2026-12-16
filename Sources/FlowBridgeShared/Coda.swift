import Foundation

/// Voci in attesa in una cartella condivisa, una per file: tastiera e app scrivono e cancellano
/// senza pestarsi i piedi, e nessuna delle due deve riscrivere un file grande per aggiungerne una.
public struct Coda<Voce: Codable>: Sendable {
    private let cartellaNome: String

    public func cartella(radice: URL? = nil) throws -> URL {
        let base = try radice ?? SharedContainer.containerURL()
        let url = base.appendingPathComponent(cartellaNome, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func accoda(_ voce: Voce, nome: String, radice: URL? = nil) throws {
        let file = try cartella(radice: radice).appendingPathComponent("\(nome).json")
        try JSONEncoder().encode(voce).write(to: file, options: .atomic)
    }

    public func inAttesa(radice: URL? = nil) -> [(file: URL, voce: Voce)] {
        guard let dir = try? cartella(radice: radice),
              let nomi = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return nomi.filter { $0.pathExtension == "json" }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Voce.self, from: $0) }
                .map { (file, $0) }
        }
    }
}

extension Coda where Voce == VoceDiario {
    /// Le parole corrette a mano, in attesa che l'app le carichi nell'archivio: il Mac le mette in
    /// memorie.jsonl.
    public static var correzioni: Coda { Coda(cartellaNome: "CorrezioniInAttesa") }
}

extension Coda where Voce == TranscriptRecord {
    /// Le dettature fatte dalla tastiera, in attesa che l'app le metta nella cronologia (e da li'
    /// nell'archivio).
    public static var dettature: Coda { Coda(cartellaNome: "DettatureInAttesa") }
}
