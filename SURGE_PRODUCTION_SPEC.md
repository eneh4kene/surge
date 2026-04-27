# SURGE — Production Specification
**Version:** 1.0 (Canonical — supersedes all prior specs)
**Status:** Build-Ready
**Company:** AI4E1 Ltd
**Platform:** iOS first. Android Phase 2.

---

## What Changed from Prior Specs

| Area | Before | Now |
|------|--------|-----|
| Mobile framework | React Native + Swift modules | Full native Swift + SwiftUI |
| Session state | XState v5 (JS) | Swift actor FSM + Observation |
| Job orchestration | Trigger.dev + Modal | Modal only |
| Research mode | Scattered if-checks in business logic | PostHog feature flag → SessionCapabilities |
| API keys | `EXPO_PUBLIC_*` (client-side) | Supabase Edge Function proxy |
| DriveCharacterEngine | Classifies but oscillates at boundaries | 15s confirmation window (hysteresis) |
| BPM Engine | Single-event threshold triggers transition | Confirmation period before committing |
| Hypeman toggle | Not in spec | Mid-session toggle, disabled for research participants |
| Research Suite | Parallel system with own analytics | Thin admin layer on top of PostHog + Supabase |

---

## Architecture Decisions

### Decision 1: Full Native Swift + SwiftUI

React Native + Swift modules means writing Swift for the audio engine, Swift for CarPlay, then bridging both back to JavaScript via `SessionStateBridge` — serialising the full session context to JSON on every `SPEED_UPDATE` (which fires at 1Hz). That bridge is an entire class of bugs, particularly during crossfades, audio route changes, and CarPlay handoff.

Going full native Swift means:
- Audio engine, CarPlay delegate, and UI all share the same Swift state directly
- No JSON serialisation overhead on the hot path
- `AVAudioSession`, `AVAudioEngine`, and `CPApplicationDelegate` are first-class in the same process
- SwiftUI + `@Observable` handles reactive UI with less overhead than React Native

Android is Phase 2. Own the platform for the iOS launch.

**Decision: Native Swift + SwiftUI. No React Native.**

---

### Decision 2: Swift Actor FSM + Observation Framework

XState v5 is excellent but it's JavaScript. The Swift equivalent:

- A Swift `actor` for the session machine (thread-safe by construction)
- Parallel state regions as nested `@Observable` classes
- Swift concurrency (`async/await`, `AsyncStream`) for services
- `@AppStorage` and `SwiftData` replace MMKV and AsyncStorage

```
Session Machine States:
├── idle
├── calibrating (15s drive / 30s run+cycle)
├── active
│   ├── [parallel]
│   │   ├── gps:            { tracking | degraded | tunnel | lost }
│   │   ├── audio:          { playing | transitioning | ducked }
│   │   ├── hypeman:        { monitoring | preGenerating | triggerHype | generating | blocked | silenced }
│   │   └── driveCharacter: { classifying } — continuous, output is DriveSnapshot
│   │       (drive mode only — inactive in run/cycle)
├── paused
├── ending
└── ended
```

The `silenced` hypeman state is new — entered when the user toggles hypeman off mid-session. Pre-generation continues silently (audio pre-generated, never played) so re-enabling is instant.

**Decision: Swift actor SessionMachine + Observation framework.**

---

### Decision 3: Audio Mixing

Custom `AVAudioEngine` graph. Equal-power crossfade. Mode-aware audio session routing. Unchanged from v3 — this decision was already correct.

Phrase boundary selection algorithm (previously unspecified): when a BPM transition decision fires, the `CrossfadeScheduler` selects the **next phrase marker that is at least 8 seconds ahead of the current playhead**. If no marker satisfies this constraint (track near end), use the next marker regardless. This prevents jarring immediate transitions while never waiting indefinitely.

**Decision: AVAudioEngine, equal-power crossfade, 8s minimum crossfade buffer.**

---

### Decision 4: Modal Only — No Trigger.dev

Modal handles:
- Phrase detection (Python + librosa) — the original use case
- Scheduling — `@app.function(schedule=modal.Cron(...))` for weekly refresh
- Retries — built into Modal's `retries=` parameter

The session-complete webhook (previously a Trigger.dev task) is replaced by a Supabase Postgres webhook triggering a Supabase Edge Function. No external job orchestrator needed for a simple notification.

**Decision: Modal for all ML/backend jobs. Trigger.dev dropped.**

---

### Decision 5: Research Mode as PostHog Feature Flag

`research_mode` is not a flag in business logic. The session machine receives a `SessionCapabilities` struct on initialisation — it never knows whether it's in a research condition. PostHog resolves the experiment variant before the session starts, capabilities are constructed from that, and capabilities are injected. 

This is also how all future product A/B tests work. Same infrastructure.

**Decision: PostHog experiment → `SessionCapabilities` → injected into session machine.**

---

## Tech Stack

| Layer | Technology | Rationale |
|-------|-----------|-----------|
| Mobile | Native Swift + SwiftUI | Own the platform. No bridge overhead. |
| Language | Swift 5.9+ strict concurrency | Thread safety by construction. |
| Audio Engine | AVAudioEngine | Frame-accurate crossfade, hardware mixing. |
| CarPlay | Swift CPApplicationDelegate | Same process as audio. No bridge. |
| Session State | Swift actor + @Observable | Thread-safe FSM, reactive UI. |
| Persistence | SwiftData + UserDefaults | Native, no dependencies. |
| GPS | CoreLocation | Full control, background modes. |
| Wearables | HealthKit | Heart rate, cadence for run/cycle. |
| Music Source | Epidemic Sound API | BPM + mood + key + energy tagged. |
| Audio CDN | Cloudflare R2 + CDN | Zero egress fees, global edge. |
| Track ML | Modal (Python + librosa) | Serverless ML, zero infrastructure. |
| Backend | Supabase | Auth, DB, RLS, Realtime, Edge Functions. |
| API Proxy | Supabase Edge Functions | Anthropic + ElevenLabs keys server-side only. |
| LLM | Claude Haiku 4.5 | Fast, cheap, contextual hype generation. |
| TTS | ElevenLabs Turbo v2 | Streaming, lowest latency. |
| Feature Flags / A/B | PostHog | Research mode + all future product experiments. |
| Payments | RevenueCat | iOS subscription management. |
| Analytics | PostHog | Funnels, session replay, feature flags. |
| Error Tracking | Sentry | Mobile + Edge Functions. |
| Research Suite | Next.js 14 + Supabase | Thin admin layer on existing infra. |
| Research Emails | Resend | Post-session survey notifications. |

