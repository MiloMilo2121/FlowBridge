import FlowBridgeShared
import SwiftUI

/// Le registrazioni per giorno, dalla piu' recente.
private func perGiorno(_ entries: [TranscriptHistoryStore.Entry]) -> [(giorno: String, records: [TranscriptRecord])] {
    var ordine: [String] = []
    var gruppi: [String: [TranscriptRecord]] = [:]
    for r in entries.map(\.record).sorted(by: { $0.createdAt > $1.createdAt }) {
        let g = Quando.giorno(r.createdAt)
        if gruppi[g] == nil { ordine.append(g) }
        gruppi[g, default: []].append(r)
    }
    return ordine.map { ($0, gruppi[$0] ?? []) }
}

private struct Elenco<Riga: View>: View {
    let titolo: String
    var disegno: String?
    let vuoto: String
    let entries: [TranscriptHistoryStore.Entry]
    @ViewBuilder let riga: (TranscriptRecord) -> Riga
    @ScaledMetric(relativeTo: .largeTitle) private var icona: CGFloat = 32

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                HStack(spacing: Carta.Spazio.s3) {
                    if let disegno {
                        DisegnoView(nome: disegno).frame(width: icona, height: icona).foregroundStyle(Carta.accento)
                    }
                    Text(titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                }
                if entries.isEmpty { Vuoto(frase: vuoto) }
                ForEach(perGiorno(entries), id: \.giorno) { gruppo in
                    VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                        Maiuscoletto(testo: gruppo.giorno)
                        ForEach(gruppo.records) { riga($0) }
                    }
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        // Il titolo serve solo al menu del «←»: a schermo c'e' gia' quello grande, e la barra non lo ripete.
        .navigationTitle(titolo)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
    }
}

struct RiunioniView: View {
    let entries: [TranscriptHistoryStore.Entry]
    var body: some View {
        Elenco(titolo: "Riunioni", vuoto: "Le riunioni registrate compaiono qui.", entries: entries) { r in
            NavigationLink { RiunioneView(record: r) } label: { RigaRiunione(record: r) }
        }
    }
}

struct DettatureView: View {
    let entries: [TranscriptHistoryStore.Entry]
    var body: some View {
        Elenco(titolo: "Dettature", disegno: "nuvoletta", vuoto: "Tieni premuto il tasto Azione per dettare.",
               entries: entries) { RigaDettatura(record: $0) }
    }
}

/// Una riunione: titolo, data e durata in mono, Copia e Condividi, il testo. Ogni turno si corregge
/// toccandolo, come una casella qualsiasi: uscendo dal turno il testo si salva e le parole cambiate
/// si imparano.
struct RiunioneView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator
    let record: TranscriptRecord
    @State private var turni: [Voci.Turno] = []
    /// Il testo del turno quando ci si e' entrati: il confronto che dice cosa e' cambiato.
    @State private var prima = ""
    @State private var imparato: String?
    @FocusState private var fuoco: Int?
    private static let durataImparato: Duration = .seconds(4)

    private var testo: String { turni.isEmpty ? record.text : Voci.componi(turni) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Carta.Spazio.s5) {
                VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                    Text(record.titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                    Maiuscoletto(testo: "\(Quando.giorno(record.createdAt)) · \(Quando.ora(record.createdAt)) · \(Quando.durata(record.audioDuration))")
                }
                VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                    HStack(spacing: Carta.Spazio.s2) {
                        PulsanteCopia(testo: testo, pieno: true)
                        // 48 come Copia pieno: due pulsanti affiancati della stessa altezza.
                        ShareLink(item: testo) { Text("Condividi").frame(maxWidth: .infinity, minHeight: 48) }
                            .buttonStyle(StilePillola())
                    }
                    Text("Tocca il testo per correggerlo: le parole cambiate si imparano.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                ForEach(turni.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                        if let voce = turni[i].voce { Maiuscoletto(testo: voce, colore: Carta.sabbiaTesto) }
                        TextField("Testo", text: $turni[i].testo, axis: .vertical)
                            .font(.lettura(Carta.Testo.base))
                            .lineSpacing(Carta.Testo.base * (Carta.Testo.interlinea - 1))
                            .foregroundStyle(Carta.inchiostro)
                            .focused($fuoco, equals: i)
                            .onChange(of: turni[i].testo) { vecchio, nuovo in
                                // Invio chiude la correzione: una riga vuota spezzerebbe il turno in due.
                                guard nuovo.filter(\.isNewline).count > vecchio.filter(\.isNewline).count else { return }
                                turni[i].testo = vecchio
                                fuoco = nil
                            }
                    }
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if let imparato {
                Text(imparato)
                    .font(.mono(Carta.Testo.s))
                    .foregroundStyle(Carta.suAccento)
                    .padding(.horizontal, Carta.Spazio.s4)
                    .padding(.vertical, Carta.Spazio.s2)
                    .background(Carta.accento, in: Capsule())
                    .padding(.bottom, Carta.Spazio.s2)
                    .transition(.opacity)
            }
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if turni.isEmpty { turni = Voci.turni(record.text) }
            #if DEBUG
            // Nel simulatore: la tastiera si apre da sola, per fotografarla.
            if ProcessInfo.processInfo.environment["FLOWBRIDGE_FUOCO"] != nil { fuoco = 0 }
            #endif
        }
        .onChange(of: fuoco) { vecchio, nuovo in
            if let vecchio { salva(vecchio) }
            if let nuovo { prima = turni[nuovo].testo }
        }
        .onDisappear { if let fuoco { salva(fuoco) } }
    }

    /// Si esce da un turno: se e' cambiato, il testo si salva e le parole corrette si imparano.
    private func salva(_ i: Int) {
        guard turni.indices.contains(i), turni[i].testo != prima else { return }
        let coppie = Correzioni.coppie(prima: prima, dopo: turni[i].testo)
        prima = turni[i].testo
        Task { await coordinator.correggi(record.id, testo: testo, imparate: coppie) }
        guard !coppie.isEmpty else { return }
        HapticPlayer.transcriptReady()
        let messaggio = "✓ Imparato: " + coppie.map { "\($0.da) → \($0.a)" }.joined(separator: ", ")
        UIAccessibility.post(notification: .announcement, argument: messaggio)
        withAnimation(Carta.Moto.veloce) { imparato = messaggio }
        Task {
            try? await Task.sleep(for: Self.durataImparato)
            withAnimation(Carta.Moto.veloce) { if imparato == messaggio { imparato = nil } }
        }
    }
}
