import SwiftUI
import UIKit

// La tastiera italiana di iOS, disegnata e toccata a mano: lettere, numeri, simboli, accenti
// tenendo premuto, cursore sulla barra spaziatrice, più il tasto nuvoletta della dettatura.

// Misure prese al pixel dalla tastiera di Apple su iPhone Air (420 pt): tasto 35x45, passo 56.
private let altezzaTasto: CGFloat = 45
private let altezzaTastoOrizzontale: CGFloat = 33
private let spazioRighe: CGFloat = 11
private let spazioRigheOrizzontale: CGFloat = 6
private let spazioTasti: CGFloat = 6
private let margineLati: CGFloat = 7
private let margineSopra: CGFloat = 8
private let margineSotto: CGFloat = 7
private let altezzaBarra: CGFloat = 34
private let altezzaBarraOrizzontale: CGFloat = 26
private let raggioTasto: CGFloat = 6
/// I tasti funzione larghi quanto 1,3 lettere, come «123» e maiuscole su iOS.
private let quotaFunzione: CGFloat = 1.3
private let quotaInvio: CGFloat = 2.75

private let attesaVarianti: TimeInterval = 0.4
private let attesaCursore: TimeInterval = 0.35
/// Oltre questo tempo la nuvoletta e' «tenuta»: lasciandola la dettatura si ferma.
private let attesaTieni: TimeInterval = 0.35
private let passoCursore: CGFloat = 9
/// Prima di cosi' il dito che esce dal tasto sta solo battendo in fretta: la lettera resta quella toccata.
private let attesaScivolo: TimeInterval = 0.2
private let doppioTocco: TimeInterval = 0.3
private let attesaCancella: TimeInterval = 0.5
private let ritmoCancella: TimeInterval = 0.1
/// Dopo tante lettere tenute premute, iOS passa a cancellare parole intere.
private let lettereNellaRaffica = 20
private let ogniQuantoUnaParola = 3

private let lettere = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
private let numeri = ["1234567890", "-/:;()€&@\"", ".,?!'"]
private let simboli = ["[]{}#%^*+=", "_\\|~<>$£¥•", ".,?!'"]

/// Tenendo premuto, come la tastiera italiana di iOS.
private let varianti: [String: [String]] = [
    "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"], "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
    "i": ["ì", "í", "î", "ï", "į", "ī"], "o": ["ò", "ó", "ô", "ö", "õ", "ø", "œ", "ō"],
    "u": ["ù", "ú", "û", "ü", "ū"], "c": ["ç", "ć", "č"], "n": ["ñ", "ń"], "s": ["ß", "ś", "š"],
    "z": ["ž", "ź", "ż"], "y": ["ÿ"], "l": ["ł"],
    "-": ["–", "—", "•"], "/": ["\\"], "€": ["$", "£", "¥", "₩", "₽", "¢"], "&": ["§"],
    ".": ["…"], "?": ["¿"], "!": ["¡"], "'": ["‘", "’", "`"], "\"": ["„", "“", "”", "«", "»"],
    "0": ["°"],
]

enum Pagina { case lettere, numeri, simboli }
enum Maiuscole { case no, una, bloccate }

enum Azione: Equatable {
    case carattere(String)
    case maiuscole, cancella, spazio, invio, nuvoletta, globo
    case pagina(Pagina)
}

/// Cosa la tastiera chiede a chi scrive nel campo.
struct Comandi {
    var carattere: (String) -> Void
    var cancella: () -> Void
    var cancellaParola: () -> Void
    var spazio: () -> Void
    var invio: () -> Void
    var nuvoletta: () -> Void
    /// Il dito lascia la nuvoletta dopo averla tenuta premuta.
    var nuvolettaLasciata: () -> Void
    var globo: () -> Void
    var sposta: (Int) -> Void
    /// Cambio di pagina: le maiuscole automatiche si rifanno sul testo del campo.
    var ricalcola: () -> Void
}

/// Com'è fatto l'invio del campo: lo decide `KeyboardViewController`.
struct Invio: Equatable {
    var etichetta = "invio"
    var blu = false
}

