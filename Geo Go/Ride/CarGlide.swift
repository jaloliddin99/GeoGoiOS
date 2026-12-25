import CoreLocation
import Foundation

/// The way of a car from one reported position to the next.
struct CarGlide {
    let from: CLLocationCoordinate2D
    let to: CLLocationCoordinate2D
    let startHeading: Double
    let turn: Double
    let duration: TimeInterval

    /// `sinceLast` is the time since the position before: the next one comes about as long after this one, so the car
    /// arrives just as it is needed there and does not stop in between.
    init(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, startHeading: Double, newHeading: Double?, sinceLast: TimeInterval) {
        self.from = from
        self.to = to
        self.startHeading = startHeading
        turn = newHeading.map { Self.shortTurn(from: startHeading, to: $0) } ?? 0
        duration = Self.isFar(from, to) ? 0 : min(max(sinceLast, 0.5), 3)
    }

    func place(at share: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: from.latitude + (to.latitude - from.latitude) * share,
            longitude: from.longitude + (to.longitude - from.longitude) * share
        )
    }

    /// The turn is done early: a car points where it goes before it gets there.
    func heading(at share: Double) -> Double { startHeading + turn * min(share * 3, 1) }

    /// Between -180 and 180 degrees, so that a car going from 350 to 10 does not spin round.
    static func shortTurn(from: Double, to: Double) -> Double {
        ((to - from).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    /// About a kilometre: after such a gap the car is put there at once.
    private static func isFar(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool {
        abs(a.latitude - b.latitude) > 0.01 || abs(a.longitude - b.longitude) > 0.01
    }
}
