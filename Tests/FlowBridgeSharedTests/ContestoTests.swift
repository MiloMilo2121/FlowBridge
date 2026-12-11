import XCTest
@testable import FlowBridgeShared

final class ContestoTests: XCTestCase {
    func testRiunioniEParoleInUnaFrase() {
        XCTAssertEqual(
            Contesto.prompt(riunioni: ["Preventivo Orbel con Ada Neri", "Allineamento ZETRIX"], parole: ["Zentrix", "Orbel"]),
            "Riunioni di oggi: Preventivo Orbel con Ada Neri; Allineamento ZETRIX. Parole e nomi che usiamo: Zentrix, Orbel"
        )
        XCTAssertEqual(Contesto.prompt(riunioni: [], parole: []), "")
        XCTAssertEqual(Contesto.prompt(riunioni: [], parole: ["Orbel"]), "Parole e nomi che usiamo: Orbel")
    }

    /// Oltre il limite il server rifiuta la sessione e la dettatura non parte.
    func testNonSuperaMaiIlLimiteDelServer() {
        let parole = (0..<2_000).map { "Parolà\($0)" }
        let riunioni = (0..<50).map { "Riunione numero \($0) con Persona \($0)" }
        let testo = Contesto.prompt(riunioni: riunioni, parole: parole)
        XCTAssertLessThanOrEqual(testo.unicodeScalars.count, Contesto.maxCaratteri)
        XCTAssertGreaterThan(testo.unicodeScalars.count, Contesto.maxCaratteri - 100)
        XCTAssertTrue(testo.hasPrefix("Riunioni di oggi: Riunione numero 0"))
        XCTAssertFalse(testo.hasSuffix(","), "si taglia fra una voce e l'altra")
    }

    func testGliIndirizziDiPostaRestanoFuori() {
        let testo = Contesto.prompt(riunioni: ["Call con ada@esempio.it", "Demo\ncon Ada"], parole: ["x@y.z", "Orbel"])
        XCTAssertFalse(testo.contains("@"))
        XCTAssertEqual(testo, "Riunioni di oggi: Demo con Ada. Parole e nomi che usiamo: Orbel")
    }
}