final class Tastiera: UIView {
    var comandi: Comandi?
    private(set) var pagina = Pagina.lettere
    var maiuscole = Maiuscole.no { didSet { if maiuscole != oldValue { aggiornaEtichette() } } }
    var invio = Invio() { didSet { if invio != oldValue { aggiornaEtichette() } } }
    var mostraGlobo = false { didSet { if mostraGlobo != oldValue { ricostruisci() } } }
    var ascolto = false { didSet { if ascolto != oldValue { aggiornaNuvoletta() } } }
    /// Solo con l'accesso completo: senza, iOS non lascia vibrare la tastiera.
    var aptico: UIImpactFeedbackGenerator?

    private var tasti: [(azione: Azione, vista: VistaTasto)] = []
    private let barra = UILabel()
    private let fumetto = Fumetto()
    private let scelte = Scelte()
    private var nuvoletta: UIHostingController<AnyView>?
    private var pressioni: [UITouch: Pressione] = [:]
    private var ultimoMaiuscole = Date.distantPast
    private var cancellazione: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        barra.font = .systemFont(ofSize: 14)
        barra.textColor = .secondaryLabel
        barra.textAlignment = .center
        barra.adjustsFontSizeToFitWidth = true
        barra.minimumScaleFactor = 0.8
        addSubview(barra)
        fumetto.isHidden = true
        addSubview(fumetto)
        ricostruisci()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non usato") }

    /// L'altezza che serve, in verticale o in orizzontale.
    static func altezza(compatta: Bool) -> CGFloat {
        let tasto = compatta ? altezzaTastoOrizzontale : altezzaTasto
        let righe = compatta ? spazioRigheOrizzontale : spazioRighe
        return (compatta ? altezzaBarraOrizzontale : altezzaBarra) + margineSopra + 4 * tasto
            + 3 * righe + margineSotto
    }

    func mostraMessaggio(_ testo: String?) {
        barra.text = testo
    }

    func vaiA(_ nuova: Pagina) {
        guard nuova != pagina else { return }
        // Le altre dita sui tasti puntano alla pagina di prima: si chiudono senza scrivere, o al rilascio
        // scriverebbero il tasto sbagliato (o uno che non c'e' piu').
        pressioni.keys.forEach { concludi($0, scrivi: false) }
        pagina = nuova
        ricostruisci()
    }

    // MARK: - Forma

    private var compatta: Bool { traitCollection.verticalSizeClass == .compact }

    private func righe() -> [[Azione]] {
        let testo: [String] = switch pagina {
        case .lettere: lettere
        case .numeri: numeri
        case .simboli: simboli
        }
        let caratteri = testo.map { $0.map { Azione.carattere(String($0)) } }
        let sinistra: Azione = switch pagina {
        case .lettere: .maiuscole
        case .numeri: .pagina(.simboli)
        case .simboli: .pagina(.numeri)
        }
        var sotto: [Azione] = [.pagina(pagina == .lettere ? .numeri : .lettere)]
        if mostraGlobo { sotto.append(.globo) }
        sotto += [.nuvoletta, .spazio, .invio]
        return [caratteri[0], caratteri[1], [sinistra] + caratteri[2] + [.cancella], sotto]
    }

    private func ricostruisci() {
        tasti.forEach { $0.vista.removeFromSuperview() }
        nuvoletta?.view.removeFromSuperview()
        nuvoletta = nil
        tasti = righe().flatMap { $0 }.map { azione in
            let vista = VistaTasto(funzione: Self.funzione(azione))
            vista.attiva = { [weak self] in self?.esegui(azione, dalDito: false) }
            addSubview(vista)
            if azione == .nuvoletta {
                let host = UIHostingController(rootView: AnyView(EmptyView()))
                host.view.backgroundColor = .clear
                // In fondo allo schermo il margine sicuro schiaccerebbe il disegnino a un punto.
                host.safeAreaRegions = []
                host.view.isUserInteractionEnabled = false
                vista.addSubview(host.view)
                nuvoletta = host
            }
            return (azione, vista)
        }
        bringSubviewToFront(fumetto)
        aggiornaEtichette()
        aggiornaNuvoletta()
        setNeedsLayout()
    }

