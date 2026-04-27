import Foundation
import Observation

// MARK: - State

enum SessionPhase: Equatable {
    case idle
    case preparing
    case active
    case paused
    case ending
    case ended
}

enum AudioPhase: Equatable {
    case silent
    case playing(trackId: String, bpm: Int)
    case crossfading(fromBpm: Int, toBpm: Int)
}

enum HypePhase: Equatable {
    case idle
    case generating
    case ready(lineId: String)
    case speaking
    case silenced
    case error
}

struct SessionState: Equatable {
    var session:   SessionPhase  = .idle
    var audio:     AudioPhase    = .silent
    var hype:      HypePhase     = .idle
    var gps:       GPSState      = .tracking
    var character: DriveCharacter?
}

// MARK: - Events

enum SessionEvent {
    case start(mode: ActivityMode, userId: String)
    case pause
    case resume
    case end
    case speedUpdate(SpeedUpdate)
    case driveSnapshotUpdate(DriveSnapshot)
    case trackLoaded(trackId: String, bpm: Int, phraseBoundaries: [TimeInterval])
    case crossfadeComplete(newBpm: Int)
    case playbackEnded
    case hypeLineReady(line: HypeLine)
    case hypeSpeakComplete
    case hypeError
    case hypeToggle(enabled: Bool)
    case gpsStateChanged(GPSState)
}

// MARK: - Machine

@MainActor
final class SessionMachine: ObservableObject {
    @Published private(set) var state = SessionState()

    private var capabilities: SessionCapabilities = .standard
    private var mode: ActivityMode = .run
    private var userId: String = ""

    private var bpmEngine: BpmEngine
    private let driveEngine: DriveCharacterEngine
    private let speedModule: SpeedInputModule
    private let audioEngine: SurgeAudioEngine
    private let hypemanEngine: HypemanEngine
    private let crossfadeScheduler: CrossfadeScheduler
    private let trackQueue: TrackQueueManager

    init(
        speedModule: SpeedInputModule,
        audioEngine: SurgeAudioEngine,
        hypemanEngine: HypemanEngine,
        supabase: SupabaseService = .shared
    ) {
        self.speedModule        = speedModule
        self.audioEngine        = audioEngine
        self.hypemanEngine      = hypemanEngine
        self.bpmEngine          = BpmEngine(mode: .run)
        self.driveEngine        = DriveCharacterEngine()
        self.crossfadeScheduler = CrossfadeScheduler()
        self.trackQueue         = TrackQueueManager()
    }

    // MARK: - Send

    func send(_ event: SessionEvent) {
        switch (state.session, event) {

        case (.idle, .start(let m, let uid)):
            mode   = m
            userId = uid
            bpmEngine = BpmEngine(mode: m)
            state.session = .preparing
            trackQueue.configure(mode: m)
            Task { await prepare() }

        case (.preparing, .trackLoaded(let id, let bpm, let boundaries)):
            crossfadeScheduler.setPhraseBoundaries(boundaries)
            crossfadeScheduler.setBpm(bpm)
            bpmEngine.recordTransition(bpm: bpm)
            state.audio   = .playing(trackId: id, bpm: bpm)
            state.session = .active
            scheduleFirstHypeLine()

        case (.active, .speedUpdate(let update)):
            state.gps = speedModule.gpsState
            if mode == .drive { handleDriveUpdate(update) }
            handleSpeedUpdate(update)

        case (.active, .driveSnapshotUpdate(let snapshot)):
            state.character = snapshot.character

        case (.active, .gpsStateChanged(let gps)):
            state.gps = gps

        case (.active, .crossfadeComplete(let newBpm)):
            guard case .crossfading(_, let toBpm) = state.audio, newBpm == toBpm else { break }
            crossfadeScheduler.setBpm(newBpm)
            bpmEngine.recordTransition(bpm: newBpm)
            state.audio = .playing(trackId: currentTrackId ?? "", bpm: newBpm)
            trackQueue.handleBpmTransition(newBpm: newBpm)

        case (_, .playbackEnded):
            Task { await loadNextTrack() }

        case (.active, .hypeLineReady(let line)):
            guard capabilities.hypemanEnabled else { break }
            if case .silenced = state.hype { break }
            state.hype = .speaking
            audioEngine.scheduleHypeLine(line)

        case (_, .hypeSpeakComplete):
            state.hype = .idle
            scheduleNextHypeLine()

        case (_, .hypeError):
            state.hype = .error

        case (_, .hypeToggle(let enabled)):
            handleHypeToggle(enabled: enabled)

        case (.active, .pause):
            audioEngine.pause()
            speedModule.stop()
            state.session = .paused

        case (.paused, .resume):
            audioEngine.resume()
            speedModule.start(mode: mode)
            state.session = .active

        case (_, .end):
            state.session = .ending
            audioEngine.stop()
            speedModule.stop()
            hypemanEngine.cancel()
            state.session = .ended

        default:
            break
        }
    }

