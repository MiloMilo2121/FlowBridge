// I token della carta (grafite su carta calda, la sabbia come unica nota calda).
// Copia per iOS di `Token/Carta.swift` di FlowBridge per Mac: stessi nomi e valori,
// cambia solo cio' che e' AppKit. Se cambia la', si ricopia qui.

import CoreText
import SwiftUI
import UIKit

public enum Carta {
    // MARK: Colori

    private static func c(_ chiaro: UInt32, _ scuro: UInt32,
                          alphaChiaro: CGFloat = 1, alphaScuro: CGFloat = 1) -> Color {
        Color(UIColor { tratti in
            tratti.userInterfaceStyle == .dark
                ? rgb(scuro, alphaScuro)
                : rgb(chiaro, alphaChiaro)
        })
    }

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    // carta
    public static let carta = c(0xF5F3EE, 0x1A1917)
    public static let carta2 = c(0xECE9E2, 0x23221F)
    public static let carta3 = c(0xE4E0D6, 0x2B2926)
    public static let luce = c(0xFAF8F4, 0x2B2926)

    // inchiostro
    public static let inchiostro = c(0x1C1B19, 0xF1EEE8)
    public static let testo = c(0x4D4A45, 0xBDB8AF)
    public static let note = c(0x7D7972, 0x8E897F)
    public static let noteTesto = c(0x6E6A63, 0x8E897F)

    // accento
    public static let accento = c(0x3B3833, 0xE8E3DA)
    public static let accentoPremuto = c(0x161513, 0xFFFFFF)
    public static let suAccento = c(0xFFFFFF, 0x1A1917)

    // sabbia: solo stato attivo e parole corrette dal dizionario
    public static let sabbia = c(0xA08868, 0xB39B78)
    public static let sabbiaTesto = c(0x7A6346, 0xB39B78)
    public static let sabbiaVelo = c(0xA08868, 0xB39B78, alphaChiaro: 0.14, alphaScuro: 0.16)

    // linee
    public static let linea = c(0x1C1B19, 0xF1EEE8, alphaChiaro: 0.12, alphaScuro: 0.14)
    public static let lineaMorbida = c(0x1C1B19, 0xF1EEE8, alphaChiaro: 0.07, alphaScuro: 0.08)
    public static let lineaForte = c(0x3B3833, 0xE8E3DA, alphaChiaro: 0.35, alphaScuro: 0.35)

    // stati: solo dove vogliono dire qualcosa
    public static let ok = c(0x4A8F5E, 0x6DAF80)
    public static let okTesto = c(0x3F7A50, 0x6DAF80)
    public static let errore = c(0xB3422F, 0xD8644F)
    public static let erroreVelo = c(0xB3422F, 0xD8644F, alphaChiaro: 0.08, alphaScuro: 0.10)

    // MARK: Spazi (multipli di 4)

    public enum Spazio {
        public static let s1: CGFloat = 4
        public static let s2: CGFloat = 8
        public static let s3: CGFloat = 12
        public static let s4: CGFloat = 16
        public static let s5: CGFloat = 20
        public static let s6: CGFloat = 24
        public static let s8: CGFloat = 32
        public static let s10: CGFloat = 40
        public static let s12: CGFloat = 48
    }

    // MARK: Raggi

    public enum Raggio {
        public static let s: CGFloat = 6      // etichette, tasti piccoli
        public static let m: CGFloat = 10     // campi, righe
        public static let l: CGFloat = 14     // schede
        public static let xl: CGFloat = 16    // pannelli, finestre, widget
        public static let pillola: CGFloat = 999
    }

    // MARK: Testo

    public enum Testo {
        public static let xl: CGFloat = 40        // tempo grande in registrazione
        public static let l: CGFloat = 28         // titolo di schermata
        public static let m: CGFloat = 20         // titolo di sezione
        public static let base: CGFloat = 16      // da leggere
        public static let s: CGFloat = 14         // secondario
        public static let etichetta: CGFloat = 12 // DM Mono, maiuscolo
        public static let interlinea: CGFloat = 1.55
    }

    // MARK: Ombre

    /// Uno strato d'ombra. SwiftUI non ha lo `spread` di CSS (le ombre di
    /// token.css hanno spread negativo): i valori sono scelti a occhio per
    /// ottenere lo stesso peso, non convertiti alla lettera.
    public struct Ombra: Sendable {
        public let colore: Color
        public let raggio: CGFloat
        public let y: CGFloat
    }

