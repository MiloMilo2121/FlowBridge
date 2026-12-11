import FlowBridgeShared
import XCTest

/// Se il formato non torna con quello del Mac, una riunione o una dettatura non arriva dall'altra parte.
final class VoceDiarioTests: XCTestCase {
    func testLaCallDelMacDiventaUnaRiunioneConTitoloEOra() throws {
        let json = """
        {"schema":1,"id":"5718B5A9-1B28-88F1-B345-0FD14B41B739","quando":"2026-09-29T12:01:45+02:00",
         "dispositivo":"mac","tipo":"call","titolo":"Call di prova","durata_s":1504,
         "testo":"Speaker A: Ciao.","impronta":"ab12"}
        """
        let voce = try JSONDecoder().decode(VoceDiario.self, from: Data(json.utf8))
        let record = try XCTUnwrap(voce.record)
        XCTAssertEqual(record.source, .meeting)
        XCTAssertEqual(record.title, "Call di prova")
        XCTAssertEqual(record.createdAt, Date(timeIntervalSince1970: 1_790_676_105))
        XCTAssertEqual(voce.impronta, "ab12")
    }

    func testLapideECallSenzaTestoNonSiMostrano() throws {
        let lapide = #"{"schema":1,"id":"9E8D7C6B-5A4F-4E3D-8C2B-1A0F9E8D7C6B","cancellata_il":"2026-09-30T10:00:00+02:00"}"#
        let soloPercorso = #"{"schema":1,"id":"5718B5A9-1B28-88F1-B345-0FD14B41B739","quando":"2026-09-29T12:01:45+02:00","tipo":"call","trascrizione":"testi/x.txt"}"#
        for json in [lapide, soloPercorso] {
            XCTAssertNil(try JSONDecoder().decode(VoceDiario.self, from: Data(json.utf8)).record)
        }
    }

    func testLaDettaturaDelTelefonoTornaUguale() throws {
        let originale = TranscriptRecord(text: "Chiama il fornitore", language: "it",
                                         createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                                         audioDuration: 4, source: .microphone)
        let dati = try JSONEncoder().encode(VoceDiario(originale))
        let campi = try XCTUnwrap(JSONSerialization.jsonObject(with: dati) as? [String: Any])
        XCTAssertEqual(campi["tipo"] as? String, "dettatura")
        XCTAssertEqual(campi["dispositivo"] as? String, "iphone")
        XCTAssertEqual(campi["id"] as? String, originale.id.uuidString)
        let tornato = try JSONDecoder().decode(VoceDiario.self, from: dati).record
        XCTAssertEqual(tornato, originale)
    }

    /// Se le parole diventassero una dettatura, il vocabolario intero comparirebbe nel Diario.
    func testLeParoleNonSiMostranoMaArrivanoAllaDettatura() throws {
        let json = #"{"schema":1,"id":"1B0E3C2A-7D41-4F8E-9A16-2C4E6B8D0F13","quando":"2026-12-02T21:05:00+01:00","dispositivo":"mac","tipo":"parole","testo":"Orbel\nZentrix"}"#
        let voce = try JSONDecoder().decode(VoceDiario.self, from: Data(json.utf8))
        XCTAssertNil(voce.record)
        XCTAssertEqual(voce.parole, ["Orbel", "Zentrix"])
    }

    /// Dopo «Ripassa» la stessa riunione non deve comparire due volte.
    func testDellaStessaRiunioneResteSoloLUltimoTesto() {
        func call(_ testo: String) -> TranscriptRecord {
            TranscriptRecord(text: testo, language: "it", audioDuration: 60, source: .meeting, fingerprint: "ab")
        }
        let vecchia = call("prima"), nuova = call("ripassata")
        let (tenere, togliere) = VoceDiario.ultimePerImpronta([nuova], esistenti: [vecchia])
        XCTAssertEqual(tenere.map(\.text), ["ripassata"])
        XCTAssertEqual(togliere, [vecchia.id])
    }
}
