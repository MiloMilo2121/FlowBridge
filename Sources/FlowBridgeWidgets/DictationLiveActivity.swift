import ActivityKit
import FlowBridgeShared
import SwiftUI
import WidgetKit

/// La sessione nell'isola dinamica e nella schermata di blocco, nello stile della carta.
///
/// Riunione col `sentiero`, dettatura con la `nuvoletta`; poi `cerchio` mentre trascrive,
/// `spunta` quando e' pronta, `attenzione` se qualcosa va storto. Il tempo e' un
/// `Text(timerInterval:)`, che scorre da solo senza consumare aggiornamenti. «Ferma» lancia
/// `StopDictationIntent` nel processo dell'app, dove vive l'audio.
struct DictationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DictationActivityAttributes.self) { context in
            SchermataBlocco(stato: context.state, riunione: context.attributes.isMeeting)
        } dynamicIsland: { context in
            let stato = context.state, riunione = context.attributes.isMeeting
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Fase(stato: stato, riunione: riunione)
                        .frame(width: 32, height: 32)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Tempo(stato: stato).font(.mono(Carta.Testo.m)).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Anteprima(stato: stato, riunione: riunione, righe: 2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Ferma(stato: stato, riunione: riunione)
                }
            } compactLeading: {
                Fase(stato: stato, riunione: riunione).frame(width: 20, height: 20)
            } compactTrailing: {
                Tempo(stato: stato).font(.mono(Carta.Testo.etichetta)).frame(maxWidth: 48)
            } minimal: {
                Fase(stato: stato, riunione: riunione).frame(width: 20, height: 20)
            }
            .keylineTint(Carta.sabbia)
        }
        // Una sola vista, quattro superfici: la famiglia piccola porta l'attivita' anche
        // nella Smart Stack dell'Apple Watch e in CarPlay.
        .supplementalActivityFamilies([.small])
    }
}

/// L'isola e' sempre nera: li' i disegnini e il testo vanno in inchiostro chiaro.
private let inchiostroIsola = Color(red: 0xF1 / 255, green: 0xEE / 255, blue: 0xE8 / 255)

private struct Fase: View {
    let stato: DictationActivityAttributes.ContentState
    let riunione: Bool
    var colore: Color = inchiostroIsola

    var body: some View {
        // Fuori dall'app non ci sono animazioni d'apparizione: il disegnino arriva gia' completo.
        DisegnoView(nome: nome, progresso: 1)
            .foregroundStyle(stato.phase == .failed ? Carta.errore : colore)
            .accessibilityRepresentation { Text(descrizione) }
    }

    private var nome: String {
        switch stato.phase {
        case .recording: riunione ? "sentiero" : "nuvoletta"
        case .transcribing: "cerchio"
        case .ready: "spunta"
        case .failed: "attenzione"
        case .pronto: "nuvoletta"
        }
    }

    private var descrizione: String {
        switch stato.phase {
        case .recording: riunione ? "Registro la riunione" : "Ascolto"
        case .transcribing: "Trascrivo"
        case .ready: "Pronta"
        case .failed: "Non riuscita"
        case .pronto: "Pronta per dettare"
        }
    }
}

private struct Tempo: View {
    let stato: DictationActivityAttributes.ContentState

    var body: some View {
        if stato.phase == .recording {
            let fine = stato.startedAt.addingTimeInterval(FlowBridgeConstants.maxRecordingSeconds)
            Text(timerInterval: stato.startedAt...fine, countsDown: false).monospacedDigit()
        } else if stato.phase == .pronto {
            // Pronta non ha un tempo: un pallino discreto dice che il microfono e' acceso.
            Circle().fill(inchiostroIsola.opacity(0.5)).frame(width: 6, height: 6)
        } else {
            // L'ora d'inizio, ferma: un tempo che scorre a dettatura finita sembrava una registrazione infinita.
            Text(stato.startedAt, style: .time).opacity(0.7)
        }
    }
}

private struct Anteprima: View {
    let stato: DictationActivityAttributes.ContentState
    var riunione = false
    var righe = 2

    var body: some View {
        Text(testo)
            .font(.lettura(Carta.Testo.s))
            .lineLimit(righe)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(stato.transcriptPreview.isEmpty ? 0.7 : 1)
    }

    private var testo: String {
        if !stato.transcriptPreview.isEmpty { return stato.transcriptPreview }
        switch stato.phase {
        case .recording: return "Ascolto…"
        case .transcribing: return "Trascrivo…"
        case .ready: return riunione ? "Inviata al Mac per la trascrizione" : "Pronta"
        case .failed: return "Non è andata: l'audio resta sul telefono"
        case .pronto: return "Pronta: tieni premuto il tasto Azione o tocca la nuvoletta"
        }
    }
}

/// «Ferma»: l'unico rosso, come nell'app.
private struct Ferma: View {
    let stato: DictationActivityAttributes.ContentState
    let riunione: Bool

    var body: some View {
        if stato.phase == .recording {
            Button(intent: StopDictationIntent()) {
                Text("Ferma")
                    .font(.titolo(Carta.Testo.base))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Carta.errore, in: Capsule())
            }
            .buttonStyle(.plain)
        } else if stato.phase == .ready && !riunione {
            // Il testo e' pronto: negli appunti se l'app era aperta, altrimenti lo inserisce la tastiera.
            HStack(spacing: 6) {
                DisegnoView(nome: "spunta", progresso: 1).frame(width: 16, height: 16)
                Text("Pronta").font(.titolo(Carta.Testo.s))
            }
            .foregroundStyle(inchiostroIsola)
            .frame(maxWidth: .infinity, minHeight: 32)
        }
    }
}

private struct SchermataBlocco: View {
    let stato: DictationActivityAttributes.ContentState
    let riunione: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
            HStack(spacing: Carta.Spazio.s3) {
                Fase(stato: stato, riunione: riunione, colore: Carta.inchiostro)
                    .frame(width: 28, height: 28)
                Text(riunione ? "Riunione" : "Dettatura")
                    .font(.titolo(Carta.Testo.base))
                Spacer()
                Tempo(stato: stato).font(.mono(Carta.Testo.s))
            }
            Anteprima(stato: stato, riunione: riunione, righe: 3)
            Ferma(stato: stato, riunione: riunione)
        }
        .foregroundStyle(Carta.inchiostro)
        .padding(Carta.Spazio.s4)
        .activityBackgroundTint(Carta.carta)
    }
}