---

## Core Modules

### 1. AVAudioEngine Module

**File:** `Sources/Audio/SurgeAudioEngine.swift`

Audio graph:
- `PlayerA` + `PlayerB` — music crossfade players
- `HypeChannel` — hypeman overlay, independent of music volume
- `MainMixerNode` — music mix bus (ducked for hypeman)
- `TimePitchNode` — BPM-aware tempo nudging (±5%)

Equal-power crossfade (sin/cos curves — linear causes a perceived volume dip):

```swift
func crossfade(to buffer: AVAudioPCMBuffer, duration: TimeInterval) {
    let steps = Int(duration * 60)
    let stepDuration = duration / Double(steps)

    inactivePlayer.scheduleBuffer(buffer, at: nil, options: [.interrupts])
    inactivePlayer.volume = 0.0
    inactivePlayer.play()

    for i in 0...steps {
        DispatchQueue.main.asyncAfter(deadline: .now() + stepDuration * Double(i)) {
            let p = Float(i) / Float(steps)
            self.activePlayer.volume  = cos(p * .pi / 2)  // 1.0 → 0.0
            self.inactivePlayer.volume = sin(p * .pi / 2) // 0.0 → 1.0
        }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
        self.activePlayer.stop()
        self.isUsingPlayerA.toggle()
    }
}
```

Mode-aware audio session:

```swift
func configureAudioSession(for mode: ActivityMode) {
    let session = AVAudioSession.sharedInstance()
    var options: AVAudioSession.CategoryOptions = [.allowBluetooth, .allowBluetoothA2DP]

    if mode == .drive {
        options.insert(.allowAirPlay)
        // Drive owns the audio — don't mix with other apps
    } else {
        options.insert(.mixWithOthers)
    }

    try? session.setCategory(.playback, mode: .default, options: options)
    try? session.setActive(true)

    NotificationCenter.default.addObserver(
        self, selector: #selector(handleRouteChange),
        name: AVAudioSession.routeChangeNotification, object: nil
    )
    NotificationCenter.default.addObserver(
        self, selector: #selector(handleEngineConfigChange),
        name: .AVAudioEngineConfigurationChange, object: nil
    )
}

@objc private func handleEngineConfigChange(_ n: Notification) {
    // Bluetooth disconnected during crossfade — reinitialise graph
    try? engine.start()
}
```

Duck depth is mode-aware: 15% for drive (driver needs ambient sound awareness), 20% for run/cycle.

---

### 2. GPS + Kalman Filter

**File:** `Sources/GPS/KalmanFilter.swift`

```swift
struct KalmanFilter {
    private var Q: Double
    private var R: Double
    private var P: Double = 1.0
    private var K: Double = 0.0
    private var x: Double = 0.0

    private let useJerkFilter: Bool
    private var prevSmoothed: Double = 0
    private let jerkThreshold: Double = 15   // km/h change in 1s
    private let jerkClampDuration: TimeInterval = 2.0
    private var jerkClampUntil: Date = .distantPast

    init(Q: Double = 0.1, R: Double = 1.0, useJerkFilter: Bool = false) {
        self.Q = Q; self.R = R; self.useJerkFilter = useJerkFilter
    }

    mutating func filter(_ measurement: Double) -> Double {
        if useJerkFilter {
            if abs(measurement - prevSmoothed) > jerkThreshold {
                jerkClampUntil = Date().addingTimeInterval(jerkClampDuration)
            }
            if Date() < jerkClampUntil { return prevSmoothed }
        }

        P += Q
        K = P / (P + R)
        x += K * (measurement - x)
        P = (1 - K) * P
        prevSmoothed = x
        return x
    }

    mutating func reset() {
        P = 1.0; K = 0.0; x = 0.0; prevSmoothed = 0; jerkClampUntil = .distantPast
    }
}

func makeKalmanFilter(for mode: ActivityMode) -> KalmanFilter {
    switch mode {
    case .run:   return KalmanFilter(Q: 0.1,  R: 1.0)
    case .cycle: return KalmanFilter(Q: 0.15, R: 0.8)
    case .drive: return KalmanFilter(Q: 0.3,  R: 0.5, useJerkFilter: true)
    }
}
```

---

### 3. Drive Character Engine

**File:** `Sources/Drive/DriveCharacterEngine.swift`

Classification with 15-second hysteresis to prevent oscillation at character boundaries:

