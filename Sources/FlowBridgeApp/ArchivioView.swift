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
    let vuoto: String
    let entries: [TranscriptHistoryStore.Entry]
    @ViewBuilder let riga: (TranscriptRecord) -> Riga

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                Text(titolo).font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                    .padding(.top, Carta.Spazio.s4)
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
    }
}

struct RiunioniView: View {
    let entries: [TranscriptHistoryStore.Entry]
    var body: some View {
        NavigationStack {
            Elenco(titolo: "Riunioni", vuoto: "Le riunioni registrate compaiono qui.", entries: entries) { r in
                NavigationLink { RiunioneView(record: r) } label: { RigaRiunione(record: r) }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct DiarioView: View {
    let entries: [TranscriptHistoryStore.Entry]
    var body: some View {
        NavigationStack {
            Elenco(titolo: "Diario", vuoto: "Le dettature compaiono qui.", entries: entries) { RigaDettatura(record: $0) }
                .toolbar(.hidden, for: .navigationBar)
        }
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
                    PulsanteCopia(testo: record.text)
                    ShareLink(item: record.text) { Text("Condividi") }.buttonStyle(StilePillola())
                }
                Text(record.text)
                    .font(.lettura(Carta.Testo.base))
                    .lineSpacing(Carta.Testo.base * (Carta.Testo.interlinea - 1))
                    .foregroundStyle(Carta.inchiostro)
                    .textSelection(.enabled)
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
    }
}
