import AppIntents
import FlowBridgeShared
import SwiftUI
import WidgetKit

/// Il widget della Home: «Detta» con la nuvoletta; il medio aggiunge l'ultima dettatura.
struct FlowBridgeHomeWidget: Widget {
    static let kind = "com.marcomilanello.flowbridge.widget.home"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LatestTranscriptProvider()) { entry in
            HomeWidgetView(entry: entry)
                .containerBackground(for: .widget) { FondoCarta() }
        }
        .configurationDisplayName("FlowBridge")
        .description("Detta con un tocco e rileggi l'ultima dettatura.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct LatestTranscriptEntry: TimelineEntry {
    let date: Date
    let transcript: String?
}

struct LatestTranscriptProvider: TimelineProvider {
    func placeholder(in context: Context) -> LatestTranscriptEntry {
        LatestTranscriptEntry(date: Date(), transcript: "Qui compare l'ultima dettatura.")
    }

    func getSnapshot(in context: Context, completion: @escaping (LatestTranscriptEntry) -> Void) {
        completion(LatestTranscriptEntry(date: Date(), transcript: TranscriptStore.latest()?.text))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LatestTranscriptEntry>) -> Void) {
        let entry = LatestTranscriptEntry(date: Date(), transcript: TranscriptStore.latest()?.text)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

private struct HomeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LatestTranscriptEntry

    var body: some View {
        HStack(spacing: Carta.Spazio.s3) {
            Button(intent: StartDictationIntent()) {
                VStack(spacing: Carta.Spazio.s2) {
                    // Nel widget non c'e' l'animazione d'apparizione: il disegnino arriva completo.
                    DisegnoView(nome: "nuvoletta", progresso: 1).frame(width: 48, height: 48)
                    Text("Detta").font(.titolo(Carta.Testo.m))
                }
                .foregroundStyle(Carta.suAccento)
                .frame(maxWidth: family == .systemMedium ? 120 : .infinity, maxHeight: .infinity)
                .background(Carta.accento,
                            in: RoundedRectangle(cornerRadius: Carta.Raggio.l, style: .continuous))
            }
            .buttonStyle(.plain)

            if family == .systemMedium {
                VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                    Text("ULTIMA DETTATURA").font(.mono(Carta.Testo.etichetta)).kerning(1)
                        .foregroundStyle(Carta.noteTesto)
                    Text(entry.transcript ?? "Ancora nessuna dettatura.")
                        .font(.lettura(Carta.Testo.s))
                        .lineLimit(3)
                        .foregroundStyle(entry.transcript == nil
                                         ? Carta.noteTesto : Carta.inchiostro)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// La carta con la grana, come lo sfondo delle schermate dell'app.
struct FondoCarta: View {
    @Environment(\.colorScheme) private var schema
    var body: some View {
        ZStack {
            Carta.carta
            Carta.grana?.resizable(resizingMode: .tile)
                .opacity(schema == .dark ? Carta.granaNight : Carta.granaChiaro)
                .blendMode(schema == .dark ? .screen : .multiply)
        }
    }
}
