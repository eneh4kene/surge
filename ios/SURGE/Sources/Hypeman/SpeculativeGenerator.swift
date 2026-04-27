import Foundation

// Speculatively pre-generates hype audio so playback is instant.
// Cache entries expire after 3 minutes; a background task tops up the cache
// whenever it drops below the low-water mark.

actor SpeculativeGenerator {
    private struct CacheEntry {
        let line: HypeLine
        let expiresAt: Date
    }

    private var cache: [String: CacheEntry] = [:]
    private let ttl: TimeInterval = 180           // 3 minutes
    private let lowWaterMark = 2
    private let highWaterMark = 5

    private let supabase: SupabaseService

    init(supabase: SupabaseService) {
        self.supabase = supabase
    }

    // MARK: - Public

    func fetchOrGenerate(
        persona: PersonaId,
        mode: ActivityMode,
        bpm: Int,
        character: DriveCharacter?
    ) async -> HypeLine? {
        evictExpired()
        let key = cacheKey(persona: persona, bpm: bpm, character: character)

        if let entry = cache[key], entry.expiresAt > Date() {
            cache.removeValue(forKey: key)
            return entry.line
        }

        return await generate(persona: persona, mode: mode, bpm: bpm, character: character)
    }

    /// Called when session is about to need audio — warms cache proactively.
    func warmCache(persona: PersonaId, mode: ActivityMode, bpm: Int, character: DriveCharacter?) async {
        evictExpired()
        let activeCount = cache.values.filter { $0.expiresAt > Date() }.count
        guard activeCount < lowWaterMark else { return }

        let toGenerate = highWaterMark - activeCount
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<toGenerate {
                group.addTask {
                    _ = await self.generate(
                        persona: persona, mode: mode, bpm: bpm, character: character
                    )
                }
            }
        }
    }

    // MARK: - Private

    private func generate(
        persona: PersonaId,
        mode: ActivityMode,
        bpm: Int,
        character: DriveCharacter?
    ) async -> HypeLine? {
        do {
            let line = try await supabase.generateHypeLine(
                persona: persona,
                mode: mode,
                bpm: bpm,
                character: character
            )
            let key = cacheKey(persona: persona, bpm: roundedBpm(bpm), character: character)
            cache[key] = CacheEntry(line: line, expiresAt: Date().addingTimeInterval(ttl))
            return line
        } catch {
            return nil
        }
    }

    private func evictExpired() {
        let now = Date()
        cache = cache.filter { $0.value.expiresAt > now }
    }

    private func cacheKey(persona: PersonaId, bpm: Int, character: DriveCharacter?) -> String {
        let charPart = character?.rawValue ?? "none"
        return "\(persona.rawValue)-\(roundedBpm(bpm))-\(charPart)-\(UUID().uuidString.prefix(4))"
    }

    private func roundedBpm(_ bpm: Int) -> Int {
        (bpm / 10) * 10   // bucket to nearest 10 to reuse entries across small BPM drifts
    }
}
