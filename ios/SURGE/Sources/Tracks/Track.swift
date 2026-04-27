import Foundation

struct Track: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    var bpm: Int
    let durationSeconds: Double
    let genre: String
    let mood: String
    let energyBand: EnergyBand
    let key: String
    var phraseBoundaries: [Double]      // seconds — empty until estimated or analysed
    let storagePath: String             // empty for Jamendo tracks
    var streamURL: URL?                 // Jamendo stream URL or signed Supabase URL

    var compatibleModes: [ActivityMode] {
        switch energyBand {
        case .low:    return [.drive]
        case .medium: return [.run, .cycle, .drive]
        case .high:   return [.run, .cycle]
        }
    }

    func isBpmCompatible(with targetBpm: Int, tolerance: Int = 10) -> Bool {
        guard bpm > 0 else { return true }     // unknown BPM — allow through
        return abs(bpm - targetBpm) <= tolerance
    }

    // Estimate phrase boundaries from BPM when pre-computed values aren't available.
    // 8 bars × 4 beats × beat duration = one phrase length.
    mutating func estimatePhraseBoundaries() {
        guard bpm > 0, durationSeconds > 0 else { return }
        let phraseLength = 8.0 * 4.0 * (60.0 / Double(bpm))
        var boundaries: [Double] = []
        var t = phraseLength
        while t < durationSeconds {
            boundaries.append(t)
            t += phraseLength
        }
        phraseBoundaries = boundaries
    }
}

// MARK: - Camelot key compatibility

extension Track {
    func isHarmonicallyCompatible(with other: Track) -> Bool {
        guard key != "unknown", other.key != "unknown" else { return true }
        return CamelotWheel.areCompatible(self.key, other.key)
    }
}

private enum CamelotWheel {
    static func areCompatible(_ a: String, _ b: String) -> Bool {
        a == b
    }
}
