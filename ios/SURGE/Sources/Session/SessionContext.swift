import Foundation
import Observation

@Observable
final class SessionContext {
    // Resolved on session start — read-only after that
    private(set) var mode: ActivityMode = .run
    private(set) var capabilities: SessionCapabilities = .standard

    // Live signal
    private(set) var currentBpm: Int = 0
    private(set) var speedKmh: Double = 0
    private(set) var gpsState: GPSState = .tracking
    private(set) var driveCharacter: DriveCharacter?

    // Audio
    private(set) var isPlaying: Bool = false
    private(set) var isCrossfading: Bool = false
    private(set) var nowPlayingTitle: String = ""
    private(set) var nowPlayingArtist: String = ""

    // Hypeman
    private(set) var hypemanActive: Bool = true      // user-facing on/off
    private(set) var lastHypeLine: String = ""

    // Session stats
    private(set) var sessionStartedAt: Date?
    private(set) var elapsedSeconds: Int = 0
    private(set) var bpmTransitionCount: Int = 0

    // MARK: - Internal updates (called by SessionMachine)

    func configure(mode: ActivityMode, capabilities: SessionCapabilities) {
        self.mode = mode
        self.capabilities = capabilities
        self.hypemanActive = capabilities.hypemanEnabled
        self.sessionStartedAt = Date()
    }

    func update(speed: SpeedUpdate) {
        self.speedKmh = speed.smoothedKmh
    }

    func update(gpsState: GPSState) {
        self.gpsState = gpsState
    }

    func update(driveCharacter: DriveCharacter) {
        self.driveCharacter = driveCharacter
    }

    func update(bpm: Int) {
        self.currentBpm = bpm
    }

    func beginCrossfade(toBpm: Int) {
        self.isCrossfading = true
    }

    func completeCrossfade(bpm: Int) {
        self.currentBpm = bpm
        self.isCrossfading = false
        self.bpmTransitionCount += 1
    }

    func update(nowPlaying title: String, artist: String) {
        self.nowPlayingTitle = title
        self.nowPlayingArtist = artist
    }

    func setHypemanActive(_ active: Bool) {
        self.hypemanActive = active
    }

    func setLastHypeLine(_ line: String) {
        self.lastHypeLine = line
    }

    func tick() {
        guard sessionStartedAt != nil else { return }
        elapsedSeconds += 1
    }

    func reset() {
        currentBpm = 0
        speedKmh = 0
        gpsState = .tracking
        driveCharacter = nil
        isPlaying = false
        isCrossfading = false
        nowPlayingTitle = ""
        nowPlayingArtist = ""
        hypemanActive = true
        lastHypeLine = ""
        sessionStartedAt = nil
        elapsedSeconds = 0
        bpmTransitionCount = 0
    }

    // MARK: - Computed

    var elapsedFormatted: String {
        let m = elapsedSeconds / 60
        let s = elapsedSeconds % 60
        return String(format: "%d:%02d", m, s)
    }

    var hypemanToggleAllowed: Bool {
        capabilities.hypemanToggleable
    }
}
