import EventKit
import FlowBridgeShared
import SwiftUI

/// Una schermata sola, la Home: si registra, si vedono le riunioni di oggi e le ultime
/// dettature, e da li' gli elenchi completi e le impostazioni. Mentre una riunione registra,
/// la registrazione copre tutto lo schermo.
struct ContentView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @State private var entries: [TranscriptHistoryStore.Entry] = []

    var body: some View {
        NavigationStack(path: $percorso) {
            OggiView(entries: entries).navigationDestination(for: String.self, destination: schermata)
        }
            .tint(Carta.accento)
            .task(id: coordinator.historyRevision) {
                entries = await coordinator.history?.all() ?? []
            }
            // Anche una dettatura partita dentro l'app: li' l'isola non si vede, e «Ferma» c'e' solo qui.
            .fullScreenCover(isPresented: .constant(coordinator.activeMode != nil)) {
                RegistrandoView().environmentObject(coordinator)
            }
    }

    // Solo per il simulatore (schermate del design e del video): apre una schermata come se la si fosse
    // toccata dalla Home. `SIMCTL_CHILD_FLOWBRIDGE_SCHERMATA=impostazioni xcrun simctl launch ...`
    #if DEBUG
    @State private var percorso = ProcessInfo.processInfo.environment["FLOWBRIDGE_SCHERMATA"].map { [$0] } ?? []
    #else
    @State private var percorso: [String] = []
    #endif

    @ViewBuilder private func schermata(_ nome: String) -> some View {
        switch nome {
        case "impostazioni": SettingsView()
        case "dettature": DettatureView(entries: entries.filter { !$0.record.isMeeting })
        case "riunioni": RiunioniView(entries: entries.filter(\.record.isMeeting))
        case "riunione": if let r = entries.first(where: \.record.isMeeting)?.record { RiunioneView(record: r) }
        case "registrando": RegistrandoView()
        case "da-trascrivere": UnrecoveredDictationsView()
        default: OnboardingView {}
        }
    }
}

