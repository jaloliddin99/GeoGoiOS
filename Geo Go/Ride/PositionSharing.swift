import CoreLocation

/// Shows the driver on the way, or waiting, where the passenger is. Goes on while the phone is locked; iOS then shows
/// its own sign that the place is being used. Use from the main thread only.
final class PositionSharing: NSObject, CLLocationManagerDelegate {
    private let locations = CLLocationManager()
    private var newest: CLLocationCoordinate2D?
    private var sending: Task<Void, Never>?

    /// Sends one place to the server; false when the server refuses, which it goes on doing.
    typealias Send = (CLLocationCoordinate2D) async -> Bool

    override init() {
        super.init()
        locations.delegate = self
        locations.desiredAccuracy = kCLLocationAccuracyBest
    }

    /// Calls `ended` when the server takes no more positions or the time is over, not after `stop`.
    func start(send: @escaping Send, ended: @escaping () -> Void) {
        stop()
        // The test account has one fixed place.
        let isTest = UserDefaults.standard.string(forKey: Constants.USER_PHONE) == Constants.DEFAULT_PHONE_NUMBER
        newest = isTest ? DataHolder.location : nil
        if !isTest {
            if locations.authorizationStatus == .notDetermined { locations.requestWhenInUseAuthorization() }
            locations.allowsBackgroundLocationUpdates = true
            locations.pausesLocationUpdatesAutomatically = false
            locations.showsBackgroundLocationIndicator = true
            locations.startUpdatingLocation()
        }
        sending = Task { @MainActor [weak self] in
            await PositionSending.run(place: { self?.newest }, send: send)
            guard !Task.isCancelled else { return }
            self?.stop()
            ended()
        }
    }

    func stop() {
        sending?.cancel()
        sending = nil
        locations.stopUpdatingLocation()
        locations.allowsBackgroundLocationUpdates = false
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        newest = all.last?.coordinate ?? newest
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
