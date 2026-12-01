import FlowBridgeShared
import SwiftUI

/// Il primo avvio in tre passi: microfono, calendario, tasto Azione. Ogni permesso si chiede al
/// tocco, con «Più tardi» per saltarlo: nessun muro.
struct OnboardingView: View {
    let onFinished: () -> Void

    @State private var page = 0
    private static let passi = 3

    var body: some View {
        TabView(selection: $page) {
            passo(0, disegno: "microfono", titolo: "Per registrare le riunioni",
                  testo: "Apri FlowBridge, premi Registra e appoggia il telefono sul tavolo. Registra fino a due ore, anche a schermo bloccato.",
                  azione: "Consenti il microfono") {
                _ = await FlowBridgeCoordinator.shared.requestMicrophonePermission()
            }
            passo(1, disegno: "calendario", titolo: "Ti avviso prima delle riunioni",
                  testo: "Un minuto prima di una riunione di persona ti chiedo se registrarla. Quelle in videochiamata le registra il Mac.",
                  azione: "Consenti il calendario") {
                _ = await Calendario.chiediAccesso()
            }
            passo(2, disegno: "nuvoletta", titolo: "Tienilo premuto per dettare",
                  testo: "Impostazioni → Tasto Azione → Controlli → FlowBridge. Premi, parla, rilascia: il testo è negli appunti.",
                  azione: "Inizia", saltabile: false) {}
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .suCarta()
        .interactiveDismissDisabled()
    }

    private func passo(_ indice: Int, disegno: String, titolo: String, testo: String, azione: String,
                       saltabile: Bool = true, consenti: @escaping () async -> Void) -> some View {
        VStack(spacing: Carta.Spazio.s6) {
            VStack(spacing: Carta.Spazio.s2) {
                Maiuscoletto(testo: "\(indice + 1) di \(Self.passi)")
                HStack(spacing: Carta.Spazio.s2) {
                    ForEach(0..<Self.passi, id: \.self) { n in
                        Circle().fill(n == indice ? Carta.accento : Carta.linea).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(.top, Carta.Spazio.s8)
            Spacer()
            DisegnoView(nome: disegno).frame(width: 160, height: 160).foregroundStyle(Carta.accento)
            Text(titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                .multilineTextAlignment(.center)
            Text(testo).font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.testo)
                .multilineTextAlignment(.center)
            Spacer()
            VStack(spacing: Carta.Spazio.s2) {
                Button {
                    Task {
                        await consenti()
                        avanti(da: indice)
                    }
                } label: { Text(azione).frame(maxWidth: .infinity) }
                .buttonStyle(StilePieno())
                Button("Più tardi") { avanti(da: indice) }
                    .font(.titolo(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    .frame(minHeight: 44)
                    .opacity(saltabile ? 1 : 0)
                    .disabled(!saltabile)
            }
            .padding(.bottom, Carta.Spazio.s8)
        }
        .padding(.horizontal, Carta.Spazio.s6)
        .tag(indice)
    }

    private func avanti(da indice: Int) {
        guard indice + 1 < Self.passi else { return finish() }
        withAnimation(Carta.Moto.entra) { page = indice + 1 }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: FlowBridgeConstants.onboardingCompletedKey)
        onFinished()
    }
}
