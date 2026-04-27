import CoreLocation
import Combine

struct SpeedUpdate {
    let rawKmh: Double
    let smoothedKmh: Double
    let timestamp: Date
    let coordinate: CLLocationCoordinate2D?
}

@Observable
final class SpeedInputModule: NSObject {
    private(set) var latestUpdate: SpeedUpdate?
    private(set) var gpsState: GPSState = .tracking

    var onUpdate: ((SpeedUpdate) -> Void)?

    private let locationManager = CLLocationManager()
    private var kalman: KalmanFilter
    private var mode: ActivityMode = .run

    override init() {
        self.kalman = makeKalmanFilter(for: .run)
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.allowsBackgroundLocationUpdates = true
    }

    func start(mode: ActivityMode) {
        self.mode = mode
        self.kalman = makeKalmanFilter(for: mode)

        locationManager.desiredAccuracy = mode == .drive
            ? kCLLocationAccuracyNearestTenMeters
            : kCLLocationAccuracyBestForNavigation

        locationManager.requestAlwaysAuthorization()
        locationManager.startUpdatingLocation()
    }

    func stop() {
        locationManager.stopUpdatingLocation()
        kalman.reset()
        gpsState = .tracking
    }
}

extension SpeedInputModule: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }

        let rawSpeedMs = max(0, location.speed)
        let rawKmh = rawSpeedMs * 3.6
        let smoothedKmh = kalman.filter(rawKmh)

        gpsState = .tracking

        let update = SpeedUpdate(
            rawKmh: rawKmh,
            smoothedKmh: smoothedKmh,
            timestamp: location.timestamp,
            coordinate: location.coordinate
        )

        latestUpdate = update
        onUpdate?(update)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let clError = error as? CLError {
            switch clError.code {
            case .locationUnknown:
                gpsState = gpsState == .tracking ? .degraded : gpsState
            case .denied, .network:
                gpsState = .lost
            default:
                break
            }
        }
    }
}
