import FlowBridgeShared
import XCTest

/// Se la coppia non esce, la parola corretta non entra nel vocabolario e la dettatura dopo sbaglia uguale.
final class CorrezioniTests: XCTestCase {
    func testLaParolaCambiataDiventaUnaCoppiaEUnaVoce() throws {
        // Lo stesso esempio della fixture memorie_a_mano.json di trascrittore-auto.
        let coppie = Correzioni.coppie(
            prima: "Devo aprire la MIUCO della mia succursale. Poi la MIUCO parte.",
            dopo: "Devo aprire la Newco della mia succursale. Poi la Newco parte."
        )
        XCTAssertEqual(coppie, [Correzioni.Coppia(da: "MIUCO", a: "Newco")])

        let dettatura = UUID()
        let radice = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try CodaCorrezioni.accoda(VoceDiario(correzione: coppie[0], dettatura: dettatura), radice: radice)
        let voce = try XCTUnwrap(CodaCorrezioni.inAttesa(radice: radice).first?.voce)
        XCTAssertEqual([voce.tipo, voce.da, voce.a], ["correzione", "MIUCO", "Newco"])
        XCTAssertEqual(voce.call, "dettatura:\(dettatura.uuidString)")
        XCTAssertNil(voce.record)
    }

    func testUnaParolaMinuscolaQualunqueNonEUnTermine() {
        XCTAssertEqual(Correzioni.coppie(prima: "vado a casa domani", dopo: "vado a scuola domani"), [])
    }

    /// In un messaggio breve la parola sbagliata e' spesso la prima o l'ultima.
    func testLaParolaAlBordoDelMessaggioSiVede() {
        let ok = [("Ti scrivo da useful", "Ti scrivo da Iusful"), ("useful ha chiamato", "Iusful ha chiamato")]
        for (prima, dopo) in ok {
            XCTAssertEqual(Correzioni.coppie(prima: prima, dopo: dopo), [.init(da: "useful", a: "Iusful")])
        }
        // Una parola aggiunta in fondo, dopo la correzione, non entra nella coppia.
        XCTAssertEqual(Correzioni.coppie(prima: "Ti scrivo da useful", dopo: "Ti scrivo da Iusful Grazie"), [])
    }
}