    private static func funzione(_ azione: Azione) -> Bool {
        if case .carattere = azione { return false }
        return azione != .spazio
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let tasto = compatta ? altezzaTastoOrizzontale : altezzaTasto
        let tra = compatta ? spazioRigheOrizzontale : spazioRighe
        let alta = compatta ? altezzaBarraOrizzontale : altezzaBarra
        barra.frame = CGRect(x: margineLati, y: 0, width: bounds.width - 2 * margineLati, height: alta)
        let larghezza = bounds.width - 2 * margineLati
        let lettera = (larghezza - 9 * spazioTasti) / 10
        var i = 0
        for (r, riga) in righe().enumerated() {
            let y = alta + margineSopra + CGFloat(r) * (tasto + tra)
            for cella in Self.celle(riga, r: r, lettera: lettera, larghezza: larghezza) {
                tasti[i].vista.frame = CGRect(x: margineLati + cella.x, y: y, width: cella.w, height: tasto)
                i += 1
            }
        }
        if let host = nuvoletta, let vista = tasti.first(where: { $0.azione == .nuvoletta })?.vista {
            let lato = min(vista.bounds.height - 14, 26)
            host.view.frame = CGRect(x: (vista.bounds.width - lato) / 2, y: (vista.bounds.height - lato) / 2,
                                     width: lato, height: lato)
        }
    }

    /// Le x e le larghezze di una riga, come le misura iOS.
    private static func celle(_ riga: [Azione], r: Int, lettera: CGFloat,
                              larghezza: CGFloat) -> [(x: CGFloat, w: CGFloat)] {
        func fila(_ larghezze: [CGFloat], da x0: CGFloat) -> [(x: CGFloat, w: CGFloat)] {
            var x = x0
            return larghezze.map { w in defer { x += w + spazioTasti }; return (x, w) }
        }
        let funzione = lettera * quotaFunzione
        switch r {
        case 0, 1:
            let w = CGFloat(riga.count) * lettera + CGFloat(riga.count - 1) * spazioTasti
            return fila(Array(repeating: lettera, count: riga.count), da: (larghezza - w) / 2)
        case 2:
            let n = riga.count - 2
            // Sette lettere restano larghe una lettera; i cinque segni dei numeri riempiono la riga.
            let libero = larghezza - 2 * funzione - CGFloat(n + 3) * spazioTasti
            let segno = n == 7 ? lettera : libero / CGFloat(n)
            let w = CGFloat(n) * segno + CGFloat(n - 1) * spazioTasti
            return [(0, funzione)] + fila(Array(repeating: segno, count: n), da: (larghezza - w) / 2)
                + [(larghezza - funzione, funzione)]
        default:
            let invio = lettera * quotaInvio
            let fisse = CGFloat(riga.count - 2) * funzione + invio + CGFloat(riga.count - 1) * spazioTasti
            return fila(riga.map { azione in
                switch azione {
                case .spazio: larghezza - fisse
                case .invio: invio
                default: funzione
                }
            }, da: 0)
        }
    }

    // MARK: - Etichette

    private func aggiornaEtichette() {
        for (azione, vista) in tasti {
            switch azione {
            case .carattere(let c):
                vista.scrivi(etichetta(c), grande: true)
                vista.accessibilityLabel = etichetta(c)
            case .maiuscole:
                let simbolo = switch maiuscole {
                case .no: "shift"
                case .una: "shift.fill"
                case .bloccate: "capslock.fill"
                }
                vista.simbolo(simbolo)
                vista.chiaro = maiuscole != .no
                vista.accessibilityLabel = maiuscole == .bloccate ? "Blocco maiuscole" : "Maiuscole"
            case .cancella:
                vista.simbolo("delete.left")
                vista.accessibilityLabel = "Cancella"
            case .globo:
                vista.simbolo("globe")
                vista.accessibilityLabel = "Tastiera successiva"
            case .spazio:
                vista.scrivi("spazio", grande: false)
                vista.accessibilityLabel = "Spazio"
            case .invio:
                vista.scrivi(invio.etichetta, grande: false)
                vista.blu = invio.blu
                vista.accessibilityLabel = invio.etichetta
            case .nuvoletta:
                vista.accessibilityLabel = "Dettatura"
                vista.accessibilityHint = "Si detta tenendo premuto il tasto Azione"
            case .pagina(let p):
                let (testo, voce) = switch p {
                case .lettere: ("ABC", "Lettere")
                case .numeri: ("123", "Numeri")
                case .simboli: ("#+=", "Simboli")
                }
                vista.scrivi(testo, grande: false)
                vista.accessibilityLabel = voce
            }
        }
    }

