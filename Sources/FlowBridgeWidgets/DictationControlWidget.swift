import AppIntents
import SwiftUI
import WidgetKit

/// Il controllo del Centro di Controllo, della schermata di blocco e del tasto Azione:
/// un tocco avvia la dettatura con `StartDictationIntent` (in sottofondo con la Live Activity
/// come superficie visibile, altrimenti in primo piano).
struct DictationControlWidget: ControlWidget {
    static let kind = "com.marcomilanello.flowbridge.control.dictate"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartDictationIntent()) {
                // I controlli accettano solo simboli: la nuvoletta e' un simbolo personalizzato
                // ricavato da disegnini.svg (Assets.xcassets del target).
                Label("Detta", image: "nuvoletta")
            }
        }
        .displayName("Detta con FlowBridge")
        .description("Avvia la dettatura con un tocco.")
    }
}