struct OggiView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @Environment(\.scenePhase) private var scenePhase
    let entries: [TranscriptHistoryStore.Entry]
    @State private var prossima: EKEvent?
    @ScaledMetric(relativeTo: .body) private var iconaRiga: CGFloat = 24
    @ScaledMetric(relativeTo: .footnote) private var iconaAvviso: CGFloat = 16

    private var riunioni: [TranscriptHistoryStore.Entry] { entries.filter(\.record.isMeeting) }
    private var dettature: [TranscriptHistoryStore.Entry] { entries.filter { !$0.record.isMeeting } }
    private var oggi: [TranscriptRecord] {
        riunioni.map(\.record).filter { Calendar.current.isDateInToday($0.createdAt) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                intestazione
                registra
                if let prossima { ProssimaRiunione(evento: prossima) }
                sezione("Riunioni di oggi", tutte: "Tutte · \(riunioni.count)") {
                    RiunioniView(entries: riunioni)
                } contenuto: {
                    ForEach(coordinator.riunioniInAttesa) { RigaInAttesa(riunione: $0) }
                    if oggi.isEmpty && coordinator.riunioniInAttesa.isEmpty {
                        Vuoto(frase: "Premi Registra quando inizia una riunione.")
                    } else {
                        ForEach(oggi) { r in
                            NavigationLink { RiunioneView(record: r) } label: { RigaRiunione(record: r) }
                        }
                    }
                }
                NavigationLink { DettatureView(entries: dettature) } label: {
                    HStack(spacing: Carta.Spazio.s3) {
                        DisegnoView(nome: "nuvoletta").frame(width: iconaRiga, height: iconaRiga).foregroundStyle(Carta.accento)
                        Text("Dettature · \(dettature.count)").font(.titolo(Carta.Testo.base))
                        Spacer()
                        Text("→").font(.mono(Carta.Testo.base))
                    }
                    .foregroundStyle(Carta.inchiostro)
                    .scheda()
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationTitle("Oggi")
        .toolbar(.hidden, for: .navigationBar)
        .task(id: scenePhase) { if scenePhase == .active { prossima = Calendario.prossime().first } }
    }

    private var intestazione: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                Text("Oggi").font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                Maiuscoletto(testo: Date().formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))))
            }
            Spacer()
            NavigationLink { SettingsView() } label: {
                Text("Impostazioni").font(.titolo(Carta.Testo.s)).foregroundStyle(Carta.inchiostro)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .padding(.top, Carta.Spazio.s4)
    }

    private var registra: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
            Button {
                Task { await coordinator.toggleMeeting() }
            } label: {
                VStack(spacing: Carta.Spazio.s1) {
                    DisegnoView(nome: "sentiero").frame(width: 64, height: 64)
                    Text("Registra").font(.titolo(Carta.Testo.l))
                    Text("Per le riunioni di persona").font(.lettura(Carta.Testo.s)).opacity(0.8)
                }
                // Il disegno ha gia' aria sua in alto: senza questo il contenuto sembra calato.
                .padding(.top, Carta.Spazio.s2)
                .padding(.bottom, Carta.Spazio.s4)
                .frame(maxWidth: .infinity, minHeight: 120)
            }
            .buttonStyle(StileRegistra())
            .disabled(!coordinator.state.isSettled)
            .accessibilityHint("Registra la riunione fino a due ore, anche a schermo bloccato")

            if let messaggio = coordinator.statusMessage {
                Text(messaggio).font(.lettura(Carta.Testo.s)).foregroundStyle(statoColore)
            }
            if !coordinator.unrecoveredDictations.isEmpty {
                NavigationLink { UnrecoveredDictationsView() } label: {
                    HStack(spacing: Carta.Spazio.s2) {
                        DisegnoView(nome: "attenzione").frame(width: iconaAvviso, height: iconaAvviso)
                        let n = coordinator.unrecoveredDictations.count
                        Text(n == 1 ? "1 registrazione da trascrivere" : "\(n) registrazioni da trascrivere")
                    }
                    .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.inchiostro)
                    .frame(minHeight: 44).contentShape(Rectangle())
                    // Tocco a 44 pt senza aggiungere vuoto alla pagina.
                    .padding(.vertical, -Carta.Spazio.s3)
                }
            }
        }
    }

    private var statoColore: Color {
        if case .failed = coordinator.state { return Carta.errore }
        return Carta.noteTesto
    }

    private func sezione<Elenco: View, Contenuto: View>(
        _ titolo: String, tutte: String,
        @ViewBuilder elenco: () -> Elenco,
        @ViewBuilder contenuto: () -> Contenuto
    ) -> some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
            HStack {
                Maiuscoletto(testo: titolo)
                Spacer()
                NavigationLink(destination: elenco()) {
                    Text("\(tutte) →").font(.mono(Carta.Testo.etichetta)).foregroundStyle(Carta.inchiostro)
                        .frame(minHeight: 44).contentShape(Rectangle())
                        // Il tocco resta a 44 pt, ma l'etichetta sta vicina alle sue schede come negli elenchi.
                        .padding(.vertical, -Carta.Spazio.s3)
                        // La freccia nella stessa colonna delle frecce dentro le schede.
                        .padding(.trailing, Carta.Spazio.s4)
                }
            }
            .padding(.bottom, Carta.Spazio.s1)
            VStack(spacing: Carta.Spazio.s2) { contenuto() }
        }
    }
}

/// La prossima riunione di persona dal calendario, con «Registra» a portata di dito.
private struct ProssimaRiunione: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    let evento: EKEvent

    var body: some View {
        HStack(spacing: Carta.Spazio.s3) {
            DisegnoView(nome: "calendario").frame(width: 28, height: 28).foregroundStyle(Carta.accento)
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Maiuscoletto(testo: "Prossima riunione · \(Quando.ora(evento.startDate))")
                Text(evento.title ?? "Riunione").font(.titolo(Carta.Testo.base))
                    .foregroundStyle(Carta.inchiostro).lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Registra") { Task { await coordinator.toggleMeeting() } }
                .buttonStyle(StilePillola())
                .disabled(!coordinator.state.isSettled)
        }
        .scheda()
    }
}

/// «Registra»: il blocco pieno in cima alla Home.
private struct StileRegistra: ButtonStyle {
    @Environment(\.isEnabled) private var attivo

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Carta.suAccento)
            .background(configuration.isPressed ? Carta.accentoPremuto : Carta.accento,
                        in: RoundedRectangle(cornerRadius: Carta.Raggio.l, style: .continuous))
            .ombra(Carta.ombraPulsante)
            .opacity(attivo ? 1 : Carta.spento)
    }
}

