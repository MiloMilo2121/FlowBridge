// I disegnini a matita: tracciati SVG (solo `M` e `C` assoluti) letti dal foglio
// `disegnini.svg` e disegnati un gesto dopo l'altro.
// Copia di `Token/Disegno.swift` di FlowBridge per Mac: se cambia la', si ricopia qui.

import Foundation
import SwiftUI

/// Il lato del `viewBox` di ogni disegnino.
private let latoFoglio: CGFloat = 64
/// Lo spessore ottico: piu' il disegnino e' piccolo, piu' grosso il tratto nel
/// `viewBox`, cosi' a 12-24 pt resta intorno a 1,5 pt. Righe della tavola dei token: (lato, spessore).
private let spessori: [(CGFloat, CGFloat)] = [
    (12, 6.4), (16, 5.6), (20, 4.8), (24, 4.2), (32, 3.4), (48, 2.4), (64, 1.9), (96, 1.5), (128, 1.2), (160, 1.05),
]

private func spessore(_ lato: CGFloat) -> CGFloat {
    (spessori.last { lato >= $0.0 } ?? spessori[0]).1
}
/// Con il progresso dato da fuori, la parte di 0...1 che e' dei gesti: il resto fa comparire i nodi.
private let quotaGesti = 0.85

public struct GestoDisegno: Sendable {
    public let numero: Int
    public let nome: String
    /// Nelle coordinate del `viewBox` (0...64).
    public let path: Path
    /// Lunghezza approssimata (poligono dei punti): dà a ogni gesto una fetta di
    /// tempo proporzionale quando il progresso arriva da fuori.
    let lunghezza: CGFloat
}

public struct Nodo: Sendable {
    public let x: CGFloat, y: CGFloat, r: CGFloat
    public let aperto: Bool
}

public struct Figura: Sendable {
    public let gesti: [GestoDisegno]
    public let nodi: [Nodo]

    /// La fetta di 0...quotaGesti che spetta al gesto `i`, proporzionale alla sua lunghezza.
    fileprivate func fetta(_ i: Int) -> (Double, Double) {
        let tot = gesti.reduce(0) { $0 + $1.lunghezza }
        let prima = gesti[..<i].reduce(0) { $0 + $1.lunghezza }
        return (quotaGesti * Double(prima / tot), quotaGesti * Double((prima + gesti[i].lunghezza) / tot))
    }
}

public enum Tracciato {
    /// Da `d` (solo `M` e `C` assoluti) a `Path`. nil se trova altro o se i numeri non tornano.
    public static func path(da d: String, scala: CGFloat = 1) -> Path? {
        var path = Path()
        var comando: Character?
        var numeri: [CGFloat] = []
        var corrente = ""

        func punto(_ i: Int) -> CGPoint { CGPoint(x: numeri[i] * scala, y: numeri[i + 1] * scala) }

        func numero() -> Bool {
            defer { corrente = "" }
            if corrente.isEmpty { return true }
            guard let v = Double(corrente) else { return false }
            numeri.append(CGFloat(v))
            return true
        }

        /// Chiude il comando in corso: false se mancano numeri o il comando non e' ammesso.
        func chiudi() -> Bool {
            defer { numeri = [] }
            switch comando {
            case nil: return numeri.isEmpty
            case "M":
                guard numeri.count == 2 else { return false }
                path.move(to: punto(0))
            case "C":
                guard !numeri.isEmpty, numeri.count % 6 == 0, !path.isEmpty else { return false }
                for i in stride(from: 0, to: numeri.count, by: 6) {
                    path.addCurve(to: punto(i + 4), control1: punto(i), control2: punto(i + 2))
                }
            default: return false
            }
            return true
        }

        for ch in d {
            if ch.isLetter {
                guard numero(), chiudi() else { return nil }
                comando = ch
            } else if ch == " " || ch == "," || ch == "\n" || ch == "\t" {
                guard numero() else { return nil }
            } else if ch == "-" && !corrente.isEmpty {
                guard numero() else { return nil }
                corrente = "-"
            } else {
                corrente.append(ch)
            }
        }
        guard numero(), chiudi(), comando != nil else { return nil }
        return path
    }
}

/// Il foglio dei disegnini, letto una volta sola.
public enum Foglio {
    private static let letto = carica()
    public static var figure: [String: Figura] { letto.figure }
    /// I nomi nell'ordine del foglio.
    public static var nomi: [String] { letto.nomi }

    private static func carica() -> (figure: [String: Figura], nomi: [String]) {
        guard let url = Risorse.url("disegnini", "svg"),
              let parser = XMLParser(contentsOf: url) else { return ([:], []) }
        let lettore = Lettore()
        parser.delegate = lettore
        parser.parse()
        return (lettore.figure, lettore.nomi)
    }

    private final class Lettore: NSObject, XMLParserDelegate {
        var figure: [String: Figura] = [:]
        var nomi: [String] = []
        private var id: String?
        private var gesti: [GestoDisegno] = []
        private var nodi: [Nodo] = []

