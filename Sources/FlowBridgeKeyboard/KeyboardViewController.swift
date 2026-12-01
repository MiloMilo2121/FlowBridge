import FlowBridgeShared
import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private let stato = StatoTastiera()
    private var liveTimer: Timer?
    private var darwinObserver: DarwinNotificationObserver?
    private var lastInsertedText = ""
    private var lastSessionID: UUID?
    private var lastSequence = 0
    private var completedSessionID: UUID?
    /// Set when the field no longer matches what we inserted (the user
    /// typed, moved the caret, or the host app auto-corrected): from that
    /// moment we stop touching the field for the rest of the session — the
    /// finished transcript stays available via Insert and the clipboard.
    private var liveInsertAborted = false

    isolated deinit {
        liveTimer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildInterface()
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        stato.mostraGlobo = needsInputModeSwitchKey
        refresh()
        startLiveUpdates()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLiveUpdates()
    }

    private func buildInterface() {
        let tasti = TastieraView(
            stato: stato,
            globo: { [weak self] in self?.advanceToNextInputMode() },
            inserisci: { [weak self] in self?.insertLatestTranscript() },
            invia: { [weak self] in self?.insertLatestTranscriptAndReturn() },
            cancella: { [weak self] in self?.deleteBackward() }
        )
        let host = UIHostingController(rootView: tasti)
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    private func refresh(live: LiveTranscriptSnapshot? = nil) {
        let record = TranscriptStore.latest()
        let liveSnapshot = live ?? LiveTranscriptStore.latest()
        stato.anteprima = (liveSnapshot?.previewText.isEmpty == false
            ? liveSnapshot?.previewText : record?.text) ?? ""
        stato.puoiInserire = record?.text.isEmpty == false
    }

    @objc private func insertLatestTranscript() {
        refresh()
        guard textDocumentProxy.isSecureTextEntry != true,
              let text = TranscriptStore.latest()?.text, !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
    }

    /// Insert the transcript and hit return — in most chat apps the return
    /// key sends, so one tap goes from clipboard to sent message.
    @objc private func insertLatestTranscriptAndReturn() {
        refresh()
        guard textDocumentProxy.isSecureTextEntry != true,
              let text = TranscriptStore.latest()?.text, !text.isEmpty else { return }
        textDocumentProxy.insertText(text)
        textDocumentProxy.insertText("\n")
    }

    @objc private func deleteBackward() {
        textDocumentProxy.deleteBackward()
    }

    /// Live updates are push-based: the app posts a Darwin notification after
    /// every snapshot write and the keyboard reloads on delivery. A slow
    /// timer covers a missed notification without burning CPU.
    private func startLiveUpdates() {
        darwinObserver = DarwinNotificationObserver(
            name: FlowBridgeConstants.liveTranscriptDidChangeDarwinName
        ) { [weak self] in
            MainActor.assumeIsolated {
                self?.applyLiveSnapshotIfNeeded()
            }
        }

        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(
            withTimeInterval: FlowBridgeConstants.keyboardSafetyRefreshInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyLiveSnapshotIfNeeded()
            }
        }
    }

    private func stopLiveUpdates() {
        darwinObserver = nil
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func applyLiveSnapshotIfNeeded() {
        let latest = LiveTranscriptStore.latest()
        refresh(live: latest)
        guard let snapshot = latest else { return }
        // Never dictate into password/secure fields.
        guard textDocumentProxy.isSecureTextEntry != true else { return }
        guard !(snapshot.isFinal && completedSessionID == snapshot.sessionID) else { return }

        if snapshot.sessionID != lastSessionID {
            lastInsertedText = ""
            lastSequence = 0
            completedSessionID = nil
            liveInsertAborted = false
            lastSessionID = snapshot.sessionID
        }

        // An error snapshot carries the message in `previewText` and an
        // EMPTY text. It must never reach the diff: the field holds the
        // words already inserted for this session, so diffing "" against it
        // would delete the user's dictation. Show the message, close the
        // session, touch nothing.
        //
        // An empty FINAL (the engine heard nothing it would commit) gets the
        // same treatment: it would otherwise erase the volatile words the
        // user watched appear. Stale words are easy to fix by hand; words
        // deleted by the keyboard are not.
        if snapshot.isError || (snapshot.isFinal && snapshot.text.isEmpty) {
            if snapshot.isError {
                stato.anteprima = snapshot.previewText
            }
            lastSequence = max(lastSequence, snapshot.sequence)
            completedSessionID = snapshot.sessionID
            return
        }

        guard !liveInsertAborted else {
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
            }
            return
        }

        guard snapshot.sequence > lastSequence else { return }
        lastSequence = snapshot.sequence

        let nextText = snapshot.text
        guard nextText != lastInsertedText else {
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
            }
            return
        }

        // Desync guard: only delete when the text before the caret still
        // ends with what we inserted. If it doesn't, deleting would eat the
        // user's own characters — stop live insertion for this session.
        guard fieldStillMatchesInsertedText() else {
            liveInsertAborted = true
            if snapshot.isFinal {
                completedSessionID = snapshot.sessionID
            }
            return
        }

        applyIncrementalDiff(from: lastInsertedText, to: nextText)
        lastInsertedText = nextText

        if snapshot.isFinal {
            completedSessionID = snapshot.sessionID
        }
    }

    /// True when the host field's context before the caret is consistent
    /// with `lastInsertedText`. The proxy context window is truncated (a few
    /// hundred chars), so when it's shorter we verify the visible tail;
    /// conservative failures abort live insertion rather than risk deleting
    /// user text.
    private func fieldStillMatchesInsertedText() -> Bool {
        guard !lastInsertedText.isEmpty else { return true }
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        guard !context.isEmpty else { return false }
        if context.count >= lastInsertedText.count {
            return context.hasSuffix(lastInsertedText)
        }
        return lastInsertedText.hasSuffix(context)
    }

    /// Replaces only the unstable tail instead of delete-all/reinsert: the
    /// committed prefix never flickers and long dictations stay smooth.
    private func applyIncrementalDiff(from old: String, to new: String) {
        let oldChars = Array(old)
        let newChars = Array(new)

        var commonPrefix = 0
        let limit = min(oldChars.count, newChars.count)
        while commonPrefix < limit, oldChars[commonPrefix] == newChars[commonPrefix] {
            commonPrefix += 1
        }

        for _ in 0..<(oldChars.count - commonPrefix) {
            textDocumentProxy.deleteBackward()
        }

        if commonPrefix < newChars.count {
            textDocumentProxy.insertText(String(newChars[commonPrefix...]))
        }
    }
}
