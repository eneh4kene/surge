import Foundation

struct KalmanFilter {
    private var Q: Double
    private var R: Double
    private var P: Double = 1.0
    private var K: Double = 0.0
    private var x: Double = 0.0

    private let useJerkFilter: Bool
    private var prevSmoothed: Double = 0
    private let jerkThreshold: Double = 15      // km/h change per second
    private let jerkClampDuration: TimeInterval = 2.0
    private var jerkClampUntil: Date = .distantPast

    init(Q: Double = 0.1, R: Double = 1.0, useJerkFilter: Bool = false) {
        self.Q = Q
        self.R = R
        self.useJerkFilter = useJerkFilter
    }

    mutating func filter(_ measurement: Double) -> Double {
        if useJerkFilter {
            if abs(measurement - prevSmoothed) > jerkThreshold {
                jerkClampUntil = Date().addingTimeInterval(jerkClampDuration)
            }
            if Date() < jerkClampUntil {
                return prevSmoothed
            }
        }

        P += Q
        K = P / (P + R)
        x += K * (measurement - x)
        P = (1 - K) * P
        prevSmoothed = x
        return x
    }

    mutating func reset() {
        P = 1.0
        K = 0.0
        x = 0.0
        prevSmoothed = 0
        jerkClampUntil = .distantPast
    }
}

func makeKalmanFilter(for mode: ActivityMode) -> KalmanFilter {
    switch mode {
    case .run:   return KalmanFilter(Q: 0.1,  R: 1.0)
    case .cycle: return KalmanFilter(Q: 0.15, R: 0.8)
    case .drive: return KalmanFilter(Q: 0.3,  R: 0.5, useJerkFilter: true)
    }
}
