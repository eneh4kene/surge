import Foundation

final class DriveCharacterEngine {
    private let windowSize = 30
    private var speedHistory:  [Double] = []
    private var accelHistory:  [Double] = []
    private var lastSpeed:     Double = 0
    private var lastUpdateTime: Date = Date()

    // Hysteresis — candidate must hold for 15s before we commit
    private var confirmedCharacter: DriveCharacter = .commute
    private var pendingCharacter:   DriveCharacter?
    private var pendingSince:        Date = .distantPast
    private let confirmDuration:     TimeInterval = 15

    func update(speedKmh: Double, timestamp: Date) -> DriveSnapshot {
        let dt = timestamp.timeIntervalSince(lastUpdateTime)
        let accel = dt > 0 ? (speedKmh - lastSpeed) / dt : 0

        speedHistory.append(speedKmh)
        accelHistory.append(accel)

        if speedHistory.count > windowSize {
            speedHistory.removeFirst()
            accelHistory.removeFirst()
        }

        lastSpeed = speedKmh
        lastUpdateTime = timestamp

        let raw    = classify()
        let stable = stabilise(raw, timestamp: timestamp)

        return DriveSnapshot(
            character:             stable,
            avgSpeedKmh:           average(speedHistory),
            accelerationVariance:  variance(accelHistory),
            isAccelerating:        accelHistory.suffix(5).contains { $0 > 4 },
            inTunnel:              speedHistory.count < 5,
            confidence:            raw == stable ? 0.9 : 0.6
        )
    }

    func reset() {
        speedHistory.removeAll()
        accelHistory.removeAll()
        lastSpeed = 0
        confirmedCharacter = .commute
        pendingCharacter = nil
    }

    // MARK: - Private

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
        let hour     = Calendar.current.component(.hour, from: Date())
        let isNight  = hour >= 22 || hour < 5

        if avgSpeed < 35 && speedVar > 40 { return .urban    }
        if accelVar > 60                  { return .spirited  }
        if avgSpeed > 55 && speedVar < 15 { return isNight ? .lateNight : .cruise }
        if isNight && speedVar < 25       { return .lateNight }
        return .commute
    }

    private func average(_ arr: [Double]) -> Double {
        arr.isEmpty ? 0 : arr.reduce(0, +) / Double(arr.count)
    }

    private func variance(_ arr: [Double]) -> Double {
        let avg = average(arr)
        return average(arr.map { pow($0 - avg, 2) })
    }
}
