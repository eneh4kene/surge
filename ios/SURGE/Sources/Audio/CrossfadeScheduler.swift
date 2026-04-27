import Foundation
import AVFoundation

final class CrossfadeScheduler {
    private var phraseBoundaries: [TimeInterval] = []
    private var playerNode: AVAudioPlayerNode?
    private var audioFile: AVAudioFile?
    private var currentBpm: Int = 120

    func setPhraseBoundaries(_ boundaries: [TimeInterval]) {
        phraseBoundaries = boundaries.sorted()
    }

    func setBpm(_ bpm: Int) {
        currentBpm = bpm
        if phraseBoundaries.isEmpty {
            phraseBoundaries = estimatedBoundaries(bpm: bpm, duration: 300)
        }
    }

    func attachPlayer(_ node: AVAudioPlayerNode, file: AVAudioFile) {
        playerNode = node
        audioFile = file
    }

    /// Returns seconds-from-now until the next usable phrase boundary,
    /// enforcing an 8-second minimum buffer ahead of the playhead.
    func nextBoundary(minOffset: TimeInterval = 8) -> TimeInterval? {
        let playhead = currentPlayheadTime()
        let earliest = playhead + minOffset

        if let boundary = phraseBoundaries.first(where: { $0 >= earliest }) {
            return boundary - playhead
        }

        // No pre-computed boundary qualifies — fall back to next estimated phrase
        let phraseLength = estimatedPhraseLength(bpm: currentBpm)
        let elapsed = playhead.truncatingRemainder(dividingBy: phraseLength)
        let toNextPhrase = phraseLength - elapsed
        let candidate = toNextPhrase < minOffset ? toNextPhrase + phraseLength : toNextPhrase
        return candidate
    }

    // MARK: - Private

    private func currentPlayheadTime() -> TimeInterval {
        guard
            let node = playerNode,
            let lastRenderTime = node.lastRenderTime,
            let playerTime = node.playerTime(forNodeTime: lastRenderTime),
            let file = audioFile,
            file.processingFormat.sampleRate > 0
        else { return 0 }
        return Double(playerTime.sampleTime) / file.processingFormat.sampleRate
    }

    private func estimatedPhraseLength(bpm: Int) -> TimeInterval {
        8.0 * 4.0 * (60.0 / Double(max(1, bpm)))
    }

    private func estimatedBoundaries(bpm: Int, duration: TimeInterval) -> [TimeInterval] {
        let phrase = estimatedPhraseLength(bpm: bpm)
        var boundaries: [TimeInterval] = []
        var t = phrase
        while t < duration { boundaries.append(t); t += phrase }
        return boundaries
    }
}
