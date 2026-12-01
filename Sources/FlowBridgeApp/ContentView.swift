import FlowBridgeShared
import SwiftUI

/// Le schede in basso: Oggi, Riunioni, Diario, Impostazioni. Mentre una
/// riunione registra, la registrazione copre tutto lo schermo.
struct ContentView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    @State private var entries: [TranscriptHistoryStore.Entry] = []

    var body: some View {
        TabView {
            Tab("Oggi", systemImage: "calendar") { OggiView(entries: entries) }
            Tab("Riunioni", systemImage: "waveform") { RiunioniView(entries: entries.filter(\.record.isMeeting)) }
            Tab("Diario", systemImage: "book") { DiarioView(entries: entries.filter { !$0.record.isMeeting }) }
            Tab("Impostazioni", systemImage: "gearshape") { SettingsView() }
        }
        .tint(Carta.accento)
        .task(id: coordinator.historyRevision) {
            entries = await coordinator.history?.all() ?? []
        }
        .fullScreenCover(isPresented: .constant(coordinator.activeMode == .meeting)) {
            RegistrandoView().environmentObject(coordinator)
        }
    }
}

struct OggiView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    let entries: [TranscriptHistoryStore.Entry]

    private var oggi: [TranscriptRecord] {
        entries.map(\.record).filter { $0.isMeeting && Calendar.current.isDateInToday($0.createdAt) }
    }

    private var dettature: [TranscriptRecord] {
        Array(entries.map(\.record).filter { !$0.isMeeting }.prefix(5))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                    intestazione
                    registra
                    sezione("Riunioni di oggi") {
                        if oggi.isEmpty {
                            Vuoto(frase: "Premi Registra quando inizia una riunione.")
                        } else {
                            ForEach(oggi) { r in
                                NavigationLink { RiunioneView(record: r) } label: { RigaRiunione(record: r) }
                            }
                        }
                    }
                    sezione("Ultime dettature") {
                        if dettature.isEmpty {
                            Vuoto(frase: "Tieni premuto il tasto Azione per dettare.")
                        } else {
                            ForEach(dettature) { RigaDettatura(record: $0) }
                        }
                    }
                }
                .padding(Carta.Spazio.s5)
            }
            .suCarta()
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var intestazione: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
            Text("Oggi").font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
            Maiuscoletto(testo: Date().formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))))
        }
        .padding(.top, Carta.Spazio.s4)
    }

    private var registra: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
            Button {
                Task { await coordinator.toggleMeeting() }
            } label: {
                HStack(spacing: Carta.Spazio.s3) {
                    DisegnoView(nome: "sentiero").frame(width: 28, height: 28)
                    Text("Registra riunione")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StilePieno())
            .disabled(!coordinator.state.isSettled)
            .accessibilityHint("Registra la riunione fino a due ore, anche a schermo bloccato")

            if let messaggio = coordinator.statusMessage {
                Text(messaggio).font(.lettura(Carta.Testo.s)).foregroundStyle(statoColore)
            }
            if !coordinator.unrecoveredDictations.isEmpty {
                NavigationLink { UnrecoveredDictationsView() } label: {
                    HStack(spacing: Carta.Spazio.s2) {
                        DisegnoView(nome: "attenzione").frame(width: 16, height: 16)
                        Text("\(coordinator.unrecoveredDictations.count) registrazioni da trascrivere")
                    }
                    .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.inchiostro)
                }
            }
        }
    }

    private var statoColore: Color {
        if case .failed = coordinator.state { return Carta.errore }
        return Carta.noteTesto
    }

    private func sezione<Contenuto: View>(_ titolo: String, @ViewBuilder _ contenuto: () -> Contenuto) -> some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
            Maiuscoletto(testo: titolo)
            VStack(spacing: Carta.Spazio.s2) { contenuto() }
        }
    }
}

/// La riunione che registra, a tutto schermo: il tempo grande e «Ferma».
struct RegistrandoView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    private static let giro: TimeInterval = 60

    var body: some View {
        VStack(spacing: Carta.Spazio.s8) {
            Spacer()
            let secondi = coordinator.recordingElapsed ?? 0
            // Il sentiero si traccia in un minuto e ricomincia: si vede che registra.
            DisegnoView(nome: "sentiero", progresso: secondi.truncatingRemainder(dividingBy: Self.giro) / Self.giro)
                .frame(width: 160, height: 160)
                .foregroundStyle(Carta.accento)
            VStack(spacing: Carta.Spazio.s2) {
                Text(Quando.cronometro(secondi))
                    .font(.mono(Carta.Testo.xl * 1.4)).monospacedDigit().foregroundStyle(Carta.inchiostro)
                Maiuscoletto(testo: stato)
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
            .padding(.horizontal, Carta.Spazio.s6)
            .padding(.bottom, Carta.Spazio.s10)
        }
        .frame(maxWidth: .infinity)
        .suCarta()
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

/// «Ferma»: l'unico rosso dell'app.
private struct StileFerma: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.titolo(Carta.Testo.m))
            .foregroundStyle(.white)
            .frame(minHeight: 56)
            .background(Carta.errore.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
    }
}

struct RigaRiunione: View {
    let record: TranscriptRecord
    var body: some View {
        HStack(spacing: Carta.Spazio.s3) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text(record.titolo).font(.titolo(Carta.Testo.base)).foregroundStyle(Carta.inchiostro)
                Text(Quando.durata(record.audioDuration)).font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                Text(record.text).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.testo).lineLimit(1)
            }
            Spacer()
            DisegnoView(nome: "spunta").frame(width: 18, height: 18).foregroundStyle(Carta.accento)
                .accessibilityLabel("Pronta")
        }
        .scheda()
    }
}

struct RigaDettatura: View {
    let record: TranscriptRecord
    var body: some View {
        HStack(alignment: .top, spacing: Carta.Spazio.s3) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text(record.text).font(.lettura(Carta.Testo.base)).foregroundStyle(Carta.inchiostro).lineLimit(3)
                Text(Quando.ora(record.createdAt)).font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
            }
            Spacer(minLength: 0)
            PulsanteCopia(testo: record.text)
        }
        .scheda()
    }
}
