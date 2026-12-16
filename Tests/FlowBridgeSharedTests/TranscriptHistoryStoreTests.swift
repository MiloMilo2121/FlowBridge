import FlowBridgeShared
import Foundation
import XCTest

final class TranscriptHistoryStoreTests: XCTestCase {
    func testAddAndSearch() async throws {
        let store = try makeStore()
        try await store.add(record(text: "Nota sul contratto di Milano"))
        try await store.add(record(text: "Lista della spesa"))

        let all = await store.all()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.first?.record.text, "Lista della spesa")

        let hits = await store.search("contratto")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.record.text, "Nota sul contratto di Milano")

        let caseInsensitive = await store.search("MILANO")
        XCTAssertEqual(caseInsensitive.count, 1)
    }

    func testPinAndDelete() async throws {
        let store = try makeStore()
        let first = record(text: "da tenere")
        try await store.add(first)
        try await store.add(record(text: "da cancellare"))

        try await store.setPinned(true, id: first.id)
        var all = await store.all()
        XCTAssertTrue(all.first(where: { $0.id == first.id })?.isPinned == true)

        if let disposable = all.first(where: { $0.record.text == "da cancellare" }) {
            try await store.delete(id: disposable.id)
        }
        all = await store.all()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.record.text, "da tenere")
    }

    /// Se la correzione cambia id, data o le altre riunioni, una riunione corretta sparisce o si sposta.
    func testIlTestoCorrettoPrendeIlPostoDellOriginale() async throws {
        let store = try makeStore()
        let riunione = record(text: "Speaker A: parliamo di orbital")
        try await store.add(riunione)
        try await store.add(record(text: "un'altra"))

        try await store.aggiorna(testo: "Speaker A: parliamo di Orbel", id: riunione.id)

        let all = await store.all()
        XCTAssertEqual(all.map(\.record.text), ["un'altra", "Speaker A: parliamo di Orbel"])
        XCTAssertEqual(all.last?.record.createdAt, riunione.createdAt)
    }

    func testAllPinnedStillKeepsNewestTake() async throws {
        let store = try makeStore()
        for index in 1...FlowBridgeConstants.historyCapacity {
            let pinned = record(text: "pinned-\(index)")
            try await store.add(pinned)
            try await store.setPinned(true, id: pinned.id)
        }

        try await store.add(record(text: "newest-take"))

        let all = await store.all()
        XCTAssertEqual(all.count, FlowBridgeConstants.historyCapacity)
        XCTAssertEqual(all.first?.record.text, "newest-take")
        XCTAssertFalse(all.contains { $0.record.text == "pinned-1" })
    }

    func testCapacityEvictsOldestUnpinned() async throws {
        let store = try makeStore()
        let pinned = record(text: "pinned-0")
        try await store.add(pinned)
        try await store.setPinned(true, id: pinned.id)

        for index in 1...(FlowBridgeConstants.historyCapacity + 5) {
            try await store.add(record(text: "entry-\(index)"))
        }

        let all = await store.all()
        XCTAssertEqual(all.count, FlowBridgeConstants.historyCapacity)
        XCTAssertTrue(all.contains { $0.record.text == "pinned-0" })
        XCTAssertFalse(all.contains { $0.record.text == "entry-1" })
    }

    /// Dal Mac arrivano le stesse voci a ogni giro: niente doppioni, e una lapide toglie la voce.
    func testMergeNonDuplicaETogliLeCancellate() async throws {
        let store = try makeStore()
        let locale = record(text: "dal telefono")
        try await store.add(locale)
        let dalMac = TranscriptRecord(text: "dal Mac", language: "it", createdAt: Date(timeIntervalSinceNow: -60),
                                      audioDuration: 1, source: .meeting)
        let primo = try await store.merge([dalMac, locale])
        let secondo = try await store.merge([dalMac])
        XCTAssertTrue(primo)
        XCTAssertFalse(secondo)
        var testi = await store.all().map(\.record.text)
        XCTAssertEqual(testi, ["dal telefono", "dal Mac"])
        try await store.merge([], removing: [dalMac.id])
        testi = await store.all().map(\.record.text)
        XCTAssertEqual(testi, ["dal telefono"])
    }

    /// Senza: le dettature della tastiera sparivano al primo salvataggio dell'app, che teneva una copia vecchia.
    func testDueProcessiNonSiCancellanoLeDettature() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).json")
        let app = try TranscriptHistoryStore(fileURL: url)
        _ = await app.all()
        try await TranscriptHistoryStore(fileURL: url).add(record(text: "dalla tastiera"))
        try await app.add(record(text: "dal tasto Azione"))
        let tutte = await app.all().map(\.record.text)
        XCTAssertEqual(tutte, ["dal tasto Azione", "dalla tastiera"])
    }

    private func makeStore() throws -> TranscriptHistoryStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-\(UUID().uuidString).json")
        return try TranscriptHistoryStore(fileURL: url)
    }

    private func record(text: String) -> TranscriptRecord {
        TranscriptRecord(text: text, language: "it", audioDuration: 1, source: .microphone)
    }
}
