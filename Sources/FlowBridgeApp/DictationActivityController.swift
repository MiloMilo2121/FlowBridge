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
    func start(sessionID: UUID, startedAt: Date, isMeeting: Bool = false) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        end(immediately: true)

        let state = DictationActivityAttributes.ContentState(
            phase: .recording,
            transcriptPreview: "",
            startedAt: startedAt
        )
        activity = try? Activity<DictationActivityAttributes>.request(
            attributes: DictationActivityAttributes(sessionID: sessionID, isMeeting: isMeeting),
            content: ActivityContent(state: state, staleDate: nil)
        )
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

    /// Shows the final state briefly, then dismisses.
    func finish(transcriptPreview: String, startedAt: Date, failed: Bool = false) {
        guard let activity else { return }
        self.activity = nil

        let state = DictationActivityAttributes.ContentState(
            phase: failed ? .failed : .ready,
            transcriptPreview: transcriptPreview,
            startedAt: startedAt
        )
        enqueue {
            await activity.end(
                ActivityContent(state: state, staleDate: nil),
                dismissalPolicy: .after(.now + FlowBridgeConstants.liveActivityIdleDismissSeconds)
            )
        }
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