```swift
class DriveCharacterEngine {
    private let windowSize = 30
    private var speedHistory: [Double] = []
    private var accelHistory: [Double] = []
    private var lastSpeed: Double = 0
    private var lastUpdateTime: Date = Date()

    // Hysteresis state
    private var confirmedCharacter: DriveCharacter = .commute
    private var pendingCharacter: DriveCharacter?
    private var pendingSince: Date = .distantPast
    private let confirmDuration: TimeInterval = 15

    func update(speedKmh: Double, timestamp: Date) -> DriveSnapshot {
        let dt = timestamp.timeIntervalSince(lastUpdateTime)
        let accel = dt > 0 ? (speedKmh - lastSpeed) / dt : 0

        speedHistory.append(speedKmh)
        accelHistory.append(accel)
        if speedHistory.count > windowSize { speedHistory.removeFirst(); accelHistory.removeFirst() }

        lastSpeed = speedKmh
        lastUpdateTime = timestamp

        let raw = classify()
        let stable = stabilise(raw, timestamp: timestamp)

        return DriveSnapshot(
            character: stable,
            avgSpeedKmh: average(speedHistory),
            accelerationVariance: variance(accelHistory),
            isAccelerating: accelHistory.suffix(5).contains { $0 > 4 },
            inTunnel: speedHistory.count < 5,
            confidence: raw == stable ? 0.9 : 0.6
        )
    }

    private func stabilise(_ candidate: DriveCharacter, timestamp: Date) -> DriveCharacter {
        guard candidate != confirmedCharacter else {
            pendingCharacter = nil
            return confirmedCharacter
        }
        if candidate != pendingCharacter {
            pendingCharacter = candidate
            pendingSince = timestamp
        } else if timestamp.timeIntervalSince(pendingSince) >= confirmDuration {
            confirmedCharacter = candidate
            pendingCharacter = nil
        }
        return confirmedCharacter
    }

    private func classify() -> DriveCharacter {
        let avgSpeed = average(speedHistory)
        let speedVar = variance(speedHistory)
        let accelVar = variance(accelHistory)
        let hour = Calendar.current.component(.hour, from: Date())
        let isNight = hour >= 22 || hour < 5

        if avgSpeed < 35 && speedVar > 40        { return .urban }
        if accelVar > 60                          { return .spirited }
        if avgSpeed > 55 && speedVar < 15        { return isNight ? .lateNight : .cruise }
        if isNight && speedVar < 25              { return .lateNight }
        return .commute
    }

    private func average(_ arr: [Double]) -> Double { arr.isEmpty ? 0 : arr.reduce(0, +) / Double(arr.count) }
    private func variance(_ arr: [Double]) -> Double {
        let avg = average(arr)
        return average(arr.map { pow($0 - avg, 2) })
    }
}
```

Drive character → BPM target map:

```swift
let driveCharacterBpm: [DriveCharacter: (min: Int, target: Int, max: Int)] = [
    .urban:     (85,  95,  105),
    .commute:   (100, 110, 120),
    .cruise:    (100, 115, 125),
    .spirited:  (120, 132, 145),
    .lateNight: (75,  88,  100),
]
```

---

### 4. BPM Engine

**File:** `Sources/BPM/BpmEngine.swift`

A single speed event above threshold no longer triggers a crossfade. Target BPM must hold for a confirmation period:

```swift
class BpmEngine {
    private let mode: ActivityMode
    var currentBpm: Int = 0
    private var lastTransitionAt: Date = .distantPast

    private var pendingTargetBpm: Int?
    private var pendingSince: Date = .distantPast

    private var confirmDuration: TimeInterval { mode == .drive ? 20 : 10 }
    private var minTransitionInterval: TimeInterval { mode == .drive ? 90 : 45 }
    private var changeThreshold: Int { mode == .drive ? 12 : 8 }

    func evaluate(speedKmh: Double, driveCharacter: DriveCharacter? = nil, now: Date = .init()) -> TransitionDecision {
        let target = targetBpm(speedKmh: speedKmh, driveCharacter: driveCharacter)

        guard now.timeIntervalSince(lastTransitionAt) > minTransitionInterval else { return .hold }
        guard abs(target - currentBpm) >= changeThreshold else { pendingTargetBpm = nil; return .hold }

        if target != pendingTargetBpm {
            pendingTargetBpm = target
            pendingSince = now
            return .hold
        }

        guard now.timeIntervalSince(pendingSince) >= confirmDuration else { return .hold }

        pendingTargetBpm = nil
        return .transition(toBpm: target)
    }

    func recordTransition(bpm: Int) {
        currentBpm = bpm
        lastTransitionAt = Date()
    }

    enum TransitionDecision: Equatable {
        case hold
        case transition(toBpm: Int)
    }

    private func targetBpm(speedKmh: Double, driveCharacter: DriveCharacter?) -> Int {
        if mode == .drive {
            guard let character = driveCharacter else { return currentBpm }
            return driveCharacterBpm[character]!.target
        }
        return interpolateBpm(speedKmh: speedKmh)
    }

    private func interpolateBpm(speedKmh: Double) -> Int {
        let map = motionBpmMap[mode]!
        if speedKmh <= map.first!.speed { return map.first!.bpm }
        if speedKmh >= map.last!.speed  { return map.last!.bpm }
        for i in 0..<map.count - 1 {
            if speedKmh >= map[i].speed && speedKmh < map[i+1].speed {
                let t = (speedKmh - map[i].speed) / (map[i+1].speed - map[i].speed)
                return Int((Double(map[i].bpm) + t * Double(map[i+1].bpm - map[i].bpm)).rounded())
            }
        }
        return currentBpm
    }
}
```

Speed → BPM anchor maps:

```swift
let motionBpmMap: [ActivityMode: [(speed: Double, bpm: Int)]] = [
    .run: [
        (0, 80), (5, 100), (8, 120), (10, 140), (12, 155), (16, 170), (20, 180)
    ],
    .cycle: [
        (0, 90), (10, 110), (20, 125), (30, 140), (40, 155), (50, 165)
    ],
]
```

---

### 5. Session Capabilities

**File:** `Sources/Session/SessionCapabilities.swift`

Business logic never checks `researchMode`. It receives capabilities and acts on them:

