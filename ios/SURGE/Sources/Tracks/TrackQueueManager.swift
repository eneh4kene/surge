import Foundation

@Observable
final class TrackQueueManager {
    private(set) var queue: [Track] = []
    private(set) var nowPlaying: Track?
    private(set) var isLoading = false

    private var mode: ActivityMode = .run
    private let jamendo = JamendoService.shared
    private var seenIds: Set<String> = []
    private var currentOffset = 0

    func configure(mode: ActivityMode) {
        self.mode = mode
        queue.removeAll()
        nowPlaying = nil
        seenIds.removeAll()
        currentOffset = 0
    }

    // MARK: - Fetching

    func seedQueue(targetBpm: Int) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            var tracks = try await jamendo.fetchTracks(
                mode: mode,
                bpmRange: bpmRange(around: targetBpm),
                limit: 20,
                offset: currentOffset
            )

            // Estimate phrase boundaries since Jamendo doesn't provide beat grids
            tracks = tracks.map { t in
                var track = t
                track.estimatePhraseBoundaries()
                return track
            }

            // Filter out already-seen tracks
            let fresh = tracks.filter { !seenIds.contains($0.id) }
            seenIds.formUnion(fresh.map { $0.id })

            queue.append(contentsOf: fresh)
            currentOffset += 20
        } catch {
            // Network error — keep existing queue, session continues
        }
    }

    func dequeue(forBpm targetBpm: Int) async -> Track? {
        if queue.isEmpty { await seedQueue(targetBpm: targetBpm) }

        let compatible = queue.filter { $0.isBpmCompatible(with: targetBpm, tolerance: 15) }
        let pool = compatible.isEmpty ? queue : compatible
        guard let next = pool.first else { return nil }

        queue.removeAll { $0.id == next.id }
        nowPlaying = next

        if queue.count < 4 { Task { await seedQueue(targetBpm: targetBpm) } }

        return next
    }

    func handleBpmTransition(newBpm: Int) {
        Task { await seedQueue(targetBpm: newBpm) }
    }

    // MARK: - Private

    private func bpmRange(around bpm: Int) -> ClosedRange<Int> {
        max(60, bpm - 15)...min(200, bpm + 15)
    }
}