    // MARK: - Private: prepare

    private func prepare() async {
        capabilities = await resolveCapabilities(userId: userId, mode: mode)

        speedModule.start(mode: mode)
        speedModule.onUpdate = { [weak self] update in
            Task { @MainActor [weak self] in self?.send(.speedUpdate(update)) }
        }

        await loadNextTrack()
    }

    // MARK: - Private: track loading

    private func loadNextTrack() async {
        let targetBpm = currentBpm ?? defaultBpm(mode)

        guard let track = await trackQueue.dequeue(forBpm: targetBpm) else {
            // Queue exhausted or network error — retry after a short delay
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await loadNextTrack()
            return
        }

        guard let streamURL = track.streamURL else {
            await loadNextTrack()
            return
        }

        audioEngine.loadTrack(from: streamURL) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    let bpm = track.bpm > 0 ? track.bpm : targetBpm
                    self.send(.trackLoaded(
                        trackId:          track.id,
                        bpm:              bpm,
                        phraseBoundaries: track.phraseBoundaries
                    ))
                    // Start playing the first track
                    if case .preparing = self.state.session {
                        self.audioEngine.playActive()
                    }
                case .failure:
                    // Bad stream — skip to next
                    await self.loadNextTrack()
                }
            }
        }
    }

    // MARK: - Private: speed & drive

    private func handleSpeedUpdate(_ update: SpeedUpdate) {
        guard case .active = state.session else { return }
        guard case .playing(_, let currentBpm) = state.audio else { return }

        let decision = bpmEngine.evaluate(
            speedKmh: update.smoothedKmh,
            driveCharacter: mode == .drive ? (state.character ?? .commute) : nil,
            now: update.timestamp
        )

        if case .transition(let toBpm) = decision, toBpm != currentBpm {
            let boundary = crossfadeScheduler.nextBoundary(minOffset: 8) ?? 8
            state.audio = .crossfading(fromBpm: currentBpm, toBpm: toBpm)

            // Pre-load the incoming track before the crossfade fires
            Task { await preloadForBpm(toBpm) }

            audioEngine.scheduleCrossfade(toBpm: toBpm, at: boundary) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.send(.crossfadeComplete(newBpm: toBpm))
                }
            }
        }
    }

    private func handleDriveUpdate(_ update: SpeedUpdate) {
        let snapshot = driveEngine.update(speedKmh: update.smoothedKmh, timestamp: update.timestamp)
        send(.driveSnapshotUpdate(snapshot))
    }

    private func preloadForBpm(_ bpm: Int) async {
        guard let track = await trackQueue.dequeue(forBpm: bpm),
              let url = track.streamURL else { return }
        audioEngine.loadTrack(from: url) { _ in }
    }

    // MARK: - Private: hypeman

    private func handleHypeToggle(enabled: Bool) {
        guard capabilities.hypemanToggleable else {
            PostHogService.shared.captureHypemanToggleAttempt(
                participantId: capabilities.researchParticipantId ?? "unknown",
                attemptedValue: enabled
            )
            return
        }
        if enabled {
            if case .silenced = state.hype {
                state.hype = .idle
                scheduleNextHypeLine()
            }
        } else {
            state.hype = .silenced
        }
    }

    private func scheduleFirstHypeLine() {
        guard capabilities.hypemanEnabled else { return }
        state.hype = .generating
        Task {
            if let line = await hypemanEngine.generateOpener(mode: mode) {
                send(.hypeLineReady(line: line))
            }
        }
    }

    private func scheduleNextHypeLine() {
        guard capabilities.hypemanEnabled, state.hype != .silenced else { return }
        state.hype = .generating
        Task {
            if let line = await hypemanEngine.generateNext(
                mode: mode, bpm: currentBpm ?? 120, character: state.character
            ) {
                send(.hypeLineReady(line: line))
            }
        }
    }

    // MARK: - Private: helpers

    private var currentTrackId: String? {
        switch state.audio {
        case .playing(let id, _): return id
        default: return nil
        }
    }

    private var currentBpm: Int? {
        switch state.audio {
        case .playing(_, let bpm):        return bpm
        case .crossfading(_, let toBpm):  return toBpm
        default:                          return nil
        }
    }

    private func defaultBpm(_ mode: ActivityMode) -> Int {
        switch mode {
        case .run:   return 120
        case .cycle: return 110
        case .drive: return 95
        }
    }
}
