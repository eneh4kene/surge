import Foundation

final class HypemanEngine {
    private var persona: PersonaId = .hypeMan
    private let generator: SpeculativeGenerator
    private var generationTask: Task<Void, Never>?
    private var isCancelled = false

    init(supabase: SupabaseService) {
        self.generator = SpeculativeGenerator(supabase: supabase)
    }

    // MARK: - Configuration

    func setPersona(_ persona: PersonaId) {
        self.persona = persona
    }

    // MARK: - Generation

    func generateOpener(mode: ActivityMode) async -> HypeLine? {
        guard !isCancelled else { return nil }
        return await generator.fetchOrGenerate(
            persona: persona,
            mode: mode,
            bpm: defaultOpeningBpm(mode),
            character: nil
        )
    }

    func generateNext(
        mode: ActivityMode,
        bpm: Int,
        character: DriveCharacter?
    ) async -> HypeLine? {
        guard !isCancelled else { return nil }

        // Warm cache in parallel while we fetch the immediate next line
        Task {
            await generator.warmCache(persona: persona, mode: mode, bpm: bpm, character: character)
        }

        return await generator.fetchOrGenerate(
            persona: persona,
            mode: mode,
            bpm: bpm,
            character: character
        )
    }

    func generateTransitionLine(fromBpm: Int, toBpm: Int, mode: ActivityMode) async -> HypeLine? {
        guard !isCancelled else { return nil }
        return await generator.fetchOrGenerate(
            persona: persona,
            mode: mode,
            bpm: toBpm,
            character: nil
        )
    }

    func cancel() {
        isCancelled = true
        generationTask?.cancel()
    }

    func reset() {
        isCancelled = false
    }

    // MARK: - Private

    private func defaultOpeningBpm(_ mode: ActivityMode) -> Int {
        switch mode {
        case .run:   return 120
        case .cycle: return 110
        case .drive: return 100
        }
    }
}
