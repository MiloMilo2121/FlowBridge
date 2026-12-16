import FlowBridgeShared
import SwiftUI

/// Le registrazioni interrotte. Niente si trascrive da solo e l'audio non si cancella mai alle
/// spalle di chi registra: qui si trascrive, si esporta o si elimina a mano.
struct UnrecoveredDictationsView: View {
    @EnvironmentObject private var coordinator: FlowBridgeCoordinator

    @State private var inFlight: URL?
    @State private var pendingDiscard: AudioSafetyBuffer.PendingRecording?
    @State private var lastOutcome: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Carta.Spazio.s6) {
                VStack(alignment: .leading, spacing: Carta.Spazio.s2) {
                    Text("Da trascrivere").font(.titolo(Carta.Testo.l)).foregroundStyle(Carta.inchiostro)
                    Text("Queste registrazioni si sono interrotte e non sono state trascritte. L'audio è solo su questo iPhone e resta qui finché non lo trascrivi o lo elimini.")
                        .font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
                if coordinator.unrecoveredDictations.isEmpty {
                    Vuoto(frase: "Non c'è niente da recuperare.")
                }
                ForEach(coordinator.unrecoveredDictations, id: \.url) { riga(per: $0) }
                if let lastOutcome {
                    Text(lastOutcome).font(.lettura(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
                }
            }
            .padding(Carta.Spazio.s5)
        }
        .suCarta()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { coordinator.refreshUnrecoveredDictations() }
        .confirmationDialog(
            "Eliminare questa registrazione?",
            isPresented: Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
            titleVisibility: .visible,
            presenting: pendingDiscard
        ) { recording in
            Button("Elimina l'audio", role: .destructive) {
                coordinator.discardUnrecoveredDictation(recording)
                pendingDiscard = nil
            }
            Button("Tienila", role: .cancel) { pendingDiscard = nil }
        } message: { _ in
            Text("È l'unica copia della registrazione: dopo non si recupera.")
        }
    }

    private func riga(per recording: AudioSafetyBuffer.PendingRecording) -> some View {
        let isTranscribing = inFlight == recording.url
        return VStack(alignment: .leading, spacing: Carta.Spazio.s3) {
            VStack(alignment: .leading, spacing: Carta.Spazio.s1) {
                Text(recording.recordedAt.map { "\(Quando.giorno($0)) · \(Quando.ora($0))" } ?? "Registrazione interrotta")
                    .font(.titolo(Carta.Testo.base)).foregroundStyle(Carta.inchiostro)
                Text(Quando.durata(recording.duration)).font(.mono(Carta.Testo.s)).foregroundStyle(Carta.noteTesto)
            }
            .accessibilityElement(children: .combine)
            // Col testo grande i tre pulsanti non stanno in riga: vanno uno sotto l'altro.
            ViewThatFits {
                HStack(spacing: Carta.Spazio.s2) { azioni(per: recording, isTranscribing: isTranscribing) }
                VStack(alignment: .leading, spacing: Carta.Spazio.s2) { azioni(per: recording, isTranscribing: isTranscribing) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scheda()
    }

    @ViewBuilder
    private func azioni(per recording: AudioSafetyBuffer.PendingRecording, isTranscribing: Bool) -> some View {
        Button(isTranscribing ? "Trascrivo…" : "Trascrivi") { transcribe(recording) }
            .buttonStyle(StilePillola())
            .disabled(inFlight != nil)
            .accessibilityHint("Trascrive l'audio salvato e copia il testo")
        ShareLink(item: recording.url) { Text("Esporta") }.buttonStyle(StilePillola())
        // Rosso: cancella l'unica copia dell'audio.
        Button("Elimina", role: .destructive) { pendingDiscard = recording }
            .buttonStyle(StilePillola(colore: Carta.errore))
            .disabled(isTranscribing)
    }

    private func transcribe(_ recording: AudioSafetyBuffer.PendingRecording) {
        inFlight = recording.url
        lastOutcome = nil
        Task {
            let recovered = await coordinator.retryUnrecoveredDictation(recording)
            inFlight = nil
            lastOutcome = recovered
                ? "Trascritta: il testo è negli appunti."
                : coordinator.statusMessage ?? "Non si è potuta trascrivere."
        }
    }
}
