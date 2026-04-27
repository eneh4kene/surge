import Foundation

// MARK: - Activity

enum ActivityMode: String, Codable, CaseIterable, Identifiable {
    case run, cycle, drive
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .run:   return "Run"
        case .cycle: return "Cycle"
        case .drive: return "Drive"
        }
    }

    var calibrationDuration: TimeInterval {
        self == .drive ? 15 : 30
    }
}

// MARK: - Drive

enum DriveCharacter: String, Codable, CaseIterable {
    case urban, commute, cruise, spirited
    case lateNight = "late_night"

    var displayName: String {
        switch self {
        case .urban:     return "Urban"
        case .commute:   return "Commute"
        case .cruise:    return "Cruise"
        case .spirited:  return "Spirited"
        case .lateNight: return "Late Night"
        }
    }

    var systemImageName: String {
        switch self {
        case .urban:     return "building.2.fill"
        case .commute:   return "road.lanes"
        case .cruise:    return "highway"
        case .spirited:  return "bolt.car.fill"
        case .lateNight: return "moon.stars.fill"
        }
    }
}

struct DriveSnapshot: Equatable {
    let character: DriveCharacter
    let avgSpeedKmh: Double
    let accelerationVariance: Double
    let isAccelerating: Bool
    let inTunnel: Bool
    let confidence: Double
}

// MARK: - Persona

enum PersonaId: String, Codable, CaseIterable, Identifiable {
    case hypeMan        = "hype_man"
    case coach
    case drillSergeant  = "drill_sergeant"
    case zen
    case friend

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hypeMan:       return "Hype Man"
        case .coach:         return "The Coach"
        case .drillSergeant: return "Drill Sergeant"
        case .zen:           return "Zen"
        case .friend:        return "Friend"
        }
    }

    func isAvailableIn(_ mode: ActivityMode) -> Bool {
        guard mode == .drive else { return true }
        return self != .coach && self != .drillSergeant
    }

    func defaultFor(_ mode: ActivityMode) -> Bool {
        switch mode {
        case .run, .cycle: return self == .hypeMan
        case .drive:       return self == .zen
        }
    }
}

// MARK: - Track

enum EnergyBand: String, Codable, CaseIterable {
    case low, medium, high

    var displayName: String {
        switch self {
        case .low:    return "Low"
        case .medium: return "Medium"
        case .high:   return "High"
        }
    }
}

// MARK: - Hype

struct HypeLine: Identifiable, Codable {
    let id: String
    let text: String
    let audioURL: URL?

    init(id: String = UUID().uuidString, text: String, audioURL: URL? = nil) {
        self.id       = id
        self.text     = text
        self.audioURL = audioURL
    }

    // Codable support for URL
    enum CodingKeys: String, CodingKey { case id, text, audioURL }

    init(from decoder: Decoder) throws {
        let c       = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decode(String.self, forKey: .id)
        text        = try c.decode(String.self, forKey: .text)
        let urlStr  = try c.decodeIfPresent(String.self, forKey: .audioURL)
        audioURL    = urlStr.flatMap { URL(string: $0) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,                    forKey: .id)
        try c.encode(text,                  forKey: .text)
        try c.encodeIfPresent(audioURL?.absoluteString, forKey: .audioURL)
    }
}

// MARK: - Session

enum GPSState: Equatable {
    case tracking, degraded, tunnel, lost
}

enum SpeedTrend: String, Codable {
    case climbing, dropping, steady
}

// MARK: - Research

enum ResearchVariant: String {
    case surgeActive = "surge_active"
    case control
}
