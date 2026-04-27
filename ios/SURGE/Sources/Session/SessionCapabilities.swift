import Foundation
import PostHog

struct SessionCapabilities {
    let adaptiveBpm:         Bool
    let hypemanEnabled:      Bool    // initial state
    let hypemanToggleable:   Bool    // false for research participants
    let controlBpm:          Int?    // non-nil only in control condition
    let researchParticipantId: String?

    static let standard = SessionCapabilities(
        adaptiveBpm:           true,
        hypemanEnabled:        true,
        hypemanToggleable:     true,
        controlBpm:            nil,
        researchParticipantId: nil
    )
}

// MARK: - PostHog Resolution

func resolveCapabilities(userId: String, mode: ActivityMode) async -> SessionCapabilities {
    let variant = PostHogSDK.shared.getFeatureFlag("adaptive-bpm-study") as? String

    switch variant {
    case ResearchVariant.control.rawValue:
        let bpm = await remoteControlBpm(mode: mode)
        return SessionCapabilities(
            adaptiveBpm:           false,
            hypemanEnabled:        false,
            hypemanToggleable:     false,
            controlBpm:            bpm,
            researchParticipantId: userId
        )

    case ResearchVariant.surgeActive.rawValue:
        return SessionCapabilities(
            adaptiveBpm:           true,
            hypemanEnabled:        true,
            hypemanToggleable:     false,   // clean experimental conditions
            controlBpm:            nil,
            researchParticipantId: userId
        )

    default:
        return .standard
    }
}

private func remoteControlBpm(mode: ActivityMode) async -> Int {
    let key = "control_bpm_\(mode.rawValue)"
    if let value = PostHogSDK.shared.getFeatureFlag(key) as? Int {
        return value
    }
    return defaultControlBpm(mode)
}

private func defaultControlBpm(_ mode: ActivityMode) -> Int {
    switch mode {
    case .run:   return 130
    case .cycle: return 125
    case .drive: return 110
    }
}
