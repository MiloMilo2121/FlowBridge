// Solo sulle piattaforme Apple: la CI compila il pacchetto condiviso anche su Linux, senza AVFoundation.
#if canImport(AVFoundation)
import XCTest
@testable import FlowBridgeShared

final class AACEncoderTests: XCTestCase {
    /// Senza: la dettatura dalla tastiera, a 16 kHz, salverebbe un file vuoto quando cade la rete.
    func testA16kHzProduceAudio() async throws {
        let encoder = try AACEncoder(sampleRate: 16_000)
        let suono = (0..<16_000).map { Float(sin(Double($0) * 0.05) * 0.3) }
        let audio = await encoder.encode(suono) + encoder.encode([], endOfStream: true)
        XCTAssertGreaterThan(audio.count, 1_000)
        XCTAssertEqual(audio.first, 0xFF, "ogni pezzo comincia con l'intestazione ADTS")
    }
}
#endif
