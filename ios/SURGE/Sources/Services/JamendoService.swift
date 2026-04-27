import Foundation

// Jamendo API v3 — free, Creative Commons licensed music catalog.
// Register for a free client_id at: https://developer.jamendo.com/v3.0

final class JamendoService {
    static let shared = JamendoService()

    private let baseURL = "https://api.jamendo.com/v3.0"
    private var clientId: String { Config.jamendoClientId }

    private init() {}

    // MARK: - Track search

    func fetchTracks(
        mode: ActivityMode,
        bpmRange: ClosedRange<Int>,
        limit: Int = 20,
        offset: Int = 0
    ) async throws -> [Track] {
        var components = URLComponents(string: "\(baseURL)/tracks/")!
        components.queryItems = [
            .init(name: "client_id",     value: clientId),
            .init(name: "format",        value: "json"),
            .init(name: "limit",         value: String(limit)),
            .init(name: "offset",        value: String(offset)),
            .init(name: "bpm_min",       value: String(bpmRange.lowerBound)),
            .init(name: "bpm_max",       value: String(bpmRange.upperBound)),
            .init(name: "include",       value: "musicinfo"),
            .init(name: "audioformat",   value: "mp31"),          // 128kbps — free tier
            .init(name: "order",         value: "popularity_week"),
            .init(name: "tags",          value: modeTags(mode)),
            .init(name: "groupby",       value: "artist_id"),     // avoid artist repeats
        ]

        guard let url = components.url else { throw JamendoError.invalidURL }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw JamendoError.httpError
        }

        let decoded = try JSONDecoder().decode(JamendoResponse.self, from: data)
        return decoded.results.compactMap { Track(jamendo: $0, mode: mode) }
    }

    // MARK: - Private

    private func modeTags(_ mode: ActivityMode) -> String {
        switch mode {
        case .run:   return "energetic electronic upbeat"
        case .cycle: return "rock electronic indie"
        case .drive: return "ambient chill lounge"
        }
    }
}

// MARK: - Jamendo API types

private struct JamendoResponse: Decodable {
    let results: [JamendoTrack]
}

struct JamendoTrack: Decodable {
    let id: String
    let name: String
    let artist_name: String
    let audio: String           // stream URL
    let duration: Int           // seconds
    let musicinfo: MusicInfo?

    struct MusicInfo: Decodable {
        let tags: Tags?
        struct Tags: Decodable {
            let genres: [String]?
            let instruments: [String]?
            let vartags: [String]?
        }
    }
}

enum JamendoError: Error {
    case invalidURL
    case httpError
}

// MARK: - Track initialiser from Jamendo response

extension Track {
    init?(jamendo j: JamendoTrack, mode: ActivityMode) {
        guard let streamURL = URL(string: j.audio) else { return nil }

        self.id              = "jamendo_\(j.id)"
        self.title           = j.name
        self.artist          = j.artist_name
        self.bpm             = 0                // filled after BPM detection or from metadata
        self.durationSeconds = Double(j.duration)
        self.genre           = j.musicinfo?.tags?.genres?.first ?? "unknown"
        self.mood            = "unknown"
        self.energyBand      = mode == .drive ? .low : .high
        self.key             = "unknown"
        self.phraseBoundaries = []              // estimated at runtime from BPM
        self.storagePath     = ""               // not used for Jamendo
        self.streamURL       = streamURL
    }
}
