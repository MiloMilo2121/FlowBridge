import Foundation

/// Le correzioni trovate dalla tastiera, in attesa che l'app le carichi nell'archivio.
/// Un file per correzione: tastiera e app scrivono e cancellano senza pestarsi i piedi.
public enum CodaCorrezioni {
    private static let cartellaNome = "CorrezioniInAttesa"

    public static func cartella(radice: URL? = nil) throws -> URL {
        let base = try radice ?? SharedContainer.containerURL()
        let url = base.appendingPathComponent(cartellaNome, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func accoda(_ voce: VoceDiario, radice: URL? = nil) throws {
        let file = try cartella(radice: radice).appendingPathComponent("\(voce.id.uuidString).json")
        try JSONEncoder().encode(voce).write(to: file, options: .atomic)
    }

    public static func inAttesa(radice: URL? = nil) -> [(file: URL, voce: VoceDiario)] {
        guard let dir = try? cartella(radice: radice),
              let nomi = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return nomi.filter { $0.pathExtension == "json" }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(VoceDiario.self, from: $0) }
                .map { (file, $0) }
        }
    }
}
