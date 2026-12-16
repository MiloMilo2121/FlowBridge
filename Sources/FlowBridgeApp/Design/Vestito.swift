import FlowBridgeShared
import SwiftUI
import UIKit

// Le ricette della carta, come `Interfaccia/Vestito.swift` del Mac: scheda,
// etichetta, pillola, Copia. I token stanno in `Carta.swift`.

extension View {
    func scheda(imbottitura: CGFloat = Carta.Spazio.s4, raggio: CGFloat = Carta.Raggio.l) -> some View {
        let forma = RoundedRectangle(cornerRadius: raggio, style: .continuous)
        return padding(imbottitura)
            .background(Carta.luce, in: forma)
            .overlay { forma.strokeBorder(Carta.linea, lineWidth: 1) }
    }

    /// Il fondo di ogni schermata: carta con la grana.
    func suCarta() -> some View {
        background { ZStack { Carta.carta; Grana() }.ignoresSafeArea() }
    }
}

/// La grana della carta, ripetuta; piu' leggera sul night.
struct Grana: View {
    @Environment(\.colorScheme) private var schema
    var body: some View {
        if let grana = Carta.grana {
            grana.resizable(resizingMode: .tile)
                .opacity(schema == .dark ? Carta.granaNight : Carta.granaChiaro)
                .blendMode(schema == .dark ? .screen : .multiply)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Maiuscoletto mono: «OGGI», «VOCE 1».
struct Maiuscoletto: View {
    let testo: String
    var colore: Color = Carta.noteTesto
    var body: some View {
        Text(testo.uppercased()).font(.mono(Carta.Testo.etichetta)).kerning(1).foregroundStyle(colore)
    }
}

/// Il pulsante a pillola con bordo («Copia», «Condividi»); in rosso per «Elimina».
struct StilePillola: ButtonStyle {
    var colore: Color = Carta.inchiostro
    @Environment(\.isEnabled) private var attivo

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.titolo(Carta.Testo.s))
            .foregroundStyle(colore)
            .padding(.horizontal, Carta.Spazio.s4)
            .frame(minHeight: 44)
            // Il fondo della carta, non quello della scheda: dentro una scheda al buio la pillola sparirebbe.
            .background(Carta.carta, in: Capsule())
            .overlay { Capsule().strokeBorder(Carta.linea, lineWidth: 1) }
            .contentShape(Capsule())
            .opacity(Carta.opacita(premuto: configuration.isPressed, attivo: attivo))
    }
}

/// Il pulsante pieno, l'azione principale.
struct StilePieno: ButtonStyle {
    @Environment(\.isEnabled) private var attivo

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.titolo(Carta.Testo.base))
            .foregroundStyle(Carta.suAccento)
            .padding(.horizontal, Carta.Spazio.s6)
            .frame(minHeight: 48)
            .background(configuration.isPressed ? Carta.accentoPremuto : Carta.accento, in: Capsule())
            .ombra(Carta.ombraPulsante)
            .opacity(attivo ? 1 : Carta.spento)
    }
}

/// «Copia» che per un attimo diventa «Copiato» con la spunta: si vede che e' andata.
struct PulsanteCopia: View {
    let testo: String
    /// Pieno e largo nel dettaglio di una riunione, dove Copia e' l'azione principale.
    var pieno = false
    @State private var fatto = false
    private static let durata: Duration = .seconds(1.6)

    var body: some View {
        if pieno { bottone.buttonStyle(StilePieno()) } else { bottone.buttonStyle(StilePillola()) }
    }

    private var bottone: some View {
        Button {
            UIPasteboard.general.string = testo
            HapticPlayer.transcriptReady()
            withAnimation(Carta.Moto.veloce) { fatto = true }
            UIAccessibility.post(notification: .announcement, argument: "Copiato")
            Task {
                try? await Task.sleep(for: Self.durata)
                withAnimation(Carta.Moto.veloce) { fatto = false }
            }
        } label: {
            HStack(spacing: Carta.Spazio.s1) {
                if fatto { DisegnoView(nome: "spunta").frame(width: 14, height: 14) }
                Text(fatto ? "Copiato" : "Copia")
            }
            .frame(maxWidth: pieno ? .infinity : nil)
        }
    }
}

/// Un disegnino con una frase, per le liste vuote.
struct Vuoto: View {
    let frase: String
    var body: some View {
        VStack(spacing: Carta.Spazio.s3) {
            DisegnoView(nome: "foglio-vuoto").frame(width: 48, height: 48).foregroundStyle(Carta.accento)
            Text(frase).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Carta.Spazio.s8)
    }
}

extension Carta {
    /// Un pulsante che non risponde si vede: senza, «Ferma» mentre trascrive sembra rotto.
    static let spento: Double = 0.4
    /// Premuto la pillola si schiarisce: in scuro carta3 e luce coincidono e non si vedrebbe niente.
    static func opacita(premuto: Bool, attivo: Bool) -> Double { attivo ? (premuto ? 0.6 : 1) : spento }
}

enum Quando {
    private static let ora: DateFormatter = formatter("HH:mm")
    private static let giorno: DateFormatter = formatter("EEE d MMM")

    private static func formatter(_ formato: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = formato
        return f
    }

    static func ora(_ d: Date) -> String { ora.string(from: d) }

    /// «Oggi», «Ieri», «lun 30 nov».
    static func giorno(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "Oggi" }
        if c.isDateInYesterday(d) { return "Ieri" }
        return giorno.string(from: d)
    }

    /// «42 min», «1 h 05».
    static func durata(_ secondi: TimeInterval) -> String {
        let minuti = max(1, Int((secondi / 60).rounded()))
        return minuti < 60 ? "\(minuti) min" : String(format: "%d h %02d", minuti / 60, minuti % 60)
    }

    /// «12:34» o «1:02:34», per il tempo che scorre.
    static func cronometro(_ secondi: TimeInterval) -> String {
        let s = Int(secondi)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

extension TranscriptRecord {
    /// Riunioni registrate nell'app, e le registrazioni recuperate dopo un crash.
    // scorciatoia: un recupero non sa se era una dettatura; finisce fra le riunioni, che sono le lunghe.
    var isMeeting: Bool { source == .meeting || source == .recovered }

    var titolo: String { title ?? "Riunione delle \(Quando.ora(createdAt))" }
}
