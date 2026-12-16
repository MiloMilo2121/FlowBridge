import Foundation

/// Local dictation library: every finished transcript, searchable and
/// pinnable, capped at `FlowBridgeConstants.historyCapacity` records (pinned
/// records are never evicted). One JSON file in the App Group; at 200 short
/// texts this stays trivially small and needs no database.
public actor TranscriptHistoryStore {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let record: TranscriptRecord
        public var isPinned: Bool

        public var id: UUID { record.id }

        public init(record: TranscriptRecord, isPinned: Bool = false) {
            self.record = record
            self.isPinned = isPinned
        }
    }

    private let fileURL: URL

    public init(fileURL: URL? = nil) throws {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = try SharedContainer.containerURL()
                .appendingPathComponent(FlowBridgeConstants.historyFileName)
        }
    }

    public func add(_ record: TranscriptRecord) throws {
        var entries = load()
        entries.insert(Entry(record: record), at: 0)

        let overflow = entries.count - FlowBridgeConstants.historyCapacity
        if overflow > 0 {
            // Evict oldest unpinned entries first — but never the take that
            // was just added (index 0), or a fully-pinned history would
            // silently drop every new dictation.
            var removed = 0
            for index in stride(from: entries.count - 1, through: 1, by: -1) where removed < overflow {
                if !entries[index].isPinned {
                    entries.remove(at: index)
                    removed += 1
                }
            }
            // Everything else is pinned: evict the oldest regardless.
            while entries.count > FlowBridgeConstants.historyCapacity, entries.count > 1 {
                entries.removeLast()
            }
        }
        try save(entries)
    }

    /// Aggiunge i record che mancano (per id) e toglie quelli cancellati altrove, in un solo
    /// salvataggio. L'elenco resta dal piu' recente: col tetto pieno escono i piu' vecchi per data,
    /// non gli ultimi arrivati da un altro dispositivo.
    @discardableResult
    public func merge(_ records: [TranscriptRecord], removing removed: Set<UUID> = []) throws -> Bool {
        var entries = load()
        let known = Set(entries.map(\.id))
        let nuovi = records.filter { !known.contains($0.id) && !removed.contains($0.id) }
        let prima = entries.count
        entries.removeAll { removed.contains($0.id) }
        guard !nuovi.isEmpty || entries.count != prima else { return false }
        entries += nuovi.map { Entry(record: $0) }
        entries.sort { $0.record.createdAt > $1.record.createdAt }
        while entries.count > FlowBridgeConstants.historyCapacity,
              let index = entries.lastIndex(where: { !$0.isPinned }) {
            entries.remove(at: index)
        }
        try save(entries)
        return true
    }

    /// Il testo corretto a mano prende il posto di quello arrivato, su questo dispositivo: stesso
    /// id e stessa data. La voce dell'archivio non si riscrive.
    public func aggiorna(testo: String, id: UUID) throws {
        var entries = load()
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        let r = entries[i].record
        entries[i] = Entry(record: TranscriptRecord(
            id: r.id, text: testo, language: r.language, createdAt: r.createdAt,
            audioDuration: r.audioDuration, source: r.source, title: r.title, fingerprint: r.fingerprint
        ), isPinned: entries[i].isPinned)
        try save(entries)
    }

    public func all() -> [Entry] {
        load()
    }

    /// Case- and diacritic-insensitive full-text search.
    public func search(_ query: String) -> [Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return load() }
        return load().filter {
            $0.record.text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    public func setPinned(_ pinned: Bool, id: UUID) throws {
        var entries = load()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isPinned = pinned
        try save(entries)
    }

    public func delete(id: UUID) throws {
        var entries = load()
        entries.removeAll { $0.id == id }
        try save(entries)
    }

    /// Sempre dal file, mai da una copia in memoria: lo scrivono l'app e la tastiera, e una copia
    /// vecchia, risalvata, cancellerebbe le dettature dell'altro processo.
    private func load() -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? FlowBridgeJSON.decoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }

    private func save(_ entries: [Entry]) throws {
        let data = try FlowBridgeJSON.encoder().encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}