/// La riunione che registra, a tutto schermo: il sentiero che si allunga, il tempo grande,
/// l'onda della voce e «Ferma».
struct RegistrandoView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @State private var onda: [Float] = Array(repeating: 0, count: Self.barre)
    private static let giro: TimeInterval = 60
    private static let barre = 24

    var body: some View {
        VStack(spacing: Carta.Spazio.s6) {
            Spacer()
            let secondi = coordinator.recordingElapsed ?? 0
            // Il sentiero si traccia in un minuto e ricomincia: si vede che registra.
            DisegnoView(nome: coordinator.activeMode == .dictation ? "nuvoletta" : "sentiero",
                        progresso: secondi.truncatingRemainder(dividingBy: Self.giro) / Self.giro)
                .frame(width: 200, height: 200)
                .foregroundStyle(Carta.accento)
                // Il sentiero occupa solo la fascia centrale del quadrato: senza, sembra staccato dal tempo.
                .padding(.vertical, coordinator.activeMode == .dictation ? 0 : -Carta.Spazio.s8)
            VStack(spacing: Carta.Spazio.s3) {
                Text(Quando.cronometro(secondi))
                    .font(.mono(60)).monospacedDigit().foregroundStyle(Carta.inchiostro)
                Maiuscoletto(testo: stato)
                Onda(livelli: onda).frame(height: 28).accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button {
                Task { await coordinator.toggleMeeting() }
            } label: {
                Text("Ferma").frame(maxWidth: .infinity)
            }
            .buttonStyle(StileFerma())
            .disabled(coordinator.state == .transcribing)
            .padding(.horizontal, Carta.Spazio.s5)
            .padding(.bottom, Carta.Spazio.s8)
        }
        .frame(maxWidth: .infinity)
        .suCarta()
        .onChange(of: coordinator.microphoneLevel) { _, livello in
            onda = Array(onda.dropFirst()) + [livello]
        }
    }

    private var stato: String {
        switch coordinator.state {
        case .starting: "Parto"
        case .recording: "Registro"
        case .transcribing: "Trascrivo"
        default: ""
        }
    }
}

/// Le ultime letture del microfono come barrette: piccole, solo per dire «ti sento».
private struct Onda: View {
    let livelli: [Float]
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(livelli.indices, id: \.self) { i in
                Capsule().fill(Carta.accento.opacity(0.7))
                    .frame(width: 3, height: max(3, CGFloat(min(livelli[i] * 3, 1)) * 28))
            }
        }
        .animation(Carta.Moto.veloce, value: livelli)
    }
}

/// «Ferma»: l'unico rosso dell'app.
private struct StileFerma: ButtonStyle {
    @Environment(\.isEnabled) private var attivo

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.titolo(Carta.Testo.m))
            .foregroundStyle(.white)
            .frame(minHeight: 56)
            .background(Carta.errore.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .opacity(attivo ? 1 : Carta.spento)
    }
}

/// Una riunione partita per il Mac: si vede subito, il testo arriva quando la pipeline ha finito.
private struct RigaInAttesa: View {
    let riunione: Archivio.InAttesa
    var body: some View {
        HStack(spacing: Carta.Spazio.s3) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text("Riunione delle \(Quando.ora(riunione.inizio))").font(.titolo(Carta.Testo.base))
                    .foregroundStyle(Carta.inchiostro)
                Text(Quando.durata(riunione.durata)).font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                Maiuscoletto(testo: riunione.caricata ? "In trascrizione sul Mac" : "Sul telefono, da caricare",
                             colore: Carta.sabbiaTesto)
            }
            Spacer()
            DisegnoView(nome: riunione.caricata ? "telefono-mac" : "cerchio")
                .frame(width: 22, height: 22).foregroundStyle(Carta.accento)
                .accessibilityHidden(true)
        }
        .scheda()
        .accessibilityElement(children: .combine)
    }
}

struct RigaRiunione: View {
    let record: TranscriptRecord
    var body: some View {
        HStack(spacing: Carta.Spazio.s3) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text(record.titolo).font(.titolo(Carta.Testo.base)).foregroundStyle(Carta.inchiostro).lineLimit(2)
                Text("\(Quando.ora(record.createdAt)) · \(Quando.durata(record.audioDuration))")
                    .font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                Text(record.text).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.testo).lineLimit(1)
            }
            // Dentro un NavigationLink il testo su piu' righe verrebbe centrato.
            .multilineTextAlignment(.leading)
            Spacer()
            Text("→").font(.mono(Carta.Testo.base)).foregroundStyle(Carta.noteTesto).accessibilityHidden(true)
        }
        .scheda()
    }
}

struct RigaDettatura: View {
    let record: TranscriptRecord
    @Environment(\.dynamicTypeSize) private var testo
    var body: some View {
        // Col testo grandissimo Copia va sotto: accanto lascerebbe al testo meta' della riga.
        let disposizione = testo.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Carta.Spazio.s3))
            : AnyLayout(HStackLayout(spacing: Carta.Spazio.s3))
        disposizione {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text(record.text).font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.inchiostro)
                    .lineLimit(testo.isAccessibilitySize ? 6 : 3)
                Text(Quando.ora(record.createdAt)).font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
            }
            Spacer(minLength: 0)
            PulsanteCopia(testo: record.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scheda()
    }
}
