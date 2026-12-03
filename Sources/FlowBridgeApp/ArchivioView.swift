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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                HStack(spacing: Carta.Spazio.s3) {
                    if let disegno {
                        DisegnoView(nome: disegno).frame(width: 32, height: 32).foregroundStyle(Carta.accento)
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
        // Il titolo serve solo al «←» della schermata dopo: a schermo c'e' gia' quello grande.
        .navigationTitle(titolo)
        .toolbar { ToolbarItem(placement: .principal) { EmptyView() } }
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

/// Una riunione: titolo, data e durata in mono, Copia e Condividi, il testo.
struct RiunioneView: View {
    let record: TranscriptRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s5) {
                VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                    Text(record.titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                    Maiuscoletto(testo: "\(Quando.giorno(record.createdAt)) · \(Quando.ora(record.createdAt)) · \(Quando.durata(record.audioDuration))")
                }
                HStack(spacing: Carta.Spazio.s2) {
                    PulsanteCopia(testo: record.text, pieno: true)
                    ShareLink(item: record.text) { Text("Condividi").frame(maxWidth: .infinity) }
                        .buttonStyle(StilePillola())
                }
                ForEach(Array(record.text.split(separator: Voci.separatore).enumerated()), id: \.offset) { _, paragrafo in
                    let turno = Voci.turno(paragrafo)
                    VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                        if let voce = turno?.voce { Maiuscoletto(testo: voce, colore: Carta.sabbiaTesto) }
                        Text(turno?.testo ?? paragrafo)
                            .font(.lettura(Carta.Testo.base))
                            .lineSpacing(Carta.Testo.base * (Carta.Testo.interlinea - 1))
                            .foregroundStyle(Carta.inchiostro)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
    }
}