    private func aggiornaNuvoletta() {
        // Mentre il telefono ascolta, la nuvoletta prende il blu dell'invio: «ti sento».
        let colore: Color = ascolto ? .blue : .primary
        nuvoletta?.rootView = AnyView(DisegnoView(nome: "nuvoletta", progresso: 1).foregroundStyle(colore))
        tasti.first { $0.azione == .nuvoletta }?.vista.accessibilityValue = ascolto ? "in ascolto" : nil
    }

    // MARK: - Tocchi

    private final class Pressione {
        var indice: Int
        var varianti: [String]?
        var scelta = 0
        var cursore = false
        var ultimoX: CGFloat
        var attesa: Timer?
        let inizio = Date()
        init(indice: Int, x: CGFloat) { self.indice = indice; ultimoX = x }
    }

    /// Il tasto sotto il dito: la riga più vicina, poi il tasto più vicino nella riga, così anche gli
    /// spazi fra i tasti contano.
    private func indice(a punto: CGPoint) -> Int? {
        guard let primo = tasti.first?.vista.frame, punto.y >= primo.minY - margineSopra else { return nil }
        func distanza(_ i: Int) -> (CGFloat, CGFloat) {
            let f = tasti[i].vista.frame
            return (max(f.minY - punto.y, punto.y - f.maxY, 0), max(f.minX - punto.x, punto.x - f.maxX, 0))
        }
        return tasti.indices.min { distanza($0) < distanza($1) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            // Due pollici veloci: il tasto premuto prima si scrive appena arriva il secondo, spazio compreso.
            for (altro, p) in pressioni where p.varianti == nil && !p.cursore {
                switch tasti[p.indice].azione {
                case .carattere, .spazio: concludi(altro, scrivi: true)
                default: break
                }
            }
            guard let i = indice(a: touch.location(in: self)) else { continue }
            let p = Pressione(indice: i, x: touch.location(in: self).x)
            pressioni[touch] = p
            UIDevice.current.playInputClick()
            aptico?.impactOccurred()
            aptico?.prepare()  // il prossimo tasto vibra subito, senza il ritardo d'avvio del motore
            tasti[i].vista.premuto = true
            switch tasti[i].azione {
            case .carattere(let c):
                fumetto.mostra(tasti[i].vista, testo: etichetta(c), largo: bounds.width)
                if varianti[c] != nil {
                    p.attesa = .scheduledTimer(withTimeInterval: attesaVarianti,
                                               repeats: false) { [weak self] _ in
                        MainActor.assumeIsolated { self?.apriVarianti(touch) }
                    }
                }
            case .cancella:
                comandi?.cancella()
                avviaCancellazione()
            case .maiuscole:
                let doppio = Date().timeIntervalSince(ultimoMaiuscole) < doppioTocco
                ultimoMaiuscole = Date()
                maiuscole = doppio ? .bloccate : maiuscole == .no ? .una : .no
            case .pagina(let nuova):
                tasti[i].vista.premuto = false
                pressioni[touch] = nil
                vaiA(nuova)
                comandi?.ricalcola()
            case .spazio:
                p.attesa = .scheduledTimer(withTimeInterval: attesaCursore, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.entraCursore(touch) }
                }
            case .nuvoletta:
                // Parte alla pressione, non al rilascio: si puo' parlare subito.
                comandi?.nuvoletta()
            default: break
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let p = pressioni[touch] else { continue }
            let punto = touch.location(in: self)
            if let elenco = p.varianti {
                p.scelta = scelte.indice(a: convert(punto, to: scelte), totale: elenco.count)
                scelte.evidenzia(p.scelta)
            } else if tasti[p.indice].azione == .spazio {
                // Il cursore parte solo tenendo premuto: un pollice che striscia sta scrivendo uno spazio.
                guard p.cursore else { continue }
                let passi = Int((punto.x - p.ultimoX) / passoCursore)
                if passi != 0 {
                    comandi?.sposta(passi)
                    p.ultimoX += CGFloat(passi) * passoCursore
                }
            } else if case .carattere = tasti[p.indice].azione,
                      Date().timeIntervalSince(p.inizio) >= attesaScivolo,
                      let i = indice(a: punto), i != p.indice, case .carattere(let c) = tasti[i].azione {
                // Tenendo il dito giù si può scivolare su un'altra lettera, come su iOS.
                tasti[p.indice].vista.premuto = false
                p.attesa?.invalidate()
                p.indice = i
                tasti[i].vista.premuto = true
                fumetto.mostra(tasti[i].vista, testo: etichetta(c), largo: bounds.width)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { concludi(touch, scrivi: true) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { concludi(touch, scrivi: false) }
    }

    private func concludi(_ touch: UITouch, scrivi: Bool) {
        guard let p = pressioni.removeValue(forKey: touch) else { return }
        p.attesa?.invalidate()
        let azione = tasti[p.indice].azione
        tasti[p.indice].vista.premuto = false
        fumetto.isHidden = true
        if let elenco = p.varianti {
            scelte.removeFromSuperview()
            if scrivi { comandi?.carattere(etichetta(elenco[p.scelta])) }
            return
        }
        if azione == .cancella { fermaCancellazione() }
        if azione == .spazio, p.cursore {
            tasti.forEach { $0.vista.alpha = 1 }
            return
        }
        if azione == .nuvoletta {
            // Tenuta premuta, si detta finche' si tiene. Un tocco breve la lascia accesa: la spegne il prossimo.
            // Anche se iOS annulla il tocco: una dettatura tenuta non deve restare accesa da sola.
            if Date().timeIntervalSince(p.inizio) >= attesaTieni { comandi?.nuvolettaLasciata() }
            return
        }
        if scrivi { esegui(azione, dalDito: true) }
    }

    /// Un tasto lasciato dal dito, o attivato da VoiceOver.
    private func esegui(_ azione: Azione, dalDito: Bool) {
        switch azione {
        case .carattere(let c): comandi?.carattere(etichetta(c))
        case .spazio: comandi?.spazio()
        case .invio: comandi?.invio()
        case .nuvoletta: comandi?.nuvoletta()
        case .globo: comandi?.globo()
        // Col dito queste agiscono già alla pressione; qui arrivano solo da VoiceOver.
        case .cancella where !dalDito: comandi?.cancella()
        case .maiuscole where !dalDito: maiuscole = maiuscole == .no ? .una : .no
        case .pagina(let nuova) where !dalDito:
            vaiA(nuova)
            comandi?.ricalcola()
        default: break
        }
    }

    private func etichetta(_ c: String) -> String {
        pagina == .lettere && maiuscole != .no ? c.uppercased() : c
    }

    private func apriVarianti(_ touch: UITouch) {
        guard let p = pressioni[touch], case .carattere(let c) = tasti[p.indice].azione,
              let elenco = varianti[c] else { return }
        fumetto.isHidden = true
        p.varianti = elenco
        p.scelta = 0
        scelte.mostra(elenco.map(etichetta), sopra: tasti[p.indice].vista, in: self)
    }

    private func entraCursore(_ touch: UITouch) {
        guard let p = pressioni[touch], !p.cursore else { return }
        p.cursore = true
        p.attesa?.invalidate()
        p.ultimoX = touch.location(in: self).x
        // Come iOS: le lettere si spengono e la tastiera fa da trackpad.
        tasti.forEach { $0.vista.alpha = $0.azione == .spazio ? 1 : 0.35 }
    }

    private func avviaCancellazione() {
        fermaCancellazione()
        cancellazione = .scheduledTimer(withTimeInterval: attesaCancella, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.raffica() }
        }
    }

    private func raffica() {
        var colpi = 0
        cancellazione = .scheduledTimer(withTimeInterval: ritmoCancella, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                colpi += 1
                if colpi <= lettereNellaRaffica {
                    self?.comandi?.cancella()
                } else if colpi % ogniQuantoUnaParola == 0 {
                    self?.comandi?.cancellaParola()
                }
            }
        }
    }

    private func fermaCancellazione() {
        cancellazione?.invalidate()
        cancellazione = nil
    }
}

// MARK: - Le viste dei tasti

private extension UIColor {
    static let tastoLettera = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white
    }
    static let tastoFunzione = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1)
            : UIColor(red: 0.68, green: 0.70, blue: 0.74, alpha: 1)
    }
    static let tastoPremuto = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0.55, alpha: 1)
            : UIColor(red: 0.82, green: 0.84, blue: 0.87, alpha: 1)
    }
}

