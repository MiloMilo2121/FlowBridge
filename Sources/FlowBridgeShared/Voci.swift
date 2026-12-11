import Foundation

/// Il testo di una riunione diviso per chi parla: un paragrafo per turno, «Speaker A: …», lo stesso
/// formato dei testi della pipeline del Mac. A schermo «Speaker» diventa «Voce»; il testo resta com'e'.
public enum Voci {
    /// Una parola della risposta di Scribe con `diarize=true`.
    public struct Parola: Decodable, Sendable {
        public let text: String
        public let type: String
        public let speakerID: String?

        enum CodingKeys: String, CodingKey { case text, type, speakerID = "speaker_id" }

        public init(text: String, type: String, speakerID: String?) {
            self.text = text
            self.type = type
            self.speakerID = speakerID
        }
    }

    public static let separatore = "\n\n"
    private static let prefisso = "Speaker "

    /// Il testo per turni, o nil se parla una voce sola o manca chi parla: allora vale il testo intero.
    public static func testo(_ parole: [Parola], pulisci: (String) -> String = { $0 }) -> String? {
        var ordine: [String] = []
        var turni: [(voce: String, testo: String)] = []
        for parola in parole where parola.type != "audio_event" {
            // Lo spazio fra due parole non cambia turno: resta con chi stava parlando.
            if parola.type == "spacing" {
                if !turni.isEmpty { turni[turni.count - 1].testo += parola.text }
                continue
            }
            guard let voce = parola.speakerID else { return nil }
            if !ordine.contains(voce) { ordine.append(voce) }
            if turni.last?.voce == voce {
                turni[turni.count - 1].testo += parola.text
            } else {
                turni.append((voce, parola.text))
            }
        }
        guard ordine.count > 1 else { return nil }
        return turni.map { turno in
            let n = ordine.firstIndex(of: turno.voce)!
            return "\(prefisso)\(etichetta(n)): \(pulisci(turno.testo.trimmingCharacters(in: .whitespaces)))"
        }.joined(separator: separatore)
    }

    /// «A»…«Z», poi il numero: oltre 26 voci le lettere finiscono.
    static func etichetta(_ n: Int) -> String {
        n < 26 ? String(UnicodeScalar(UInt8(65 + n))) : String(n + 1)
    }

    /// Un turno da mostrare e correggere: `prefisso` e' «Speaker A: » com'e' nel testo, vuoto se
    /// il paragrafo non ha voce.
    public struct Turno: Equatable, Sendable {
        public let prefisso: String
        public let voce: String?
        public var testo: String
    }

    /// I turni di un testo, e il ritorno al testo: `componi(turni(s)) == s`.
    public static func turni(_ s: String) -> [Turno] {
        s.components(separatedBy: separatore).map { paragrafo in
            guard let t = turno(Substring(paragrafo)) else { return Turno(prefisso: "", voce: nil, testo: paragrafo) }
            return Turno(prefisso: String(paragrafo.dropLast(t.testo.count)), voce: t.voce, testo: String(t.testo))
        }
    }

    public static func componi(_ turni: [Turno]) -> String {
        turni.map { $0.prefisso + $0.testo }.joined(separator: separatore)
    }

    /// Un paragrafo diviso in voce e testo, per mostrarlo; nil se il paragrafo non ha voce.
    public static func turno(_ paragrafo: Substring) -> (voce: String, testo: Substring)? {
        guard paragrafo.hasPrefix(prefisso), let fine = paragrafo.range(of: ": ") else { return nil }
        let inizio = paragrafo.index(paragrafo.startIndex, offsetBy: prefisso.count)
        let voce = paragrafo[inizio..<fine.lowerBound]
        guard !voce.isEmpty, voce.count <= 2 else { return nil }
        return ("Voce \(voce)", paragrafo[fine.upperBound...])
    }
}
