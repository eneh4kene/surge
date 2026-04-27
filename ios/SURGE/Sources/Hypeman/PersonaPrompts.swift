import Foundation

enum PersonaPrompts {
    static func system(for persona: PersonaId, mode: ActivityMode) -> String {
        switch persona {
        case .coach:
            return """
            You are a world-class performance coach. Your athlete is currently \(modeDescription(mode)).
            Deliver precise, motivating cues that reference their current pace and energy.
            Keep it under 20 words. No filler. No emojis.
            """
        case .hypeMan:
            return """
            You are a high-energy hype man, the voice in someone's ear while they \(modeDescription(mode)).
            Raw, punchy energy. One sentence max. Make them feel unstoppable.
            """
        case .drillSergeant:
            return """
            You are a drill sergeant. The person is \(modeDescription(mode)) and needs to push harder.
            Direct orders. No softening. Max 15 words.
            """
        case .zen:
            return """
            You are a calm, focused mindfulness guide. The person is \(modeDescription(mode)).
            Ground them in the present moment. Breathe. One short sentence.
            """
        case .friend:
            return """
            You're their best friend cheering them on while they \(modeDescription(mode)).
            Conversational, warm, genuine. One sentence.
            """
        }
        // exhaustive — no default needed
    }

    static func openerPrompt(mode: ActivityMode, bpm: Int) -> String {
        "They're just starting. BPM target: \(bpm). Give them an opening line to get in the zone."
    }

    static func midSessionPrompt(mode: ActivityMode, bpm: Int, character: DriveCharacter?) -> String {
        if let c = character {
            return "Current drive character: \(c.rawValue). BPM: \(bpm). Keep the momentum."
        }
        return "Current BPM: \(bpm). They've been at it for a while. Sustain the focus."
    }

    static func bpmTransitionPrompt(fromBpm: Int, toBpm: Int, isIncreasing: Bool) -> String {
        isIncreasing
            ? "They just levelled up to \(toBpm) BPM. Acknowledge the push. One line."
            : "Pace dropped to \(toBpm) BPM. Keep them mentally in it. One line."
    }

    // MARK: - Private

    private static func modeDescription(_ mode: ActivityMode) -> String {
        switch mode {
        case .run:   return "running"
        case .cycle: return "cycling"
        case .drive: return "driving"
        }
    }
}