```swift
struct SessionCapabilities {
    let adaptiveBpm: Bool
    let hypemanEnabled: Bool         // Initial state
    let hypemanToggleable: Bool      // false for all research participants
    let controlBpm: Int?             // Non-nil only in control condition
    let researchParticipantId: String?

    static let standard = SessionCapabilities(
        adaptiveBpm: true,
        hypemanEnabled: true,
        hypemanToggleable: true,
        controlBpm: nil,
        researchParticipantId: nil
    )
}

// Resolved from PostHog before session starts — never stored in session context
func resolveCapabilities(userId: String, mode: ActivityMode) async -> SessionCapabilities {
    let variant = await PostHog.shared.getFeatureFlag("adaptive-bpm-study", distinctId: userId)

    switch variant {
    case "control":
        // Control BPM configurable via PostHog remote config — not hardcoded
        let bpm = await PostHog.shared.remoteConfig(
            key: "control_bpm_\(mode.rawValue)",
            default: defaultControlBpm(mode)
        )
        return SessionCapabilities(
            adaptiveBpm: false,
            hypemanEnabled: false,
            hypemanToggleable: false,
            controlBpm: bpm,
            researchParticipantId: userId
        )

    case "surge_active":
        return SessionCapabilities(
            adaptiveBpm: true,
            hypemanEnabled: true,
            hypemanToggleable: false,  // Clean experimental conditions
            controlBpm: nil,
            researchParticipantId: userId
        )

    default:
        return .standard
    }
}

private func defaultControlBpm(_ mode: ActivityMode) -> Int {
    switch mode { case .run: return 130; case .cycle: return 125; case .drive: return 110 }
}
```

---

### 6. Hypeman Toggle

Mid-session toggle. Disabled for research participants — but attempts are logged:

```swift
// In SessionMachine
func handleHypemanToggle() {
    guard capabilities.hypemanToggleable else {
        // Log attempt — no UI feedback, just telemetry
        PostHog.shared.capture("hypeman_toggle_attempted_research", properties: [
            "participant_id":   capabilities.researchParticipantId ?? "",
            "session_duration_ms": context.durationMs,
            "speed_kmh":        context.smoothedSpeed,
            "drive_character":  context.driveSnapshot?.character.rawValue ?? "",
            "research_variant": capabilities.adaptiveBpm ? "surge_active" : "control",
        ])
        return
    }

    context.hypemanEnabled.toggle()

    // Entering silenced state — pre-generation still runs, playback blocked
    if !context.hypemanEnabled {
        hypemanRegion.transition(to: .silenced)
    } else {
        hypemanRegion.transition(to: .monitoring)
    }
}
```

The `silenced` state keeps the speculative generator running. When the user re-enables, pre-generated audio is available immediately — no 2.5s dead air.

---

### 7. Track Queue Manager

**File:** `Sources/Tracks/TrackQueueManager.swift`

Genre pool → user preference intersection → drive mood filter → BPM + key scoring:

```swift
struct TrackQueueManager {
    private var library: [Track] = []
    private var recentlyPlayed: Set<String> = []
    private let recentHistorySize = 8
    private let bpmTolerance = 6

    mutating func loadLibrary(_ tracks: [Track]) {
        library = tracks.sorted { $0.bpm < $1.bpm }
    }

    func bestTrack(
        targetBpm: Int,
        mode: ActivityMode,
        currentKey: String? = nil,
        driveCharacter: DriveCharacter? = nil,
        userGenres: [String] = [],
        userEnergy: EnergyBand? = nil
    ) -> Track? {
        // Start from mode genre pool
        var allowedGenres = modeGenrePools[mode]!

        // Narrow to user's genre intersection (never starve the queue)
        let intersection = allowedGenres.filter { userGenres.contains($0) }
        if !intersection.isEmpty { allowedGenres = intersection }

        var candidates = library.filter {
            abs($0.bpm - targetBpm) <= bpmTolerance &&
            !recentlyPlayed.contains($0.id) &&
            allowedGenres.contains($0.genre) &&
            (userEnergy == nil || $0.energyBand == userEnergy)
        }

        // Drive mood filter (fallback gracefully — never starve)
        if mode == .drive, let character = driveCharacter {
            let constraints = driveMoodConstraints[character]!
            let moodFiltered = candidates.filter {
                $0.moods.contains { constraints.allowed.contains($0) } &&
                !$0.moods.contains { constraints.blocked.contains($0) }
            }
            if !moodFiltered.isEmpty { candidates = moodFiltered }
        }

        // Widen BPM tolerance before giving up entirely
        if candidates.isEmpty {
            return library.first {
                abs($0.bpm - targetBpm) <= bpmTolerance * 2 &&
                allowedGenres.contains($0.genre)
            }
        }

        return candidates
            .map { ($0, score(track: $0, targetBpm: targetBpm, currentKey: currentKey)) }
            .max { $0.1 < $1.1 }?.0
    }

    private func score(track: Track, targetBpm: Int, currentKey: String?) -> Double {
        let bpmScore = 1.0 - Double(abs(track.bpm - targetBpm)) / Double(bpmTolerance)
        let keyBonus = currentKey.map { isHarmonicallyCompatible($0, track.key) ? 0.2 : 0 } ?? 0
        return bpmScore + keyBonus
    }

    // Camelot wheel: adjacent numbers same letter, same number different letter
    private func isHarmonicallyCompatible(_ a: String, _ b: String) -> Bool {
        guard let numA = Int(a.dropLast()), let numB = Int(b.dropLast()) else { return false }
        let letterA = a.last!, letterB = b.last!
        if letterA == letterB {
            return abs(numA - numB) <= 1 || (numA == 1 && numB == 12) || (numA == 12 && numB == 1)
        }
        return numA == numB  // Same number, different letter = relative major/minor
    }

    mutating func markPlayed(_ id: String) {
        recentlyPlayed.insert(id)
        if recentlyPlayed.count > recentHistorySize {
            recentlyPlayed.remove(recentlyPlayed.first!)
        }
    }
}
```

---

### 8. Speculative Hype Pre-generation

**File:** `Sources/Hypeman/SpeculativeGenerator.swift`

