import CairnCore
import CoreLocation
import CoreMotion
import Observation

/// Live position and compass, straight from the phone's sensors. Nothing here is ever simulated.
@MainActor @Observable
final class Locator: NSObject, CLLocationManagerDelegate {
    private(set) var fix: Fix?
    private(set) var compass: CompassReading?
    private(set) var compassTime = Date.distantPast
    /// Steadied headings for drawing. The raw reading is kept in `compass`.
    private(set) var steadyTrue: Double?
    private(set) var steadyMagnetic: Double?
    private(set) var permission: CLAuthorizationStatus
    private(set) var precise = true
    private(set) var problem: String?
    /// The compass only works well with the phone held flat.
    private(set) var isTilted = false

    var onFix: ((Fix) -> Void)?
    var onHeading: (() -> Void)?

    private let manager = CLLocationManager()
    private let motion = CMMotionManager()
    private var trueFilter = HeadingFilter()
    private var magneticFilter = HeadingFilter()
    private var recording = false

    var hasCompass: Bool { CLLocationManager.headingAvailable() }
    var isAllowed: Bool { permission == .authorizedWhenInUse || permission == .authorizedAlways }

    override init() {
        permission = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.headingFilter = 1
        setAccuracy()
    }

    func start() {
        guard isAllowed else {
            if permission == .notDetermined { manager.requestWhenInUseAuthorization() }
            return
        }
        manager.startUpdatingLocation()
        if hasCompass { manager.startUpdatingHeading() }
        watchTilt(true)
    }

    /// Stops the sensors when nobody is looking, to save battery. A hike being recorded carries on,
    /// with the compass too, because the Lock Screen card points to the summit.
    func rest() {
        watchTilt(false)
        if !recording {
            manager.stopUpdatingHeading()
            manager.stopUpdatingLocation()
        }
    }

    func setRecording(_ on: Bool) {
        recording = on
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        setAccuracy()
        if on { start() }
    }

    func askForPrecise() {
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Navigation") { _ in }
    }

    private func setAccuracy() {
        manager.desiredAccuracy = recording ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = recording ? 4 : 8
    }

    private func watchTilt(_ on: Bool) {
        guard motion.isDeviceMotionAvailable else { return }
        guard on else { motion.stopDeviceMotionUpdates(); return }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.4
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let z = data?.gravity.z else { return }
            MainActor.assumeIsolated {
                let tilted = z > -0.6
                if self?.isTilted != tilted { self?.isTilted = tilted }
            }
        }
    }

    // The manager was made on the main thread, so it calls back there.
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated {
            permission = manager.authorizationStatus
            precise = manager.accuracyAuthorization == .fullAccuracy
            problem = permission == .denied || permission == .restricted ? "Location is off for Cairn. Turn it on in Settings to see where you are." : nil
            if isAllowed { start() }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            for l in locations where l.horizontalAccuracy >= 0 {
                let f = Fix(Coordinate(l.coordinate.latitude, l.coordinate.longitude), time: l.timestamp, accuracy: l.horizontalAccuracy,
                            altitude: l.verticalAccuracy > 0 ? l.altitude : nil, altitudeAccuracy: l.verticalAccuracy > 0 ? l.verticalAccuracy : nil,
                            speed: l.speed >= 0 ? l.speed : nil)
                fix = f
                onFix?(f)
            }
            problem = nil
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        MainActor.assumeIsolated {
            compass = CompassReading(magneticHeading: h.magneticHeading, trueHeading: h.trueHeading >= 0 ? h.trueHeading : nil, accuracy: h.headingAccuracy)
            steadyMagnetic = magneticFilter.add(h.magneticHeading)
            steadyTrue = h.trueHeading >= 0 ? trueFilter.add(h.trueHeading) : nil
            compassTime = .now
            onHeading?()
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        // "Unknown location" is temporary and Core Location keeps trying.
        if (error as? CLError)?.code == .locationUnknown { return }
        MainActor.assumeIsolated { if isAllowed { problem = "The phone cannot find its position right now." } }
    }

    nonisolated func locationManagerShouldDisplayHeadingCalibration(_ m: CLLocationManager) -> Bool { true }
}
