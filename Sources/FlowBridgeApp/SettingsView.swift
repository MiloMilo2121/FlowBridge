import FlowBridgeShared
import SwiftUI

/// Calendario, tastiera, informazioni e, in fondo, le chiavi dei fornitori.
// scorciatoia: le chiavi stanno sul telefono finche' non c'e' il server con i gettoni (decision-37).
struct SettingsView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @AppStorage(CloudEngine.testoMentreParliKey) private var testoMentreParli = true
    @AppStorage(FlowBridgeCoordinator.tempiKey) private var tempi = ""
    @AppStorage(FlowBridgeConstants.provaMicrofonoKey, store: UserDefaults(suiteName: FlowBridgeConstants.appGroupIdentifier))
    private var provaMicrofono = false
    @AppStorage(FlowBridgeConstants.provaMicrofonoEsitoKey, store: UserDefaults(suiteName: FlowBridgeConstants.appGroupIdentifier))
    private var provaEsito = ""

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
                GruppoCalendario()
                gruppo("Dettatura") {
                    Toggle(isOn: $testoMentreParli) {
                        Text("Scrivi mentre parlo").font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.inchiostro)
                    }
                    .tint(Carta.accento)
                    .frame(minHeight: 44)
                    Text("Le parole compaiono nel campo mentre le dici. Spento, il testo arriva tutto alla fine.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                gruppo("Tastiera") {
                    Text("Impostazioni → Generali → Tastiera → Tastiere → Aggiungi → FlowBridge, poi consenti l'accesso completo.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.testo)
                    Button("Apri Impostazioni") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(StilePillola())
                }
                gruppo("Informazioni") {
                    Text("FlowBridge \(Self.versione)").font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    if !tempi.isEmpty {
                        Text("Ultima dettatura: \(tempi)").font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    }
                }
                // Le chiavi stanno in fondo: si incollano una volta e non si guardano piu'.
                VStack(alignment: .leading, spacing: Carta.Spazio.s4) {
                    Maiuscoletto(testo: "Avanzate")
                    CampoChiave(titolo: "Dettatura", fornitore: "AssemblyAI, server in UE", chiave: .dictation)
                    CampoChiave(titolo: "Riunioni", fornitore: "ElevenLabs Scribe v3", chiave: .meetings)
                    CampoChiave(titolo: "Archivio", fornitore: "Indirizzo del server", chiave: .archivioIndirizzo)
                    CampoChiave(titolo: "Gettone dell'archivio", fornitore: "Con l'archivio le riunioni le trascrive il Mac",
                                chiave: .archivio)
                    Text("Le chiavi restano nel portachiavi di questo iPhone.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                    Toggle(isOn: $provaMicrofono) {
                        Text("Prova: la tastiera registra da sola").font(.lettura(Carta.Testo.base))
                            .foregroundStyle(Carta.inchiostro)
                    }
                    .tint(Carta.accento)
                    .frame(minHeight: 44)
                    Text("Acceso, il prossimo tocco sul tasto della dettatura non detta: registra cinque secondi nella tastiera e dice cosa è arrivato. Poi si spegne da solo. Niente va in rete."
                         + (provaEsito.isEmpty ? "" : "\nUltima prova: \(provaEsito)"))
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
                Toggle(isOn: $nomi) {
                    Text("Usa le riunioni di oggi per scrivere bene i nomi").font(.lettura(Carta.Testo.base))
                        .foregroundStyle(Carta.inchiostro)
                }
                .tint(Carta.accento)
                .frame(minHeight: 44)
                .onChange(of: nomi) { Calendario.aggiornaContesto() }
                Text("Titoli e nomi dei partecipanti vanno al motore della dettatura insieme all'audio. Mai gli indirizzi di posta.")
                    .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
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
