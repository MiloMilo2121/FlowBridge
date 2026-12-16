import EventKit
import FlowBridgeShared
import UserNotifications

/// La prossima riunione dal calendario e l'avviso «Registro?» un minuto prima che cominci.
/// Il telefono serve alle riunioni di persona: quelle con un link di videochiamata le registra il Mac.
@MainActor
enum Calendario {
    static let avvisoAttivoKey = "avvisoRiunioni"
    static let categoria = "riunione"
    static let azioneRegistra = "registra"
    private static let azioneNonOra = "non-ora"
    private static let anticipo: TimeInterval = 60
    private static let orizzonte: TimeInterval = 24 * 60 * 60
    /// Una riunione appena cominciata e' ancora «la prossima»: si fa in tempo a registrarla.
    private static let tolleranzaInizio: TimeInterval = 15 * 60
    private static let linkOnline = ["meet.google.com", "zoom.us", "teams.microsoft.com",
                                     "teams.live.com", "webex.com"]
    private static let store = EKEventStore()

    static let contestoAttivoKey = "calendarioPerDettatura"
    private static let maxRiunioniContesto = 12
    private static let contestoDaPrima: TimeInterval = 60 * 60

    static var autorizzato: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static var avvisoAttivo: Bool {
        get { UserDefaults.standard.bool(forKey: avvisoAttivoKey) }
        set { UserDefaults.standard.set(newValue, forKey: avvisoAttivoKey) }
    }

    /// Chiede calendario e notifiche insieme: servono solo insieme.
    static func chiediAccesso() async -> Bool {
        let calendario = (try? await store.requestFullAccessToEvents()) ?? false
        let notifiche = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
        if calendario && notifiche { avvisoAttivo = true }
        await programmaAvvisi()
        return calendario
    }

    /// Le riunioni di persona delle prossime 24 ore, dalla piu' vicina.
    static func prossime() -> [EKEvent] {
        guard autorizzato else { return [] }
        let ora = Date()
        let cerca = store.predicateForEvents(withStart: ora.addingTimeInterval(-tolleranzaInizio),
                                             end: ora.addingTimeInterval(orizzonte), calendars: nil)
        return store.events(matching: cerca)
            .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > ora && !online($0) }
            .filter { $0.startDate > ora.addingTimeInterval(-tolleranzaInizio) }
            .sorted { $0.startDate < $1.startDate }
    }

    /// Titolo e persone delle riunioni da un'ora fa a domani: la dettatura li manda al motore
    /// insieme all'audio, per scrivere giusti i nomi. Mai indirizzi di posta.
    // scorciatoia: si rifa' quando l'app si apre e dopo ogni dettatura; una riunione aggiunta
    // nel frattempo entra dalla dettatura successiva.
    static func aggiornaContesto() {
        guard autorizzato, UserDefaults.standard.bool(forKey: contestoAttivoKey) else {
            (try? SharedContainer.userDefaults())?.removeObject(forKey: FlowBridgeConstants.contestoKey)
            return
        }
        let ora = Date()
        let cerca = store.predicateForEvents(withStart: ora.addingTimeInterval(-contestoDaPrima),
                                             end: ora.addingTimeInterval(orizzonte), calendars: nil)
        let righe = store.events(matching: cerca)
            .filter { !$0.isAllDay && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(maxRiunioniContesto)
            .map { evento -> String in
                let nomi = (evento.attendees ?? []).filter { !$0.isCurrentUser }
                    .compactMap(\.name).filter { !$0.contains("@") }
                return (evento.title ?? "") + (nomi.isEmpty ? "" : " con " + nomi.joined(separator: ", "))
            }
        (try? SharedContainer.userDefaults())?.set(Array(righe), forKey: FlowBridgeConstants.contestoKey)
    }

    private static func online(_ evento: EKEvent) -> Bool {
        let testi = [evento.url?.absoluteString, evento.location, evento.notes].compactMap { $0 }
        return testi.contains { testo in linkOnline.contains { testo.localizedCaseInsensitiveContains($0) } }
    }

    static func registraCategoria() {
        let registra = UNNotificationAction(identifier: azioneRegistra, title: "Registra", options: [.foreground])
        let nonOra = UNNotificationAction(identifier: azioneNonOra, title: "Non ora")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: categoria, actions: [registra, nonOra], intentIdentifiers: []),
        ])
    }

    /// Rifa gli avvisi delle prossime 24 ore.
    // scorciatoia: si rifanno solo quando l'app si apre; una riunione aggiunta dopo non avvisa finche'
    // non la riapri. Se succede spesso, serve un aggiornamento in sottofondo (BGAppRefreshTask).
    static func programmaAvvisi() async {
        let centro = UNUserNotificationCenter.current()
        let vecchi = await centro.pendingNotificationRequests()
            .filter { $0.content.categoryIdentifier == categoria }.map(\.identifier)
        centro.removePendingNotificationRequests(withIdentifiers: vecchi)
        guard avvisoAttivo else { return }
        for evento in prossime() {
            let fra = evento.startDate.timeIntervalSinceNow - anticipo
            guard fra > 0 else { continue }
            let contenuto = UNMutableNotificationContent()
            contenuto.title = "\(evento.title ?? "Riunione") alle \(Quando.ora(evento.startDate))"
            contenuto.body = "Registro?"
            contenuto.categoryIdentifier = categoria
            contenuto.sound = .default
            let quando = UNTimeIntervalNotificationTrigger(timeInterval: fra, repeats: false)
            let id = "riunione-\(evento.calendarItemIdentifier)-\(Int(evento.startDate.timeIntervalSince1970))"
            try? await centro.add(UNNotificationRequest(identifier: id, content: contenuto, trigger: quando))
        }
    }
}