final class VistaTasto: UIView {
    var attiva: (() -> Void)?
    var premuto = false { didSet { colora() } }
    var chiaro = false { didSet { colora() } }
    var blu = false { didSet { colora() } }
    private let funzione: Bool
    private let testo = UILabel()
    private let icona = UIImageView()

    init(funzione: Bool) {
        self.funzione = funzione
        super.init(frame: .zero)
        layer.cornerRadius = raggioTasto
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        testo.textAlignment = .center
        testo.adjustsFontSizeToFitWidth = true
        testo.minimumScaleFactor = 0.6
        icona.contentMode = .center
        icona.tintColor = .label
        addSubview(testo)
        addSubview(icona)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        colora()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non usato") }

    override func layoutSubviews() {
        super.layoutSubviews()
        testo.frame = bounds.insetBy(dx: 2, dy: 0)
        icona.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: raggioTasto).cgPath
    }

    func scrivi(_ s: String, grande: Bool) {
        testo.text = s
        testo.font = .systemFont(ofSize: grande ? 23 : 16)
        icona.image = nil
    }

    func simbolo(_ nome: String) {
        testo.text = nil
        icona.image = UIImage(systemName: nome, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
    }

    private func colora() {
        if blu {
            backgroundColor = premuto ? .tastoFunzione : .systemBlue
            testo.textColor = .white
            return
        }
        testo.textColor = .label
        if premuto {
            backgroundColor = funzione ? .tastoLettera : .tastoPremuto
        } else {
            backgroundColor = funzione && !chiaro ? .tastoFunzione : .tastoLettera
        }
    }

    override func accessibilityActivate() -> Bool {
        attiva?()
        return true
    }
}

/// La lettera ingrandita sopra il dito.
private final class Fumetto: UIView {
    private let testo = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tastoLettera
        layer.cornerRadius = 8
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        testo.font = .systemFont(ofSize: 34)
        testo.textAlignment = .center
        testo.textColor = .label
        addSubview(testo)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non usato") }

