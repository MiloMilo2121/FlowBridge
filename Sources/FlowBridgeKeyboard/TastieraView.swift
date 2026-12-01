import SwiftUI

/// Cio' che la tastiera mostra; lo aggiorna `KeyboardViewController`.
@MainActor @Observable
final class StatoTastiera {
    var anteprima = ""
    var puoiInserire = false
    var mostraGlobo = true
    /// «Detta» toccato: la riga di anteprima spiega come si detta.
    var aiuto = false
}

/// La tastiera nello stile della carta: due righe di anteprima dal vivo, poi globo,
/// Inserisci, Detta, Invia, Cancella.
struct TastieraView: View {
    let stato: StatoTastiera
    let globo: () -> Void
    let inserisci: () -> Void
    let invia: () -> Void
    let cancella: () -> Void

    private static let aiuto = "Tieni premuto il tasto Azione e parla: il testo arriva qui."
    private static let vuota = "Qui compare la dettatura, mentre parli."

    var body: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
            Text(stato.aiuto ? Self.aiuto : stato.anteprima.isEmpty ? Self.vuota : stato.anteprima)
                .font(.lettura(Carta.Testo.s))
                .foregroundStyle(stato.anteprima.isEmpty || stato.aiuto
                                 ? Carta.noteTesto : Carta.inchiostro)
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)

            HStack(spacing: Carta.Spazio.s2) {
                // shortcut: niente globo disegnato e niente elenco delle tastiere tenendo premuto;
                // un tocco passa alla tastiera successiva.
                if stato.mostraGlobo {
                    Button("ABC", action: globo).buttonStyle(Tasto())
                        .accessibilityLabel("Tastiera successiva")
                }
                Button("Inserisci", action: inserisci).buttonStyle(Tasto())
                    .disabled(!stato.puoiInserire)
                    .accessibilityHint("Inserisce l'ultima dettatura")
                Button {
                    // L'estensione non ha il microfono: la dettatura parte dal tasto Azione.
                    stato.aiuto.toggle()
                } label: {
                    HStack(spacing: Carta.Spazio.s1) {
                        DisegnoView(nome: "nuvoletta", progresso: 1).frame(width: 20, height: 20)
                        Text("Detta")
                    }
                }
                .buttonStyle(Tasto(pieno: true))
                Button("Invia", action: invia).buttonStyle(Tasto())
                    .disabled(!stato.puoiInserire)
                    .accessibilityHint("Inserisce l'ultima dettatura e va a capo")
                Button("Cancella", action: cancella).buttonStyle(Tasto())
                    .accessibilityLabel("Cancella indietro")
            }
        }
        .padding(.horizontal, Carta.Spazio.s3)
        .padding(.vertical, Carta.Spazio.s2)
        .background(Carta.carta)
    }
}

/// Un tasto: carta chiara con il bordo, o pieno per «Detta». Alto almeno 44 pt.
private struct Tasto: ButtonStyle {
    var pieno = false
    @Environment(\.isEnabled) private var attivo

    func makeBody(configuration: Configuration) -> some View {
        let forma = RoundedRectangle(cornerRadius: Carta.Raggio.m, style: .continuous)
        return configuration.label
            .font(.titolo(Carta.Testo.s))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(pieno ? Carta.suAccento : Carta.inchiostro)
            .padding(.horizontal, Carta.Spazio.s2)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(pieno ? (configuration.isPressed ? Carta.accentoPremuto : Carta.accento)
                              : (configuration.isPressed ? Carta.carta3 : Carta.luce), in: forma)
            .overlay { if !pieno { forma.strokeBorder(Carta.linea, lineWidth: 1) } }
            .opacity(attivo ? 1 : 0.4)
            .contentShape(forma)
    }
}
