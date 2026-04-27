import Foundation
import Supabase

final class SupabaseService {
    static let shared = SupabaseService()

    private let client: SupabaseClient

    private init() {
        guard
            let urlString = ProcessInfo.processInfo.environment["SUPABASE_URL"],
            let url = URL(string: urlString),
            let key = ProcessInfo.processInfo.environment["SUPABASE_ANON_KEY"]
        else {
            fatalError("Missing SUPABASE_URL or SUPABASE_ANON_KEY environment variables")
        }
        client = SupabaseClient(supabaseURL: url, supabaseKey: key)
    }

    // MARK: - Auth

    func signIn(email: String, password: String) async throws {
        try await client.auth.signIn(email: email, password: password)
    }

    func signInAnonymously() async throws {
        try await client.auth.signInAnonymously()
    }

    var currentUserId: String? {
        client.auth.currentUser?.id.uuidString
    }

    // MARK: - Tracks

    func fetchTracks(
        mode: ActivityMode,
        bpmRange: ClosedRange<Int>,
        limit: Int = 10
    ) async throws -> [Track] {
        let response: [Track] = try await client
            .from("tracks")
            .select()
            .gte("bpm", value: bpmRange.lowerBound)
            .lte("bpm", value: bpmRange.upperBound)
            .contains("compatible_modes", value: [mode.rawValue])
            .limit(limit)
            .execute()
            .value
        return response
    }

    func downloadTrack(_ track: Track) async throws -> URL {
        let localURL = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("\(track.id).m4a")

        if FileManager.default.fileExists(atPath: localURL.path) { return localURL }

        let data = try await client.storage
            .from("tracks")
            .download(path: track.storagePath)

        try data.write(to: localURL)
        return localURL
    }

    // MARK: - Sessions

    func startSession(mode: ActivityMode, userId: String) async throws -> String {
        struct SessionRow: Codable { let id: String }
        let response: SessionRow = try await client
            .from("sessions")
            .insert(["user_id": userId, "mode": mode.rawValue, "started_at": ISO8601DateFormatter().string(from: Date())])
            .select("id")
            .single()
            .execute()
            .value
        return response.id
    }

    func endSession(sessionId: String, durationSeconds: Int, bpmTransitions: Int) async throws {
        struct EndPayload: Encodable {
            let ended_at: String
            let duration_seconds: Int
            let bpm_transition_count: Int
        }
        let payload = EndPayload(
            ended_at: ISO8601DateFormatter().string(from: Date()),
            duration_seconds: durationSeconds,
            bpm_transition_count: bpmTransitions
        )
        try await client
            .from("sessions")
            .update(payload)
            .eq("id", value: sessionId)
            .execute()
    }

    // MARK: - Hypeman (via Edge Function proxy)

    func generateHypeLine(
        persona: PersonaId,
        mode: ActivityMode,
        bpm: Int,
        character: DriveCharacter?
    ) async throws -> HypeLine {
        struct GenerateRequest: Encodable {
            let persona: String
            let mode: String
            let bpm: Int
            let character: String?
        }
        struct GenerateResponse: Decodable {
            let id: String
            let text: String
            let audioUrl: String
        }

        let body = GenerateRequest(
            persona: persona.rawValue,
            mode: mode.rawValue,
            bpm: bpm,
            character: character?.rawValue
        )

        let response: GenerateResponse = try await client.functions
            .invoke("generate-hype", options: .init(body: body))

        return HypeLine(
            id: response.id,
            text: response.text,
            audioURL: URL(string: response.audioUrl)
        )
    }
}