Pre-generates hype audio 20–90 seconds before it's needed. When a trigger fires, playback is instant — the audio is already on device:

```swift
struct SpeculativeCondition {
    let name: String
    let modes: Set<ActivityMode>
    let check: (SessionContext) -> Bool
    let leadTimeMs: Int
}

let conditions: [SpeculativeCondition] = [
    // Run/Cycle
    SpeculativeCondition(name: "approaching_5km",    modes: [.run, .cycle],
        check: { $0.distanceKm >= 4.7 && $0.distanceKm < 5.0 }, leadTimeMs: 90_000),
    SpeculativeCondition(name: "speed_climbing",     modes: [.run, .cycle],
        check: { $0.recentSpeedTrend == .climbing && $0.durationMs > 120_000 }, leadTimeMs: 60_000),

    // All modes
    SpeculativeCondition(name: "approaching_interval", modes: [.run, .cycle, .drive], check: { ctx in
        let interval = ctx.mode == .drive ? 270_000 : 150_000
        return Date().timeIntervalSince1970 * 1000 - Double(ctx.lastHypeAt) > Double(interval)
    }, leadTimeMs: 30_000),

    // Drive-specific
    SpeculativeCondition(name: "entering_spirited",  modes: [.drive],
        check: { $0.driveSnapshot?.character == .spirited && $0.prevDriveCharacter != .spirited },
        leadTimeMs: 20_000),
    SpeculativeCondition(name: "entering_late_night", modes: [.drive], check: { ctx in
        let hour = Calendar.current.component(.hour, from: Date())
        return (hour >= 22 || hour < 5) && ctx.driveSnapshot?.character == .lateNight
    }, leadTimeMs: 60_000),
    SpeculativeCondition(name: "long_cruise",         modes: [.drive],
        check: { $0.driveSnapshot?.character == .cruise && $0.durationMs > 1_200_000 },
        leadTimeMs: 90_000),
]
```

Cache TTL: 3 minutes. Stale entries are evicted before they can play, ensuring the hypeman's context is always fresh.

---

### 9. API Proxy (Supabase Edge Functions)

API keys never leave the server. The app calls Supabase Edge Functions. Keys are in Supabase environment variables only.

**generate-hype:**
```typescript
// supabase/functions/generate-hype/index.ts
import Anthropic from 'npm:@anthropic-ai/sdk';

const client = new Anthropic({ apiKey: Deno.env.get('ANTHROPIC_API_KEY') });

Deno.serve(async (req) => {
    const { authorization } = Object.fromEntries(req.headers);
    if (!authorization) return new Response('Unauthorised', { status: 401 });

    const { systemPrompt, userPrompt } = await req.json();

    const message = await client.messages.create({
        model: 'claude-haiku-4-5-20251001',
        max_tokens: 150,
        system: systemPrompt,
        messages: [{ role: 'user', content: userPrompt }],
    });

    return Response.json({ text: message.content[0].text });
});
```

**synthesise-voice:**
```typescript
// supabase/functions/synthesise-voice/index.ts
Deno.serve(async (req) => {
    const { authorization } = Object.fromEntries(req.headers);
    if (!authorization) return new Response('Unauthorised', { status: 401 });

    const { text, voiceId, stability = 0.5, similarityBoost = 0.75 } = await req.json();

    const response = await fetch(
        `https://api.elevenlabs.io/v1/text-to-speech/${voiceId}/stream`,
        {
            method: 'POST',
            headers: {
                'xi-api-key': Deno.env.get('ELEVENLABS_API_KEY')!,
                'Content-Type': 'application/json',
            },
            body: JSON.stringify({
                text,
                model_id: 'eleven_turbo_v2',
                voice_settings: { stability, similarity_boost: similarityBoost },
            }),
        }
    );

    return new Response(response.body, {
        headers: { 'Content-Type': 'audio/mpeg' },
    });
});
```

**session-complete (Postgres webhook → survey email):**
```typescript
// supabase/functions/session-complete/index.ts
import { Resend } from 'npm:resend';

const resend = new Resend(Deno.env.get('RESEND_API_KEY'));

Deno.serve(async (req) => {
    const payload = await req.json();
    const session = payload.record;

    if (!session.research_participant_id) return Response.json({ ok: true });

    const { data: participant } = await supabaseAdmin
        .from('research_participants')
        .select('email, display_name')
        .eq('id', session.research_participant_id)
        .single();

    if (!participant) return Response.json({ ok: true });

    await resend.emails.send({
        from: 'SURGE Research <research@surgapp.com>',
        to: participant.email,
        subject: 'Session complete — quick survey (2 min)',
        html: `
            <p>Hi ${participant.display_name},</p>
            <p>Great session. Please complete your 2-minute post-session survey:</p>
            <p><a href="https://research.surgapp.com/survey/${session.id}">Complete Survey →</a></p>
            <p>This link closes in 4 hours.</p>
        `,
    });

    return Response.json({ ok: true });
});
```

---

### 10. CarPlay

**File:** `Sources/CarPlay/SurgeCarPlayDelegate.swift`

Full native Swift — no bridge needed. Session state is a Swift `@Observable` object accessible directly:

```swift
import CarPlay

class SurgeCarPlayDelegate: NSObject, CPApplicationDelegate {
    var interfaceController: CPInterfaceController?

    func application(_ application: UIApplication,
                     didConnectCarInterfaceController interfaceController: CPInterfaceController,
                     to window: CPWindow) {
        self.interfaceController = interfaceController
        SessionStore.shared.onStateChange = { [weak self] in self?.updateCarPlayUI() }
        showNowPlayingTemplate()
    }

    func application(_ application: UIApplication,
                     didDisconnectCarInterfaceController interfaceController: CPInterfaceController,
                     from window: CPWindow) {
        self.interfaceController = nil
    }

