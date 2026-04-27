import Foundation

final class BpmEngine {
    private let mode: ActivityMode
    private(set) var currentBpm: Int = 0
    private var lastTransitionAt: Date = .distantPast

    // Confirmation — target must hold before we commit to a crossfade
    private var pendingTargetBpm: Int?
    private var pendingSince: Date = .distantPast

    private var confirmDuration: TimeInterval    { mode == .drive ? 20 : 10 }
    private var minTransitionInterval: TimeInterval { mode == .drive ? 90 : 45 }
    private var changeThreshold: Int              { mode == .drive ? 12 : 8  }

    init(mode: ActivityMode) {
        self.mode = mode
    }

    enum TransitionDecision: Equatable {
        case hold
        case transition(toBpm: Int)
    }

    func evaluate(
        speedKmh: Double,
        driveCharacter: DriveCharacter? = nil,
        now: Date = Date()
    ) -> TransitionDecision {
        let target = targetBpm(speedKmh: speedKmh, driveCharacter: driveCharacter)

        guard now.timeIntervalSince(lastTransitionAt) > minTransitionInterval else { return .hold }
        guard abs(target - currentBpm) >= changeThreshold else {
            pendingTargetBpm = nil
            return .hold
        }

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

    // MARK: - Private

    private func targetBpm(speedKmh: Double, driveCharacter: DriveCharacter?) -> Int {
        if mode == .drive {
            guard let character = driveCharacter else { return currentBpm }
            return BpmMaps.driveCharacterBpm[character]!.target
        }
        return interpolateBpm(speedKmh: speedKmh, map: BpmMaps.motion[mode]!)
    }

    private func interpolateBpm(speedKmh: Double, map: [(speed: Double, bpm: Int)]) -> Int {
        guard !map.isEmpty else { return currentBpm }
        if speedKmh <= map.first!.speed { return map.first!.bpm }
        if speedKmh >= map.last!.speed  { return map.last!.bpm  }

        for i in 0..<map.count - 1 {
            let lo = map[i], hi = map[i + 1]
            if speedKmh >= lo.speed && speedKmh < hi.speed {
                let t = (speedKmh - lo.speed) / (hi.speed - lo.speed)
                return Int((Double(lo.bpm) + t * Double(hi.bpm - lo.bpm)).rounded())
            }
        }
        return currentBpm
    }
}

// MARK: - BPM Maps

enum BpmMaps {
    static let motion: [ActivityMode: [(speed: Double, bpm: Int)]] = [
        .run: [
            (0, 80), (5, 100), (8, 120), (10, 140),
            (12, 155), (16, 170), (20, 180),
        ],
        .cycle: [
            (0, 90), (10, 110), (20, 125),
            (30, 140), (40, 155), (50, 165),
        ],
    ]

    static let driveCharacterBpm: [DriveCharacter: (min: Int, target: Int, max: Int)] = [
        .urban:     (85,  95,  105),
        .commute:   (100, 110, 120),
        .cruise:    (100, 115, 125),
        .spirited:  (120, 132, 145),
        .lateNight: (75,  88,  100),
    ]
}
