import FlowBridgeShared
import UIKit
import WebKit

/// Prova usa e getta: la tastiera registra da sola per cinque secondi e dice cosa e' arrivato.
/// Una tastiera non apre il microfono con AVAudioEngine; lo fa una pagina web invisibile, perche'
/// l'audio lo cattura WebKit in un processo suo.
// scorciatoia: conta i campioni e il volume, non manda niente a nessuno. Se sul telefono funziona,
// qui entra la dettatura vera; se non funziona, il file si toglie.
@MainActor
final class ProvaMicrofono: NSObject, WKUIDelegate, WKScriptMessageHandler {
    private static let canale = "prova"
    private static let secondi = 5
    private static let attesaMassima: Duration = .seconds(12)
    private static let pagina = """
    <script>
    const dici = m => webkit.messageHandlers.\(canale).postMessage(m);
    (async () => {
      dici("pagina viva");
      try {
        if (!navigator.mediaDevices) return dici("fine: la pagina non vede il microfono");
        const flusso = await navigator.mediaDevices.getUserMedia({ audio: true });
        const ctx = new AudioContext();
        await ctx.resume();
        const ascolto = ctx.createScriptProcessor(4096, 1, 1);
        let campioni = 0, picco = 0;
        ascolto.onaudioprocess = e => {
          const d = e.inputBuffer.getChannelData(0);
          campioni += d.length;
          for (const x of d) picco = Math.max(picco, Math.abs(x));
        };
        ctx.createMediaStreamSource(flusso).connect(ascolto);
        ascolto.connect(ctx.destination);
        dici("microfono aperto, parla per \(secondi) secondi");
        setTimeout(() => {
          flusso.getTracks().forEach(t => t.stop());
          const durata = (campioni / ctx.sampleRate).toFixed(1);
          dici(`fine: ${durata} s di audio a ${ctx.sampleRate} Hz, volume massimo ${picco.toFixed(2)}`);
        }, \(secondi * 1000));
      } catch (e) { dici("fine: errore " + e.name + ": " + e.message); }
    })();
    </script>
    """

    private let vista: WKWebView
    private let racconta: (String) -> Void
    private var scadenza: Task<Void, Never>?

    /// - Parameter racconta: ogni passo della prova, da mostrare a chi la sta facendo.
    init(in contenitore: UIView, racconta: @escaping (String) -> Void) {
        let impostazioni = WKWebViewConfiguration()
        impostazioni.allowsInlineMediaPlayback = true
        impostazioni.mediaTypesRequiringUserActionForPlayback = []
        vista = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: impostazioni)
        self.racconta = racconta
        super.init()
        impostazioni.userContentController.add(self, name: Self.canale)
        vista.uiDelegate = self
        contenitore.addSubview(vista)
        // Il microfono si da' solo alle pagine sicure: l'indirizzo non viene mai contattato.
        vista.loadHTMLString(Self.pagina, baseURL: URL(string: "https://localhost"))
        passo("pagina avviata")
        scadenza = Task { [weak self] in
            try? await Task.sleep(for: Self.attesaMassima)
            guard !Task.isCancelled else { return }
            self?.passo("fine: la pagina non ha risposto")
        }
    }

    // Senza questo metodo WebKit mostra un suo avviso, e in una tastiera l'avviso fa cadere il processo.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        passo("la pagina chiede il microfono")
        return .grant
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        passo(message.body as? String ?? "messaggio non letto")
    }

    private func passo(_ testo: String) {
        (try? SharedContainer.userDefaults())?.set(testo, forKey: FlowBridgeConstants.provaMicrofonoEsitoKey)
        racconta(testo)
        guard testo.hasPrefix("fine") else { return }
        scadenza?.cancel()
        vista.configuration.userContentController.removeScriptMessageHandler(forName: Self.canale)
        vista.removeFromSuperview()
    }
}