    private func showNowPlayingTemplate() {
        let template = CPNowPlayingTemplate.shared
        template.updateNowPlayingButtons([
            CPNowPlayingImageButton(image: UIImage(systemName: "car.fill")!) { _ in }
        ])
        interfaceController?.setRootTemplate(template, animated: false)
    }

    private func updateCarPlayUI() {
        let state = SessionStore.shared.state
        var info: [String: Any] = [
            MPMediaItemPropertyTitle:  state.currentTrack?.title ?? "SURGE",
            MPMediaItemPropertyArtist: state.currentTrack?.artist ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.durationMs / 1000,
        ]
        if let snapshot = state.driveSnapshot {
            info[MPMediaItemPropertyAlbumTitle] =
                "\(snapshot.character.displayName) • \(Int(state.smoothedSpeed)) km/h"
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
```

---

## Database Schema

```sql
-- ════════════════════════════════════════════════════════
-- USERS
-- ════════════════════════════════════════════════════════
create table users (
  id uuid primary key default gen_random_uuid(),
  email text unique not null,
  display_name text,
  plan text default 'free' check (plan in ('free', 'pro')),
  preferred_mode text default 'run' check (preferred_mode in ('run', 'cycle', 'drive')),
  preferred_persona text default 'coach',
  preferred_genres text[] default '{}',
  preferred_energy text default 'medium' check (preferred_energy in ('chill', 'medium', 'high')),
  created_at timestamptz default now()
);

create index idx_users_preferred_genres on users using gin(preferred_genres);

-- ════════════════════════════════════════════════════════
-- SESSIONS
-- ════════════════════════════════════════════════════════
create table sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references users(id) on delete cascade,
  mode text not null check (mode in ('run', 'cycle', 'drive')),
  persona text not null,
  started_at timestamptz not null,
  ended_at timestamptz,
  duration_ms integer,
  distance_km numeric(6,3),
  avg_speed_kmh numeric(5,2),
  top_speed_kmh numeric(5,2),
  avg_bpm integer,
  is_personal_best boolean default false,
  card_url text,
  claim_moments jsonb default '[]',
  -- Research fields
  research_mode text check (research_mode in ('surge_active', 'control')),
  research_participant_id uuid,
  created_at timestamptz default now()
);

create index idx_sessions_user on sessions(user_id, started_at desc);
create index idx_sessions_research on sessions(research_participant_id, research_mode)
  where research_participant_id is not null;

-- ════════════════════════════════════════════════════════
-- SESSION TELEMETRY
-- ════════════════════════════════════════════════════════
create table session_telemetry (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references sessions(id) on delete cascade,
  timestamp_ms integer not null,
  speed_kmh numeric(5,2),
  bpm integer,
  track_id text
);

-- Drive mode telemetry (separate table for query efficiency)
create table drive_session_telemetry (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references sessions(id) on delete cascade,
  timestamp_ms integer not null,
  speed_kmh numeric(5,2),
  drive_character text,
  acceleration_variance numeric(6,2),
  bpm integer
);

create table session_hype_lines (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references sessions(id) on delete cascade,
  text text not null,
  timestamp_ms integer not null,
  speed_at_kmh numeric(5,2),
  persona text not null,
  was_suppressed boolean default false  -- true if hype fired but hypeman was silenced
);

-- ════════════════════════════════════════════════════════
-- PERSONAL BESTS
-- ════════════════════════════════════════════════════════
create table personal_bests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references users(id) on delete cascade,
  mode text not null,
  distance_km numeric(6,3) not null,
  best_avg_speed_kmh numeric(5,2),
  best_top_speed_kmh numeric(5,2),
  achieved_at timestamptz,
  unique(user_id, mode, distance_km)
);

create table drive_personal_bests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references users(id) on delete cascade,
  journey_distance_km numeric(7,2),
  avg_speed_kmh numeric(5,2),
  achieved_at timestamptz,
  unique(user_id, journey_distance_km)
);

-- ════════════════════════════════════════════════════════
-- TRACK LIBRARY
-- ════════════════════════════════════════════════════════
create table track_library (
  id text primary key,
  title text not null,
  artist text not null,
  bpm integer not null,
  key text,
  energy numeric(3,2),
  energy_band text check (energy_band in ('chill', 'medium', 'high')),
  duration_ms integer,
  genre text,
  moods text[] default '{}',
  phrase_markers integer[],
  tempo numeric(5,2),
  r2_url text,
  processed boolean default false,
  added_at timestamptz default now()
);

create index idx_track_library_bpm_genre on track_library(bpm, genre);
create index idx_track_library_moods on track_library using gin(moods);
create index idx_track_library_energy on track_library(energy_band);

-- ════════════════════════════════════════════════════════
-- PREBAKED HYPE LINES
-- ════════════════════════════════════════════════════════
create table prebaked_hype_lines (
  id uuid primary key default gen_random_uuid(),
  persona text not null,
  mode text not null check (mode in ('run', 'cycle', 'drive')),
  trigger_type text not null,
  text text not null,
  audio_url text not null,
  duration_ms integer,
  created_at timestamptz default now()
);

-- ════════════════════════════════════════════════════════
-- RESEARCH PARTICIPANTS
-- ════════════════════════════════════════════════════════
create table research_participants (
  id uuid primary key default gen_random_uuid(),
  surge_user_id uuid references users(id),
  email text unique not null,
  display_name text,
  activity_group text not null check (activity_group in ('run', 'cycle', 'drive')),
  preferred_genres text[] default '{}',
  preferred_energy text default 'medium' check (preferred_energy in ('chill', 'medium', 'high')),
  consent_given boolean default false,
  consent_given_at timestamptz,
  session_order text[] default '{}',
  sessions_completed integer default 0,
  enrolled_at timestamptz default now(),
  withdrawn boolean default false
);

