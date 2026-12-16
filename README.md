# FlowBridge

<p align="center"><img src="docs/demo.gif" alt="FlowBridge: registra una riunione, il testo arriva da solo, detta col tasto Azione o dalla tastiera" width="720"></p>

FlowBridge is the team's iPhone recorder. Dictation and meetings (up to 2 hours) are recorded on the
phone into a crash-safe AAC file (64 kbps, ~29 MB per hour), uploaded for transcription when you stop, and the text lands on the
clipboard. A keyboard extension inserts the latest transcript where you type.

Being rebuilt: transcription moves behind the team's cloud pipeline with Google sign-in, and the UI is
being redesigned. Until then the only engine is `CloudEngine`, which uploads with the provider key
stored in the Keychain.

## Installarla sul tuo iPhone

Serve un Mac con Xcode 26 e un iPhone con iOS 26. Basta un Apple ID gratuito: in quel caso l'app va
reinstallata ogni 7 giorni.

1. Clona il repo e installa XcodeGen (`brew install xcodegen`, oppure `mise use -g xcodegen@latest`).
2. Metti il tuo prefisso al posto di `com.marcomilanello`, che Apple ha già assegnato a un altro
   account: `./scripts/personalizza.sh com.tuonome`.
3. Apri `FlowBridge.xcodeproj`. In ognuno dei quattro target (FlowBridgeApp, FlowBridgeKeyboard,
   FlowBridgeShareExtension, FlowBridgeWidgets) apri Signing & Capabilities e scegli il tuo Team.
4. Collega l'iPhone, sceglilo in alto e premi Run (⌘R). La prima volta l'iPhone chiede la Modalità
   sviluppatore (Impostazioni › Privacy e sicurezza) e di fidarti del tuo account
   (Impostazioni › Generali › VPN e gestione dispositivi).
5. Nell'app apri Impostazioni › Avanzate e incolla le tue chiavi: AssemblyAI per la dettatura
   (assemblyai.com) ed ElevenLabs per le riunioni (elevenlabs.io). I campi dell'archivio lasciali
   vuoti: servono solo con il Mac del team.
6. La tastiera: Impostazioni di iOS › Generali › Tastiera › Tastiere › Aggiungi nuova tastiera ›
   FlowBridge, poi tocca FlowBridge e consenti l'accesso completo.
7. Il tasto Azione: Impostazioni di iOS › Tasto Azione › Comando rapido, con l'azione «Detta» di
   FlowBridge.

## Architecture

- The main app records meetings and Action-button dictations (`CloudEngine`). The keyboard dictates on its own: a hidden web page opens the microphone only while you speak, and the audio streams to AssemblyAI EU (`DettaturaTastiera`). If the page cannot open the microphone, the keyboard falls back to the app. The share extension never records and never reaches the network.
- Recordings stream as ADTS AAC frames (each readable on its own) into the App Group (`AudioSafetyBuffer`). An interrupted
  recording waits in Settings to be transcribed or deleted; the file is deleted only once the transcript is stored.
- The keyboard inserts the text through `UITextDocumentProxy`, from its own dictation or from the app's,
  both written to the App Group (`LiveTranscriptStore`). Live updates arrive via Darwin notifications.
- The share extension only queues audio files into the App Group; the app transcribes them.
- `StartDictationIntent` (AudioRecordingIntent) starts recording in the background with a Live
  Activity in the Dynamic Island. `ToggleDictationIntent` starts or stops it (Action Button).

## Build setup

1. Install Xcode, make it active and run the first launch:

   ```sh
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   ```

2. Install XcodeGen (`mise use -g xcodegen@latest`). Regenerate the project after editing
   `project.yml` or adding/renaming source files (sources are folder-based):

   ```sh
   xcodegen generate
   ```

3. Check everything compiles: `./scripts/preflight.sh`.

4. Open `FlowBridge.xcodeproj` and set your development team. The App Group
   `group.com.marcomilanello.flowbridge` is declared in `project.yml` for all four targets; with
   another Apple account, run `./scripts/personalizza.sh com.yourname` first.

## Trigger setup

- Action Button: create a Shortcut that runs the FlowBridge «Detta» intent and assign it to the
  Action Button.
- Keyboard: add the FlowBridge keyboard in Settings > General > Keyboard and enable Full Access so it
  can read the App Group transcript; tap insert to paste the latest transcript.

## Public repository

This repository is public. Vocabulary, client names, endpoint addresses and the Team ID never go in it.
