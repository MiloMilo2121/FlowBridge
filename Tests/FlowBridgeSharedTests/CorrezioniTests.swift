import FlowBridgeShared
import XCTest

/// Se la coppia non esce, la parola corretta non entra nel vocabolario e la dettatura dopo sbaglia uguale.
final class CorrezioniTests: XCTestCase {
    func testLaParolaCambiataDiventaUnaCoppiaEUnaVoce() throws {
        let coppie = Correzioni.coppie(
            prima: "Devo aprire la ZETRIX della mia succursale. Poi la ZETRIX parte.",
            dopo: "Devo aprire la Zentrix della mia succursale. Poi la Zentrix parte."
        )
        XCTAssertEqual(coppie, [Correzioni.Coppia(da: "ZETRIX", a: "Zentrix")])

        let dettatura = UUID()
        let radice = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nuova = VoceDiario(correzione: coppie[0], call: "dettatura:\(dettatura.uuidString)")
        try Coda.correzioni.accoda(nuova, nome: nuova.id.uuidString, radice: radice)
        let voce = try XCTUnwrap(Coda.correzioni.inAttesa(radice: radice).first?.voce)
        XCTAssertEqual([voce.tipo, voce.da, voce.a], ["correzione", "ZETRIX", "Zentrix"])
        XCTAssertEqual(voce.call, "dettatura:\(dettatura.uuidString)")
        XCTAssertNil(voce.record)
    }

    func testUnaParolaMinuscolaQualunqueNonEUnTermine() {
        XCTAssertEqual(Correzioni.coppie(prima: "vado a casa domani", dopo: "vado a scuola domani"), [])
    }

    /// In un messaggio breve la parola sbagliata e' spesso la prima o l'ultima.
    func testLaParolaAlBordoDelMessaggioSiVede() {
        let ok = [("Ti scrivo da orbital", "Ti scrivo da Orbel"), ("orbital ha chiamato", "Orbel ha chiamato")]
        for (prima, dopo) in ok {
            XCTAssertEqual(Correzioni.coppie(prima: prima, dopo: dopo), [.init(da: "orbital", a: "Orbel")])
        }
        // Una parola aggiunta in fondo, dopo la correzione, non entra nella coppia.
        XCTAssertEqual(Correzioni.coppie(prima: "Ti scrivo da orbital", dopo: "Ti scrivo da Orbel Grazie"), [])
    }

    /// Dopo l'invio il campo si svuota e Marco scrive il messaggio dopo: non e' una correzione.
    func testUnAltroMessaggioNelCampoNonEUnaCorrezione() {
        XCTAssertEqual(Correzioni.coppie(prima: "Grazie mille", dopo: "Va Bene"), [])
    }
}
