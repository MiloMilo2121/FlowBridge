import Foundation

/// Il contesto libero che il motore della dettatura legge oltre ai 100 termini: le riunioni
/// di oggi e le parole del vocabolario rimaste fuori. Provato l'11/12 su una sessione vera:
/// un nome scritto qui viene trascritto giusto quanto un termine.
public enum Contesto {
    /// Oltre 1750 caratteri il server rifiuta la sessione (errore 3006): si resta sotto.
    public static let maxCaratteri = 1_700

    /// Prima le riunioni, poi le parole: se lo spazio finisce restano fuori le ultime parole.
    public static func prompt(riunioni: [String], parole: [String]) -> String {
        var pezzi: [String] = []
        var liberi = maxCaratteri
        for (titolo, voci, separatore) in [("Riunioni di oggi: ", riunioni, "; "),
                                           ("Parole e nomi che usiamo: ", parole, ", ")] {
            var entrate: [String] = []
            var lunghezza = titolo.unicodeScalars.count + 2
            for voce in voci.map(pulita) where !voce.isEmpty {
                let costo = voce.unicodeScalars.count + separatore.count
                guard lunghezza + costo <= liberi else { break }
                entrate.append(voce)
                lunghezza += costo
            }
            guard !entrate.isEmpty else { continue }
            pezzi.append(titolo + entrate.joined(separator: separatore))
            liberi -= lunghezza
        }
        return pezzi.joined(separator: ". ")
    }

    /// Una riga sola; niente che somigli a un indirizzo di posta.
    private static func pulita(_ voce: String) -> String {
        guard !voce.contains("@") else { return "" }
        return voce.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
