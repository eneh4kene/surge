import Foundation
import PostHog

final class PostHogService {
    static let shared = PostHogService()
    private init() {}

    func configure(apiKey: String) {
        let config = PostHogConfig(apiKey: apiKey)
        config.captureApplicationLifecycleEvents = true
        config.captureScreenViews = false       // we name screens manually
        PostHogSDK.shared.setup(config)
    }

    func identify(userId: String, properties: [String: Any] = [:]) {
        PostHogSDK.shared.identify(userId, userProperties: properties)
    }

    func capture(_ event: String, properties: [String: Any] = [:]) {
        PostHogSDK.shared.capture(event, properties: properties)
    }

    func screen(_ name: String, properties: [String: Any] = [:]) {
        PostHogSDK.shared.screen(name, properties: properties)
    }

    func getFeatureFlag(_ key: String) -> Any? {
        PostHogSDK.shared.getFeatureFlag(key)
    }

    // MARK: - Typed session events

    func captureSessionStarted(mode: ActivityMode, isResearchParticipant: Bool) {
        capture("session_started", properties: [
            "mode": mode.rawValue,
            "research_participant": isResearchParticipant
        ])
    }

    func captureSessionEnded(
        mode: ActivityMode,
        durationSeconds: Int,
        bpmTransitions: Int,
        isResearchParticipant: Bool
    ) {
        capture("session_ended", properties: [
            "mode": mode.rawValue,
            "duration_seconds": durationSeconds,
            "bpm_transitions": bpmTransitions,
            "research_participant": isResearchParticipant
        ])
    }

    func captureBpmTransition(from: Int, to: Int, mode: ActivityMode) {
        capture("bpm_transition", properties: [
            "from_bpm": from,
            "to_bpm": to,
            "mode": mode.rawValue
        ])
    }

    func captureHypemanToggleAttempt(participantId: String, attemptedValue: Bool) {
        capture("hypeman_toggle_attempted_research", properties: [
            "participant_id": participantId,
            "attempted_value": attemptedValue
        ])
    }
}
