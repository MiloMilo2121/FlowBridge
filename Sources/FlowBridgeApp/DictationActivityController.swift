@preconcurrency import ActivityKit
import FlowBridgeShared
import Foundation

/// Owns the dictation Live Activity: one activity per session, started the
/// moment recording begins (required for background starts through
/// `AudioRecordingIntent` — if no Live Activity is visible, the system stops
/// the audio), updated locally as the transcript streams, ended shortly
/// after the transcript is delivered.
///
/// Every ActivityKit call (request/update/end) is funneled through a single
/// serial task chain so operations apply in the order they were requested —
/// spawning an unordered `Task` per update let a stale snapshot land after a
/// newer one, or after the activity had already ended.
@MainActor
final class DictationActivityController {
    private var activity: Activity<DictationActivityAttributes>?
    private var tail: Task<Void, Never> = Task {}
    private(set) var lastRefusal: String?
    /// L'attivita' di una dettatura finita, tenuta accesa mentre il microfono e' pronto: la prossima
    /// dettatura la riusa, cosi' l'isola risponde subito e iOS non toglie l'audio nel frattempo.
    private var pronta: Activity<DictationActivityAttributes>?

    var isActive: Bool {
        activity != nil
    }

    /// Whether a new activity can be requested right now. Checked before a
    /// background start, where its absence is fatal to the session.
    var isAvailable: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    /// Starts the activity for a new session. Returns false when Live
    /// Activities are off or the system refused the request — a background
    /// start cannot hold audio without a visible activity, so the caller
    /// must abort rather than record into a session the system will tear
    /// down.
    @discardableResult
    func start(sessionID: UUID, startedAt: Date, isMeeting: Bool) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        chiudiOrfane()
        // Se l'ha tolta chi usa il telefono, aggiornarla non mostra niente: se ne apre una nuova.
        if !isMeeting, let riusata = pronta, riusata.activityState == .active {
            pronta = nil
            activity = riusata
            update(phase: .recording, transcriptPreview: "", startedAt: startedAt)
            return true
        }
        chiudiPronta()
        end(immediately: true)

        let state = DictationActivityAttributes.ContentState(
            phase: .recording,
            transcriptPreview: "",
            startedAt: startedAt
        )
        do {
            activity = try Activity<DictationActivityAttributes>.request(
                attributes: DictationActivityAttributes(sessionID: sessionID, isMeeting: isMeeting),
                content: ActivityContent(state: state, staleDate: nil)
            )
            lastRefusal = nil
        } catch {
            // Il motivo del rifiuto arriva fino allo schermo: senza, «sono spente» era l'unico indizio.
            activity = nil
            lastRefusal = String(describing: error)
            print("Live Activity rifiutata: \(error)")
        }
        return activity != nil
    }

    func update(phase: DictationActivityAttributes.ContentState.Phase, transcriptPreview: String, startedAt: Date) {
        guard let activity else { return }
        let state = DictationActivityAttributes.ContentState(
            phase: phase,
            transcriptPreview: transcriptPreview,
            startedAt: startedAt
        )
        enqueue {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    /// Mostra lo stato finale e poi chiude. Con `avvisa` l'isola si apre a meta' per qualche
    /// secondo con il testo appena copiato: si legge senza aprire l'app.
    /// Con `restaPronta` l'attivita' non si chiude: dopo l'avviso passa a «pronto» finche' il
    /// microfono resta acceso (`chiudiPronta` la chiude allo scadere).
    func finish(transcriptPreview: String, startedAt: Date, failed: Bool = false,
                avvisa: Bool = false, copiato: Bool = false, restaPronta: Bool = false) {
        guard let activity else { return }
        self.activity = nil

        let state = DictationActivityAttributes.ContentState(
            phase: failed ? .failed : .ready,
            transcriptPreview: transcriptPreview,
            startedAt: startedAt
        )
        let contenuto = ActivityContent(state: state, staleDate: nil)
        guard avvisa else {
            enqueue {
                await activity.end(contenuto, dismissalPolicy: .after(.now + FlowBridgeConstants.liveActivityIdleDismissSeconds))
            }
            return
        }
        // Un'attivita' chiusa sparisce subito dall'isola: prima l'aggiornamento con l'avviso, che la
        // apre, e la chiusura qualche secondo dopo, fuori dalla coda per non frenare la sessione dopo.
        enqueue {
            await activity.update(contenuto, alertConfiguration: AlertConfiguration(
                title: copiato ? "Copiato" : "Pronta", body: LocalizedStringResource(stringLiteral: transcriptPreview), sound: .default
            ))
        }
        if restaPronta { pronta = activity }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(FlowBridgeConstants.liveActivityIdleDismissSeconds))
            guard let self else { return }
            guard restaPronta else {
                return self.enqueue { await activity.end(contenuto, dismissalPolicy: .immediate) }
            }
            // Se nel frattempo e' partita un'altra dettatura, l'attivita' e' di nuovo sua.
            guard self.pronta === activity else { return }
            let attesa = DictationActivityAttributes.ContentState(phase: .pronto, transcriptPreview: "",
                                                                  startedAt: Date())
            self.enqueue { await activity.update(ActivityContent(state: attesa, staleDate: nil)) }
        }
    }

    /// Le attivita' di un processo morto (l'app chiusa a forza o da iOS) restano a schermo e nessuno
    /// le chiude piu': il loro «Ferma» arriva a un'app che non le conosce. Si chiudono all'avvio, a ogni
    /// nuova dettatura e a ogni «Ferma» senza una registrazione in corso.
    func chiudiOrfane() {
        let mie = [activity?.id, pronta?.id].compactMap { $0 }
        for vecchia in Activity<DictationActivityAttributes>.activities where !mie.contains(vecchia.id) {
            enqueue { await vecchia.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func chiudiPronta() {
        guard let vecchia = pronta else { return }
        pronta = nil
        enqueue { await vecchia.end(nil, dismissalPolicy: .immediate) }
    }

    func end(immediately: Bool) {
        guard let activity else { return }
        self.activity = nil
        enqueue {
            await activity.end(nil, dismissalPolicy: immediately ? .immediate : .default)
        }
    }

    /// Appends `operation` after whatever is already queued, preserving order.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task {
            await previous.value
            await operation()
        }
    }
}