create table research_surveys (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references sessions(id) on delete cascade,
  participant_id uuid references research_participants(id),
  rpe_score integer check (rpe_score between 6 and 20),
  motivation_score integer check (motivation_score between 1 and 10),
  enjoyment_score integer check (enjoyment_score between 1 and 10),
  open_response text,
  would_use_again boolean,
  hypeman_toggle_attempts integer default 0,
  completed_at timestamptz default now()
);

-- ════════════════════════════════════════════════════════
-- ROW LEVEL SECURITY
-- ════════════════════════════════════════════════════════
alter table users enable row level security;
alter table sessions enable row level security;
alter table session_telemetry enable row level security;
alter table drive_session_telemetry enable row level security;
alter table session_hype_lines enable row level security;
alter table personal_bests enable row level security;
alter table drive_personal_bests enable row level security;
alter table research_participants enable row level security;
alter table research_surveys enable row level security;

create policy "users_own" on users for all using (auth.uid() = id);
create policy "sessions_own" on sessions for all using (auth.uid() = user_id);
create policy "telemetry_own" on session_telemetry for all
  using (session_id in (select id from sessions where user_id = auth.uid()));
create policy "drive_telemetry_own" on drive_session_telemetry for all
  using (session_id in (select id from sessions where user_id = auth.uid()));
create policy "hype_lines_own" on session_hype_lines for all
  using (session_id in (select id from sessions where user_id = auth.uid()));
create policy "pbs_own" on personal_bests for all using (auth.uid() = user_id);
create policy "drive_pbs_own" on drive_personal_bests for all using (auth.uid() = user_id);
create policy "researcher_participants" on research_participants for all
  using (auth.jwt() ->> 'role' = 'researcher');
create policy "researcher_surveys" on research_surveys for all
  using (auth.jwt() ->> 'role' = 'researcher');
create policy "participant_own_record" on research_participants for select
  using (auth.uid()::text = id::text);
create policy "participant_own_surveys" on research_surveys for select
  using (participant_id::text = auth.uid()::text);
```

---

## Track Pipeline (Modal)

```python
# modal_app.py
import modal

app = modal.App("surge")
image = modal.Image.debian_slim().pip_install("librosa", "numpy", "supabase", "boto3")

