import FlowBridgeShared
import SwiftUI

/// Calendario, tastiera, informazioni e, in fondo, le chiavi dei fornitori.
// scorciatoia: le chiavi stanno sul telefono finche' non c'e' il server con i gettoni (decision-37).
struct SettingsView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @AppStorage(FlowBridgeConstants.testoMentreParliKey, store: UserDefaults(suiteName: FlowBridgeConstants.appGroupIdentifier))
    private var testoMentreParli = true
    @AppStorage(FlowBridgeCoordinator.tempiKey) private var tempi = ""
    @ScaledMetric(relativeTo: .footnote) private var iconaAvviso: CGFloat = 16

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                Text("Impostazioni").font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                if !coordinator.unrecoveredDictations.isEmpty {
                    NavigationLink { UnrecoveredDictationsView() } label: {
                        HStack {
                            DisegnoView(nome: "attenzione").frame(width: iconaAvviso, height: iconaAvviso)
                            Text("Registrazioni da trascrivere").font(.titolo(Carta.Testo.base))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Text("\(coordinator.unrecoveredDictations.count)").font(.mono(Carta.Testo.s))
                        }
                        .foregroundStyle(Carta.inchiostro)
                        .scheda()
                    }
                }
                GruppoCalendario()
                gruppo("Dettatura") {
                    VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                        Toggle(isOn: $testoMentreParli) {
                            Text("Scrivi mentre parlo").font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.inchiostro)
                        }
                        .tint(Carta.accento)
                        .frame(minHeight: 44)
                        Text("Le parole compaiono nel campo mentre le dici. Spento, il testo arriva tutto alla fine.")
                            .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    }
                }
                gruppo("Tastiera") {
                    VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                        ForEach(Self.passiTastiera, id: \.self) {
                            Text($0).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.testo)
                        }
                    }
                    Button("Apri le Impostazioni di iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(StilePillola())
                }
                // Le chiavi stanno in fondo: si incollano una volta e non si guardano piu'.
                gruppo("Avanzate") {
                    VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                        CampoChiave(titolo: "Chiave della dettatura", fornitore: "AssemblyAI, server in UE", chiave: .dictation)
                        CampoChiave(titolo: "Chiave delle riunioni", fornitore: "ElevenLabs Scribe v3", chiave: .meetings)
                        CampoChiave(titolo: "Indirizzo dell'archivio", fornitore: "Il server condiviso con il Mac",
                                    chiave: .archivioIndirizzo)
                        CampoChiave(titolo: "Gettone dell'archivio", fornitore: "Con l'archivio le riunioni le trascrive il Mac",
                                    chiave: .archivio)
                    }
                    Text("Le chiavi restano nel portachiavi di questo iPhone.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                gruppo("Informazioni") {
                    Text("FlowBridge \(Self.versione)").font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    if !tempi.isEmpty {
                        Text("Ultima dettatura: \(tempi)").font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    }
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { coordinator.refreshUnrecoveredDictations() }
    }

    private static let passiTastiera = [
        "1. Impostazioni → Generali → Tastiera",
        "2. Tastiere → Aggiungi nuova tastiera → FlowBridge",
        "3. Tocca FlowBridge e consenti l'accesso completo",
    ]

    private static var versione: String {
        let info = Bundle.main.infoDictionary
        let numero = info?["CFBundleShortVersionString"] as? String ?? "?"
        return "\(numero) (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

@MainActor
private func gruppo<Contenuto: View>(_ titolo: String, @ViewBuilder _ contenuto: () -> Contenuto) -> some View {
    VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
        Maiuscoletto(testo: titolo)
        VStack(alignment: .leading, spacing: Carta.Spazio.s3) { contenuto() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scheda()
    }
}

/// L'avviso «Registro?» un minuto prima delle riunioni di persona.
private struct GruppoCalendario: View {
    @State private var attivo = Calendario.avvisoAttivo
    @State private var autorizzato = Calendario.autorizzato
    @AppStorage(Calendario.contestoAttivoKey) private var nomi = false

    var body: some View {
        gruppo("Calendario") {
            if autorizzato {
                VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                    Toggle(isOn: $attivo) {
                        Text("Avvisami un minuto prima delle riunioni").font(.lettura(Carta.Testo.base))
                            .foregroundStyle(Carta.inchiostro)
                    }
                    .tint(Carta.accento)
                    .frame(minHeight: 44)
                    .onChange(of: attivo) { _, nuovo in
                        Calendario.avvisoAttivo = nuovo
                        Task { await Calendario.programmaAvvisi() }
                    }
                    Text("Le riunioni con un link di videochiamata le registra il Mac.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                Rectangle().fill(Carta.linea).frame(height: 1)
                VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                    Toggle(isOn: $nomi) {
                        Text("Usa le riunioni di oggi per scrivere bene i nomi").font(.lettura(Carta.Testo.base))
                            .foregroundStyle(Carta.inchiostro)
                    }
                    .tint(Carta.accento)
                    .frame(minHeight: 44)
                    .onChange(of: nomi) { Calendario.aggiornaContesto() }
                    Text("Titoli e nomi dei partecipanti vanno al motore della dettatura insieme all'audio. Mai gli indirizzi di posta.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
            } else {
                Text("Per vedere la prossima riunione e farti chiedere se registrarla.")
                    .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.testo)
                Button("Consenti il calendario") {
                    Task {
                        autorizzato = await Calendario.chiediAccesso()
                        attivo = Calendario.avvisoAttivo
                    }
                }
                .buttonStyle(StilePillola())
            }
        }
    }
}

private struct CampoChiave: View {
    let titolo: String
    let fornitore: String
    let chiave: KeychainStore.Key
    @State private var valore = ""
    @FocusState private var fuoco: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
            Text(titolo).font(.titolo(Carta.Testo.s)).foregroundStyle(Carta.inchiostro)
            SecureField("Incolla la chiave", text: $valore)
                .focused($fuoco)
                .font(.mono(Carta.Testo.s))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(Carta.Spazio.s3)
                .frame(minHeight: 44)
                .background(Carta.carta, in: RoundedRectangle(cornerRadius: Carta.Raggio.m))
                .overlay { RoundedRectangle(cornerRadius: Carta.Raggio.m).strokeBorder(Carta.linea, lineWidth: 1) }
                // Anche il bordo del campo lo apre, non solo il testo.
                .contentShape(Rectangle())
                .onTapGesture { fuoco = true }
                // Salva a ogni modifica: una chiave incollata non si perde chiudendo la scheda.
                .onChange(of: valore) { _, nuovo in KeychainStore.save(nuovo, for: chiave) }
            Text(fornitore).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
        }
        .onAppear { valore = KeychainStore.load(chiave) ?? "" }
    }
}