        func parser(_ parser: XMLParser, didStartElement nome: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            switch nome {
            case "symbol":
                id = a["id"]; gesti = []; nodi = []
            case "path" where id != nil:
                guard let d = a["d"], let n = Int(a["data-gesto"] ?? ""),
                      let path = Tracciato.path(da: d) else { return }
                gesti.append(GestoDisegno(numero: n, nome: a["data-nome"] ?? "", path: path,
                                   lunghezza: Self.lunghezza(d)))
            case "circle" where id != nil:
                guard let x = Double(a["cx"] ?? ""), let y = Double(a["cy"] ?? ""),
                      let r = Double(a["r"] ?? "") else { return }
                nodi.append(Nodo(x: x, y: y, r: r, aperto: a["class"] == "nodo-aperto"))
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement nome: String, namespaceURI: String?,
                    qualifiedName: String?) {
            guard nome == "symbol", let id else { return }
            figure[id] = Figura(gesti: gesti.sorted { $0.numero < $1.numero }, nodi: nodi)
            nomi.append(id)
            self.id = nil
        }

        static func lunghezza(_ d: String) -> CGFloat {
            let v = d.split(whereSeparator: { " ,MC".contains($0) }).compactMap { Double($0) }
            var tot: CGFloat = 0
            for i in stride(from: 2, to: v.count - 1, by: 2) {
                tot += CGFloat(hypot(v[i] - v[i - 2], v[i + 1] - v[i - 1]))
            }
            return max(tot, 1)
        }
    }
}

private struct SagomaGesto: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / latoFoglio
        return path.applying(CGAffineTransform(scaleX: s, y: s))
    }
}

/// Un disegnino. Il colore viene dall'ambiente (`.foregroundStyle`).
///
/// - `progresso` nil: si traccia una volta sola quando compare, gesto dopo gesto.
/// - `progresso` 0...1: lo decide chi chiama (il sentiero che si allunga, l'onda della voce).
/// Con «Riduci movimento» la figura compare gia' completa.
public struct DisegnoView: View {
    let nome: String
    let progresso: Double?
    let durata: Double

    @Environment(\.accessibilityReduceMotion) private var riduci
    @State private var fatto = false

    public init(nome: String, progresso: Double? = nil, durata: Double = Carta.Moto.trattoNormale) {
        self.nome = nome
        self.progresso = progresso
        self.durata = durata
    }

    public var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height) / latoFoglio
            let w = spessore(min(g.size.width, g.size.height))
            if let figura = Foglio.figure[nome] {
                ZStack {
                    ForEach(Array(figura.gesti.enumerated()), id: \.offset) { i, gesto in
                        tratto(gesto, figura, i, s, w)
                    }
                    ForEach(Array(figura.nodi.enumerated()), id: \.offset) { _, nodo in
                        cerchio(nodo, s, w)
                    }
                    .opacity(opacitaNodi)
                    .animation(Carta.Moto.veloce.delay(ritardoNodi(figura)), value: fatto)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .onAppear {
            guard progresso == nil else { return }
            var t = Transaction()
            t.disablesAnimations = riduci
            withTransaction(t) { fatto = true }
        }
    }

    /// Il progresso dato da fuori; con «Riduci movimento» e' sempre completo.
    private var daFuori: Double? { riduci ? 1 : progresso }

    private var opacitaNodi: Double {
        if let p = daFuori { return min(max((p - quotaGesti) / (1 - quotaGesti), 0), 1) }
        return fatto ? 1 : 0
    }

    private func ritardoNodi(_ f: Figura) -> Double {
        Double(f.gesti.count) * (durata + Carta.Moto.passo)
    }

    private func tratto(_ gesto: GestoDisegno, _ figura: Figura, _ i: Int, _ s: CGFloat, _ w: CGFloat) -> some View {
        let stile = StrokeStyle(lineWidth: w * s, lineCap: .round, lineJoin: .round)
        let sagoma = SagomaGesto(path: gesto.path)
        return Group {
            if let p = daFuori {
                let (da, fino) = figura.fetta(i)
                let t = min(max((p - da) / (fino - da), 0), 1)
                sagoma.trim(from: 0, to: t).stroke(style: stile).opacity(t > 0 ? 1 : 0)
            } else {
                // Un gesto per volta: il ritardo di ognuno sono i gesti prima di lui piu' i passi.
                let ritardo = Double(i) * (durata + Carta.Moto.passo)
                sagoma.trim(from: 0, to: fatto ? 1 : 0).stroke(style: stile)
                    .animation(Carta.Moto.tratto(durata).delay(ritardo), value: fatto)
                    // Un tratto lungo zero con la punta tonda sarebbe un punto: finche' non parte, niente.
                    .opacity(fatto ? 1 : 0)
                    .animation(.linear(duration: 0.01).delay(ritardo), value: fatto)
            }
        }
    }

    private func cerchio(_ nodo: Nodo, _ s: CGFloat, _ w: CGFloat) -> some View {
        let lato = nodo.r * 2 * s
        return Group {
            if nodo.aperto {
                Circle().fill(Carta.carta)
                    .overlay(Circle().stroke(style: StrokeStyle(lineWidth: w * s)))
            } else {
                Circle().fill()
            }
        }
        .frame(width: lato, height: lato)
        .position(x: nodo.x * s, y: nodo.y * s)
    }
}
