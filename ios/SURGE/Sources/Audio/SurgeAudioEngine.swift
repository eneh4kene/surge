import AVFoundation
import Foundation

// MARK: - Channel IDs

private enum Channel { case playerA, playerB, hype }

// MARK: - Engine

final class SurgeAudioEngine {
    private let engine = AVAudioEngine()

    private let playerA    = AVAudioPlayerNode()
    private let playerB    = AVAudioPlayerNode()
    private let hypePlayer = AVAudioPlayerNode()

    private let gainA    = AVAudioMixerNode()
    private let gainB    = AVAudioMixerNode()
    private let gainHype = AVAudioMixerNode()

    private let mainMixer: AVAudioMixerNode
    private var isPlayerAActive = true

    private var crossfadeTimer: Timer?
    private let crossfadeDuration: TimeInterval = 4.0

    // MARK: - Init

    init() {
        mainMixer = engine.mainMixerNode

        engine.attach(playerA);    engine.attach(gainA)
        engine.attach(playerB);    engine.attach(gainB)
        engine.attach(hypePlayer); engine.attach(gainHype)

        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(playerA,    to: gainA,    format: format)
        engine.connect(playerB,    to: gainB,    format: format)
        engine.connect(hypePlayer, to: gainHype, format: format)
        engine.connect(gainA,      to: mainMixer, format: format)
        engine.connect(gainB,      to: mainMixer, format: format)
        engine.connect(gainHype,   to: mainMixer, format: format)

        gainA.outputVolume    = 1.0
        gainB.outputVolume    = 0.0
        gainHype.outputVolume = 1.0

        configureAudioSession()
    }

    // MARK: - Playback control

    func start() throws {
        try engine.start()
    }

    func stop() {
        crossfadeTimer?.invalidate()
        playerA.stop(); playerB.stop(); hypePlayer.stop()
        engine.stop()
    }

    func pause() {
        playerA.pause(); playerB.pause(); hypePlayer.pause()
    }

    func resume() {
        if isPlayerAActive { playerA.play() } else { playerB.play() }
        hypePlayer.play()
    }

    /// Starts playback of whatever is loaded into the active player slot.
    func playActive() {
        if isPlayerAActive { playerA.play() } else { playerB.play() }
    }

    // MARK: - Load track

    /// Downloads a remote stream URL to a temp file, then buffers it into the standby player.
    func loadTrack(from streamURL: URL, onComplete: @escaping (Result<Void, Error>) -> Void) {
        Task {
            do {
                let localURL = try await download(streamURL)
                let file = try AVAudioFile(forReading: localURL)
                let standby = isPlayerAActive ? playerB : playerA
                standby.stop()
                standby.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in }
                onComplete(.success(()))
            } catch {
                onComplete(.failure(error))
            }
        }
    }

    private func download(_ url: URL) async throws -> URL {
        let (data, _) = try await URLSession.shared.data(from: url)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(url.lastPathComponent + ".mp3")
        try data.write(to: dest)
        return dest
    }

    // MARK: - Crossfade

    /// Schedule a crossfade to fire at `boundary` seconds from now.
    func scheduleCrossfade(toBpm: Int, at boundary: TimeInterval, completion: @escaping () -> Void) {
        let delay = max(0, boundary)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.executeCrossfade(completion: completion)
        }
    }

    private func executeCrossfade(completion: @escaping () -> Void) {
        let incomingGain: AVAudioMixerNode  = isPlayerAActive ? gainB    : gainA
        let outgoingGain: AVAudioMixerNode  = isPlayerAActive ? gainA    : gainB
        let inPlayer: AVAudioPlayerNode     = isPlayerAActive ? playerB  : playerA
        let outPlayer: AVAudioPlayerNode    = isPlayerAActive ? playerA  : playerB

        inPlayer.play()

        let steps    = 40
        let stepTime = crossfadeDuration / Double(steps)
        var step     = 0

        crossfadeTimer?.invalidate()
        crossfadeTimer = Timer.scheduledTimer(withTimeInterval: stepTime, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            step += 1
            let t = Double(step) / Double(steps)
            incomingGain.outputVolume = Float(sin(t * .pi / 2))
            outgoingGain.outputVolume = Float(cos(t * .pi / 2))

            if step >= steps {
                timer.invalidate()
                outPlayer.stop()
                outgoingGain.outputVolume = 0
                incomingGain.outputVolume = 1
                self.isPlayerAActive.toggle()
                completion()
            }
        }
        RunLoop.main.add(crossfadeTimer!, forMode: .common)
    }

    // MARK: - Hypeman channel

    func scheduleHypeLine(_ line: HypeLine) {
        guard let url = line.audioURL else { return }
        guard let file = try? AVAudioFile(forReading: url) else { return }
        hypePlayer.stop()
        hypePlayer.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in }
        hypePlayer.play()
    }

    func setHypeVolume(_ volume: Float) {
        gainHype.outputVolume = volume
    }

    // MARK: - Audio session

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback,
            mode: .default,
            options: [.mixWithOthers, .allowBluetooth, .allowBluetoothA2DP, .allowAirPlay]
        )
        try? session.setActive(true)
    }
}