@app.function(image=image, timeout=300, retries=modal.Retries(max_retries=3, backoff_coefficient=2))
def detect_phrases(track_url: str, track_id: str) -> list[int]:
    import librosa, os
    from supabase import create_client

    db = create_client(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_KEY"])

    y, sr = librosa.load(track_url, sr=22050)
    tempo, beats = librosa.beat.beat_track(y=y, sr=sr)
    beat_times = librosa.frames_to_time(beats, sr=sr)

    # 8-bar phrase boundaries (32 beats at 4/4)
    markers = [int(beat_times[i] * 1000) for i in range(0, len(beat_times), 32)]

    db.table("track_library").update({
        "phrase_markers": markers,
        "tempo": float(tempo),
        "processed": True,
    }).eq("id", track_id).execute()

    return markers

@app.function(image=image, schedule=modal.Cron("0 3 * * 1"))
def weekly_library_refresh():
    """Pull Epidemic Sound tracks added in last 7 days. Queue phrase detection for each."""
    pass  # implement with Epidemic Sound API

@app.function(image=image, timeout=120)
def onboard_user_library(user_id: str, mode: str, genres: list[str], energy: str):
    """Build 50-track personalised starting library for new user."""
    pass  # implement: filter track_library by genre + energy, push to device download queue
```

---

## Research Suite Integration

Precious builds `research.surgapp.com` — a Next.js 14 app on the same Supabase instance.

**Changes from the standalone Research Suite spec:**

1. **Session assignment** → Precious assigns PostHog experiment cohorts. The Research Suite `/admin` calls PostHog's API to assign a variant. No custom assignment logic needed.

2. **Survey trigger** → A Supabase Postgres webhook on `sessions` (fires on insert where `research_participant_id is not null`) calls the `session-complete` Edge Function. No Trigger.dev. No polling.

3. **Toggle attempt data** → `research_surveys.hypeman_toggle_attempts` is populated from the PostHog `hypeman_toggle_attempted_research` event count per session, queried at survey submission time.

4. **Control BPM configuration** → Precious sets `control_bpm_run`, `control_bpm_cycle`, `control_bpm_drive` as PostHog remote config values per cohort. No code changes needed to adjust study parameters.

5. **Analysis page** → Reads from Supabase directly. Recharts for visualisation. CSV export for SPSS/R. Cohen's d computed in-browser as an approximation — real statistical analysis happens in SPSS/R.

Everything else in the original Research Suite spec is unchanged.

---

## Build Order

```
Week 1 — Infrastructure
├── Xcode project + Swift Package structure
├── Supabase project + canonical schema applied
├── Cloudflare R2 bucket + CDN domain (audio.surgapp.com)
├── Modal account + detect_phrases function deployed
├── PostHog project + adaptive-bpm-study experiment created
├── Apple Developer: CarPlay entitlement application (start immediately — 2–4 week review)
└── EAS Build → TestFlight CI/CD pipeline

Week 2 — AVAudioEngine Foundation
├── AVAudioEngine graph (PlayerA, PlayerB, HypeChannel, Mixer)
├── Equal-power crossfade working in isolation (XCTest)
├── Mode-aware audio session configuration
├── Route change + AVAudioEngineConfigurationChange handlers
└── Background audio + lock screen controls

Week 3 — GPS + Signal Processing
├── CoreLocation setup + background permissions
├── KalmanFilter (mode-aware factory, jerk filter, XCTest with recorded GPS data)
├── DriveCharacterEngine with hysteresis (XCTest: oscillation scenarios)
└── SpeedInput module emitting smoothed speed events

Week 4 — BPM Engine + Session Machine
├── BpmEngine with confirmation period (XCTest: all transition scenarios)
├── Swift actor SessionMachine — all states, all guards (no services wired yet)
├── SessionCapabilities + PostHog feature flag resolution
└── XCTest: all state paths including research mode variants

Week 5 — Track Pipeline
├── Epidemic Sound API client + metadata sync
├── Track download + R2 upload pipeline
├── Modal phrase detection end-to-end
├── CrossfadeScheduler (phrase boundary selection — 8s minimum buffer rule)
└── TrackQueueManager (genre + mood + energy + key, XCTest)

Week 6 — First TestFlight Build
├── Full session loop: GPS → BPM decision → crossfade (end-to-end)
├── Hypeman toggle (including disabled state for research participants)
├── PostHog toggle attempt logging
├── Supabase Edge Functions: generate-hype + synthesise-voice + session-complete
└── TestFlight build → Precious begins participant onboarding flow

Week 7 — Hypeman Foundation
├── Claude Haiku via Edge Function
├── ElevenLabs Turbo v2 streaming via Edge Function
├── Drive vs run/cycle persona prompt selection
├── Drive safety gate (isDriveUnsafe guard)
└── Audio ducking (15% drive, 20% run/cycle)

Week 8 — Speculative Pre-generation
├── SpeculativeGenerator: all conditions (run/cycle + drive)
├── Cache + TTL management + eviction
├── Pre-baked fallback library (per persona × per mode)
└── Latency test: <100ms cached, <2500ms uncached, across all modes

Week 9 — CarPlay
├── CPApplicationDelegate + CPNowPlayingTemplate
├── Drive character indicator on CarPlay screen
├── Audio route handoff: phone ↔ CarPlay ↔ Bluetooth earbuds
└── Physical test: real car, full drive session

Week 10 — Session UI (all three modes)
├── Active session — run/cycle (speed dial, BPM, hype overlay)
├── Active session — drive (glance-optimised, track-first, hypeman toggle)
├── Lock screen per mode (drive: minimal, no speed/distance)
├── Session summary (mode-aware metrics)
└── Shareable session card

Week 11 — Onboarding + Auth + Payments
├── Supabase auth (email + Apple Sign In)
├── Onboarding: mode → persona → genre (1–3) → energy level
├── Modal onboard_user_library triggered on signup
├── RevenueCat paywall
└── Drive-mode: CarPlay pairing prompt after first drive session

Week 12 — Research Suite (Precious — parallel from Week 1)
├── Next.js project + Supabase client (shared instance)
├── /onboard/[token] — consent form + preference collection
├── /admin — participant management + PostHog cohort assignment
├── /survey/[sessionId] — post-session survey (RPE, motivation, enjoyment)
├── /dashboard — summary stats, charts, CSV export
└── Mobile-responsive (participants complete surveys on phone)

Week 13 — Hardening
├── Sentry (mobile + Edge Functions)
├── Tunnel GPS test (find an actual tunnel, verify character hold)
├── Audio route stress test (Bluetooth disconnect during crossfade)
├── Memory profiling: 60-min drive session in Instruments
├── Battery test: all three modes
├── Offline fallback: cached tracks, pre-baked hype, graceful API degradation
└── Drive character field test: motorway merge, urban stop-start, late night

Week 14 — Beta + Launch
├── Beta cohort: Precious's research participants + 20 additional TestFlight users
├── PostHog funnels instrumented (onboarding, session start, paywall)
├── Sentry crash-free rate target: >99%
├── App Store review submission
└── Coordinate public launch with Precious's first full study cohort
```

---

## Performance Targets

| Metric | Run/Cycle | Drive |
|--------|-----------|-------|
| Crossfade onset latency | <50ms | <50ms |
| BPM confirmation + decision | <100ms after confirmation window | <100ms |
| Drive character stability | N/A | Stable after 15s, <200ms per update |
| Hypeman audio start (cached) | <100ms | <100ms |
| Hypeman audio start (uncached) | <2500ms | <2500ms (blocked if unsafe) |
| Edge Function cold start (generate-hype) | <300ms | <300ms |
| GPS tunnel hold | N/A | Character held ≤90s, clean re-acquisition |
| CarPlay handoff | N/A | <500ms |
| Session start → first audio | <3s | <3s |
| Memory ceiling (active session) | <150MB | <180MB |
| Battery drain per hour | <8% | <6% |

---

## Risk Register

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| CarPlay entitlement delayed | High | High | Apply Week 1. Simulator testing unblocked. Physical test Week 9. |
| Phrase boundary frame math | High | Medium | CrossfadeScheduler tested in isolation. 8s buffer rule. Budget a day. |
| DriveCharacter oscillation | Medium | Medium | 15s hysteresis. Field test Week 13. |
| ElevenLabs latency spike | Low | High | Speculative pre-generation covers >90% of triggers. Pre-baked fallback covers the rest. |
| Epidemic Sound API access delayed | Medium | High | Start API request Week 1. Artlist as backup library. |
| PostHog flag unavailable at session start | Low | Medium | Default to `.standard` capabilities if flag fetch fails. Cache last known value. |
| Research participant toggle confound | Mitigated | High (academic) | Toggle disabled for all research participants. Attempts logged as PostHog events. |
| Bluetooth disconnect during crossfade | Low | Medium | `AVAudioEngineConfigurationChange` handler reinstates graph. Test deliberately. |
| App Store background location rejection | Low | High | Fitness app precedent (Strava, Nike Run Club). Clear justification in review notes. |
| Edge Function cold start blocks hype | Low | Medium | Speculative generation fires 20–90s before trigger. Cold start is amortised. |
| Research consent scope (product vs academic) | Medium | Medium | UWE ethics board conversation before first participant onboards. |

---

*SURGE Production Specification v1.0*
*AI4E1 Ltd — this document supersedes SURGE_ARCH_SPEC_V2.md, SURGE_ARCH_SPEC_V3.md, SURGE_ARCH_SPEC_V3 (1).md, and the Phase 1 spec in more.md*
