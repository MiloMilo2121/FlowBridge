import Foundation

/// La pagina invisibile che apre il microfono nella tastiera. Una tastiera non puo' usare
/// AVAudioEngine; WebKit si', perche' cattura l'audio in un processo suo. La pagina manda a
/// Swift l'audio a 16 kHz, PCM 16 bit in base64, a pezzi da circa 85 ms.
enum PaginaMicrofono {
    static let canale = "microfono"
    static let html = """
    <script>
    const dici = m => webkit.messageHandlers.\(canale).postMessage(m);
    let flusso, ctx;
    async function avvia() {
      try {
        flusso = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1,
          echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
        ctx = new AudioContext();
        await ctx.resume();
        const passo = ctx.sampleRate / 16000;
        const nodo = ctx.createScriptProcessor(4096, 1, 1);
        let coda = new Float32Array(0);
        nodo.onaudioprocess = e => {
          const nuovo = e.inputBuffer.getChannelData(0);
          const d = new Float32Array(coda.length + nuovo.length);
          d.set(coda); d.set(nuovo, coda.length);
          // Da 48 o 44,1 kHz a 16 kHz: la media dei campioni che cadono in ogni passo.
          const n = Math.floor(d.length / passo), pcm = new Int16Array(n);
          for (let i = 0; i < n; i++) {
            const a = Math.round(i * passo), b = Math.round((i + 1) * passo);
            let s = 0; for (let j = a; j < b; j++) s += d[j];
            // Sotto i 16 kHz (cuffie Bluetooth) un passo puo' non contenere campioni: si ripete il vicino.
            const v = b > a ? s / (b - a) : d[Math.min(a, d.length - 1)];
            pcm[i] = Math.max(-32768, Math.min(32767, v * 32767));
          }
          coda = d.slice(Math.round(n * passo));
          dici({ tipo: "pcm", dati: btoa(String.fromCharCode(...new Uint8Array(pcm.buffer))) });
        };
        ctx.createMediaStreamSource(flusso).connect(nodo);
        nodo.connect(ctx.destination);
        dici({ tipo: "pronto" });
      } catch (e) { dici({ tipo: "errore", testo: e.name + ": " + e.message }); }
    }
    // L'ultimo pezzo d'audio arriva a Swift prima di «fermo»: i messaggi restano in ordine.
    function ferma() {
      if (flusso) flusso.getTracks().forEach(t => t.stop());
      if (ctx) ctx.close();
      dici({ tipo: "fermo" });
    }
    avvia();
    </script>
    """
}
