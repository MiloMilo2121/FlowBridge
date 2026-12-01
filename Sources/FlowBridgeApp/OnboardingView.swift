import FlowBridgeShared
import SwiftUI

/// Il primo avvio in due passi: il microfono, poi il tasto Azione. Il permesso
/// del microfono si chiede al tocco, non con un muro.
struct OnboardingView: View {
    let onFinished: () -> Void

    @State private var page = 0

    var body: some View {
        TabView(selection: $page) {
            passo(disegno: "microfono", titolo: "Per registrare le riunioni",
                  testo: "Apri FlowBridge, premi Registra e appoggia il telefono sul tavolo. Registra fino a due ore, anche a schermo bloccato.") {
                Button {
                    Task {
                        _ = await FlowBridgeCoordinator.shared.requestMicrophonePermission()
                        withAnimation(Carta.Moto.entra) { page = 1 }
                    }
                } label: { Text("Consenti il microfono").frame(maxWidth: .infinity) }
                .buttonStyle(StilePieno())
            }
            .tag(0)

            passo(disegno: "nuvoletta", titolo: "Tienilo premuto per dettare",
                  testo: "Impostazioni → Tasto Azione → Controlli → FlowBridge. Premi, parla, rilascia: il testo è negli appunti.") {
                Button(action: finish) { Text("Inizia").frame(maxWidth: .infinity) }
                    .buttonStyle(StilePieno())
            }
            .tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .suCarta()
        .interactiveDismissDisabled()
    }

    private func passo(disegno: String, titolo: String, testo: String,
                       @ViewBuilder azione: () -> some View) -> some View {
        VStack(spacing: Carta.Spazio.s6) {
            Spacer()
            DisegnoView(nome: disegno).frame(width: 96, height: 96).foregroundStyle(Carta.accento)
            Text(titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                .multilineTextAlignment(.center)
            Text(testo).font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.testo)
                .multilineTextAlignment(.center)
            Spacer()
            azione().padding(.bottom, Carta.Spazio.s12)
        }
        .padding(Carta.Spazio.s6)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: FlowBridgeConstants.onboardingCompletedKey)
        onFinished()
    }
}
