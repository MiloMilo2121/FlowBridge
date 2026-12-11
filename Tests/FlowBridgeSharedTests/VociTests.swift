import FlowBridgeShared
import XCTest

/// Se i turni si mescolano, una frase finisce in bocca alla persona sbagliata nel verbale.
final class VociTests: XCTestCase {
    private func p(_ text: String, _ voce: String?, _ type: String = "word") -> Voci.Parola {
        Voci.Parola(text: text, type: type, speakerID: voce)
    }

    func testTurniInOrdineDiArrivoSenzaEventiSonori() {
        let parole = [
            p("Ciao", "speaker_1"), p(" ", "speaker_1", "spacing"), p("Marco.", "speaker_1"),
            p(" ", "speaker_0", "spacing"), p("(risata)", "speaker_0", "audio_event"),
            p("Ciao!", "speaker_0"), p(" ", nil, "spacing"), p("Allora", "speaker_1"),
        ]
        XCTAssertEqual(Voci.testo(parole), "Speaker A: Ciao Marco.\n\nSpeaker B: Ciao!\n\nSpeaker A: Allora")
        let primo = Voci.turno("Speaker A: Ciao Marco.")
        XCTAssertEqual(primo?.voce, "Voce A")
        XCTAssertEqual(primo?.testo, "Ciao Marco.")
    }

    func testUnaVoceSolaOSenzaVoceResteTestoIntero() {
        XCTAssertNil(Voci.testo([p("Solo", "speaker_0"), p(" ", "speaker_0", "spacing"), p("io", "speaker_0")]))
        XCTAssertNil(Voci.testo([p("Senza", nil), p("voce", "speaker_1")]))
        XCTAssertNil(Voci.turno("Speaker di corridoio: no"))
    }

    /// Se il ritorno al testo non e' identico, correggere una parola riscrive tutta la riunione.
    func testITurniTornanoAlTestoIdentico() {
        let testo = "Speaker A: Buongiorno a tutti.\n\nSpeaker B: Ciao: partiamo.\n\nUn paragrafo senza voce."
        let turni = Voci.turni(testo)
        XCTAssertEqual(turni.map(\.voce), ["Voce A", "Voce B", nil])
        XCTAssertEqual(turni[1].testo, "Ciao: partiamo.")
        XCTAssertEqual(Voci.componi(turni), testo)
    }
}