    func mostra(_ tasto: UIView, testo s: String, largo: CGFloat) {
        testo.text = s
        let w = tasto.bounds.width + 16, h = tasto.bounds.height + 10
        let x = min(max(tasto.frame.midX - w / 2, 0), largo - w)
        frame = CGRect(x: x, y: tasto.frame.minY - h + 4, width: w, height: h)
        testo.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        isHidden = false
    }
}

/// Le varianti tenendo premuto: la scelta segue il dito, la prima è già evidenziata.
private final class Scelte: UIView {
    private var celle: [UILabel] = []
    private let lato: CGFloat = 34

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tastoLettera
        layer.cornerRadius = 8
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non usato") }

    func mostra(_ elenco: [String], sopra tasto: UIView, in contenitore: UIView) {
        celle.forEach { $0.removeFromSuperview() }
        celle = elenco.map { s in
            let l = UILabel()
            l.text = s
            l.font = .systemFont(ofSize: 24)
            l.textAlignment = .center
            l.layer.cornerRadius = 6
            l.layer.masksToBounds = true
            addSubview(l)
            return l
        }
        let w = CGFloat(elenco.count) * lato + 8, h = tasto.bounds.height + 8
        // A destra della tastiera le varianti si aprono verso sinistra, come su iOS.
        let x = tasto.frame.midX > contenitore.bounds.midX ? tasto.frame.maxX - w + 4 : tasto.frame.minX - 4
        frame = CGRect(x: min(max(x, 0), contenitore.bounds.width - w), y: tasto.frame.minY - h - 2,
                       width: w, height: h)
        for (i, l) in celle.enumerated() {
            l.frame = CGRect(x: 4 + CGFloat(i) * lato, y: 4, width: lato, height: h - 8)
        }
        contenitore.addSubview(self)
        evidenzia(0)
    }

    func indice(a punto: CGPoint, totale: Int) -> Int {
        min(max(Int((punto.x - 4) / lato), 0), totale - 1)
    }

    func evidenzia(_ i: Int) {
        for (n, l) in celle.enumerated() {
            l.backgroundColor = n == i ? .systemBlue : .clear
            l.textColor = n == i ? .white : .label
        }
    }
}
