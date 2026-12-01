import FlowBridgeShared
import SwiftUI

/// Le due chiavi dei fornitori e, quando ce ne sono, le registrazioni da trascrivere.
// scorciatoia: le chiavi stanno sul telefono finche' non c'e' il server con i gettoni (decision-37).
struct SettingsView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                Text("Impostazioni").font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                if !coordinator.unrecoveredDictations.isEmpty {
                    NavigationLink { UnrecoveredDictationsView() } label: {
                        HStack {
                            DisegnoView(nome: "attenzione").frame(width: 18, height: 18)
                            Text("Registrazioni da trascrivere").font(.titolo(Carta.Testo.base))
                            Spacer()
                            Text("\(coordinator.unrecoveredDictations.count)").font(.mono(Carta.Testo.s))
                        }
                        .foregroundStyle(Carta.inchiostro)
                        .scheda()
                    }
                }
                // Le chiavi stanno in fondo: si incollano una volta e non si guardano piu'.
                VStack(alignment: .leading, spacing: Carta.Spazio.s4) {
                    Maiuscoletto(testo: "Avanzate")
                    CampoChiave(titolo: "Dettatura", fornitore: "AssemblyAI, server in UE", chiave: .dictation)
                    CampoChiave(titolo: "Riunioni", fornitore: "ElevenLabs Scribe v3", chiave: .meetings)
                    Text("Le chiavi restano nel portachiavi di questo iPhone.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                .padding(.top, Carta.Spazio.s8)
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { coordinator.refreshUnrecoveredDictations() }
    }
}

private struct CampoChiave: View {
    let titolo: String
    let fornitore: String
    let chiave: KeychainStore.Key
    @State private var valore = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
            Maiuscoletto(testo: titolo)
            SecureField("Incolla la chiave", text: $valore)
                .font(.mono(Carta.Testo.s))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(Carta.Spazio.s3)
                .frame(minHeight: 44)
                .background(Carta.luce, in: RoundedRectangle(cornerRadius: Carta.Raggio.m))
                .overlay { RoundedRectangle(cornerRadius: Carta.Raggio.m).strokeBorder(Carta.linea, lineWidth: 1) }
                // Salva a ogni modifica: una chiave incollata non si perde chiudendo la scheda.
                .onChange(of: valore) { _, nuovo in KeychainStore.save(nuovo, for: chiave) }
            Text(fornitore).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
        }
        .onAppear { valore = KeychainStore.load(chiave) ?? "" }
    }
}