    private static func inchiostroOmbra(_ chiaro: CGFloat, _ scuro: CGFloat) -> Color {
        c(0x1C1B19, 0x000000, alphaChiaro: chiaro, alphaScuro: scuro)
    }

    public static let ombraS = [Ombra(colore: inchiostroOmbra(0.15, 0.5), raggio: 3, y: 2)]
    public static let ombraScheda = [
        Ombra(colore: inchiostroOmbra(0.22, 0.45), raggio: 9, y: 8),
        Ombra(colore: inchiostroOmbra(0.12, 0.35), raggio: 3, y: 2),
    ]
    public static let ombraAlza = [Ombra(colore: inchiostroOmbra(0.22, 0.45), raggio: 11, y: 10)]
    public static let ombraIsola = [
        Ombra(colore: inchiostroOmbra(0.28, 0.55), raggio: 13, y: 12),
        Ombra(colore: inchiostroOmbra(0.14, 0.4), raggio: 4, y: 2),
    ]
    public static let ombraPulsante = [Ombra(colore: inchiostroOmbra(0.30, 0.5), raggio: 8, y: 5)]

    // MARK: Movimento

    public enum Moto {
        public static let entraDurata = 0.28
        public static let entraY: CGFloat = 16
        public static let trattoBreve = 0.6
        public static let trattoNormale = 0.75
        public static let trattoLungo = 0.9
        /// Ritardo fra un gesto e il successivo.
        public static let passo = 0.16
        public static let veloceDurata = 0.2
        public static let respiroDurata = 2.4
        /// La proposta di registrare sparisce da sola.
        public static let propostaDurata = 15.0

        public static let entra = Animation.timingCurve(0.16, 1, 0.3, 1, duration: entraDurata)
        public static let veloce = Animation.easeOut(duration: veloceDurata)
        public static let respiro = Animation.easeInOut(duration: respiroDurata).repeatForever(autoreverses: true)

        public static func tratto(_ durata: Double = trattoNormale) -> Animation {
            .timingCurve(0.45, 0, 0.2, 1, duration: durata)
        }
    }

    // MARK: Grana

    /// La grana della carta (`grain.png` del design system), letta una volta.
    /// Il lato e' in punti: 400 px a 200 pt e' una grana fine, come sul sito.
    public static let grana: Image? = {
        guard let url = Risorse.url("grana", "png"),
              let dati = try? Data(contentsOf: url),
              let immagine = UIImage(data: dati, scale: 2) else { return nil }
        return Image(uiImage: immagine)
    }()
    public static let granaChiaro = 0.5
    public static let granaNight = 0.3

    // MARK: Font

    private static let famigliaArchivo = "Archivo"
    private static let nomeMono = "DMMono-Medium"
    private static let fileFont = ["Archivo", "DMMono-Medium"]

    /// Registra Archivo e DM Mono (risorse del target) una volta sola.
    public static func registraFont() { _ = registrati }

    private static let registrati: Bool = {
        for nome in fileFont {
            guard let url = Risorse.url(nome, "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    static func archivo(_ size: CGFloat, _ peso: Font.Weight) -> Font {
        registraFont()
        let c = !UIFont.fontNames(forFamilyName: famigliaArchivo).isEmpty
        return c ? .custom(famigliaArchivo, size: size).weight(peso) : .system(size: size, weight: peso)
    }

    static func mono(_ size: CGFloat) -> Font {
        registraFont()
        return UIFont(name: nomeMono, size: size) != nil
            ? .custom(nomeMono, size: size)
            : .system(size: size, weight: .medium, design: .monospaced)
    }
}

public extension Font {
    /// Archivo 600: titoli.
    static func titolo(_ size: CGFloat) -> Font { Carta.archivo(size, .semibold) }
    /// Archivo 400: testo da leggere.
    static func lettura(_ size: CGFloat) -> Font { Carta.archivo(size, .regular) }
    /// DM Mono 500: tempi, durate, contatori, date, etichette.
    static func mono(_ size: CGFloat) -> Font { Carta.mono(size) }
}

public extension View {
    /// Applica gli strati d'ombra di un token (`Carta.ombraScheda`, ...).
    func ombra(_ strati: [Carta.Ombra]) -> some View {
        strati.reduce(AnyView(self)) { vista, o in
            AnyView(vista.shadow(color: o.colore, radius: o.raggio, x: 0, y: o.y))
        }
    }
}

/// Le risorse sono copiate in ogni target che le usa (app, widget, tastiera): Bundle.main e' il suo.
enum Risorse {
    static func url(_ nome: String, _ estensione: String) -> URL? {
        Bundle.main.url(forResource: nome, withExtension: estensione)
    }
}
