import Foundation

/// Le correzioni a mano dopo una dettatura: quale parola e' stata cambiata, e quando proporla.
/// Copia della parte pura di `app/Sources/Indice/Correzioni.swift` di trascrittore-auto (commit
/// aa103ae): stesse regole della pipeline Python. Se cambia la', si ricopia qui.
public enum Correzioni {
    public static let fonte = "a_mano"
    /// Oltre tre parole non e' un termine sbagliato, e' una frase riscritta.
    public static let maxParole = 3

    public struct Coppia: Hashable, Sendable, Identifiable {
        public let da: String
        public let a: String
        public var id: String { da + "→" + a }
        public init(da: String, a: String) { self.da = da; self.a = a }
    }

    /// Le sostituzioni di termini fra il testo di prima e quello di dopo, come
    /// `memorie.coppie` in Python. In piu': solo i pezzi chiusi fra due parti uguali,
    /// cosi' il testo intorno alla dettatura (prima e dopo nel campo) non diventa una coppia.
    public static func coppie(prima: String, dopo: String) -> [Coppia] {
        let a = prima.split(whereSeparator: \.isWhitespace).map(String.init)
        let b = dopo.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !a.isEmpty, !b.isEmpty else { return [] }
        // Myers (libreria standard): regge una riunione intera, una tabella LCS no.
        let diff = b.difference(from: a)
        var tolte = Set<Int>(), messe = Set<Int>()
        for c in diff {
            switch c {
            case .remove(let i, _, _): tolte.insert(i)
            case .insert(let i, _, _): messe.insert(i)
            }
        }
        let restaA = a.indices.filter { !tolte.contains($0) }, restaB = b.indices.filter { !messe.contains($0) }
        // L'inizio e la fine contano come parti uguali: in un messaggio breve la parola sbagliata e'
        // spesso la prima o l'ultima. Al bordo pero' «verso» non puo' crescere: il testo scritto dopo
        // la dettatura non deve finire nella coppia.
        let uguali = [(-1, -1)] + Array(zip(restaA, restaB)) + [(a.count, b.count)]
        var trovate: [Coppia] = []
        for (p, q) in zip(uguali, uguali.dropFirst()) {
            let da = a[(p.0 + 1)..<q.0], verso = b[(p.1 + 1)..<q.1]
            guard !da.isEmpty, !verso.isEmpty, da.count <= maxParole, verso.count <= maxParole else { continue }
            // Tutto il testo cambiato da bordo a bordo e' un altro messaggio scritto nel campo.
            if p.0 == -1 && q.0 == a.count { continue }
            let alBordo = p.0 == -1 || q.0 == a.count
            if alBordo && verso.count > da.count { continue }
            let x = nudo(da), y = nudo(verso)
            // Un turno rinominato («Speaker B:» → «Luka:») non e' un termine sbagliato.
            if da.contains(where: { $0.hasSuffix(":") }) || verso.contains(where: { $0.hasSuffix(":") }) { continue }
            let k = Coppia(da: x, a: y)
            if !x.isEmpty, !y.isEmpty, x.lowercased() != y.lowercased(), termine(y), !trovate.contains(k) { trovate.append(k) }
        }
        return trovate
    }

    /// Quale coppia proporre dopo una dettatura, lettura dopo lettura del campo: una uguale in
    /// due letture di fila (cosi' non scatta mentre Marco scrive), non gia' nota, e una volta sola.
    public struct Proposta: Sendable {
        let note: Set<Coppia>
        private var prima: [Coppia] = []
        private var fatta = false
        public init(note: Set<Coppia>) { self.note = note }

        public mutating func leggi(_ coppie: [Coppia]) -> Coppia? {
            defer { prima = coppie }
            guard !fatta else { return nil }
            return coppie.first { prima.contains($0) && !note.contains($0) }
        }

        /// L'isola l'ha mostrata: per questa dettatura non si propone altro.
        public mutating func mostrata() { fatta = true }
    }

    static func nudo<S: Sequence>(_ parole: S) -> String where S.Element == String {
        parole.map { $0.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" }.map(String.init).joined() }
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Come `_TERMINE` in Python: una maiuscola dentro, o lettere e cifre insieme.
    static func termine(_ s: String) -> Bool {
        s.contains { $0.isUppercase } || (s.contains { $0.isNumber } && s.contains { $0.isLetter })
    }
}
