import CoreLocation
import Foundation

/// How far a car has come along a route.
struct RouteProgress {
    /// The part of the route still ahead, starting at the car's place on it.
    let ahead: [CLLocationCoordinate2D]
    let metersAhead: Double
    /// How far the car is from the route; large when it took another way.
    let metersOffRoute: Double

    /// From here on the driver has taken another way.
    static let offRouteMeters = 80.0
    /// At least this long between two requests for a route.
    static let pause: TimeInterval = 15

    /// Finds the place on `route` nearest to `car`; nil when the route has no length.
    init?(route: [CLLocationCoordinate2D], car: CLLocationCoordinate2D) {
        guard route.count >= 2 else { return nil }
        // Flat coordinates in metres around the car: exact enough over the length of a ride.
        let metersPerLat = 6_371_000.0 * .pi / 180
        let metersPerLon = metersPerLat * cos(car.latitude * .pi / 180)
        func x(_ point: CLLocationCoordinate2D) -> Double { (point.longitude - car.longitude) * metersPerLon }
        func y(_ point: CLLocationCoordinate2D) -> Double { (point.latitude - car.latitude) * metersPerLat }

        var nearest = Double.greatestFiniteMagnitude
        var segment = 0
        var share = 0.0
        for i in 0..<(route.count - 1) {
            let fromX = x(route[i]), fromY = y(route[i])
            let alongX = x(route[i + 1]) - fromX, alongY = y(route[i + 1]) - fromY
            let squared = alongX * alongX + alongY * alongY
            let part = squared == 0 ? 0 : min(max(-(fromX * alongX + fromY * alongY) / squared, 0), 1)
            let distance = hypot(fromX + part * alongX, fromY + part * alongY)
            if distance < nearest {
                nearest = distance
                segment = i
                share = part
            }
        }
        let from = route[segment], to = route[segment + 1]
        let place = CLLocationCoordinate2D(
            latitude: from.latitude + (to.latitude - from.latitude) * share,
            longitude: from.longitude + (to.longitude - from.longitude) * share
        )
        ahead = [place] + route[(segment + 1)...]
        metersAhead = zip(ahead, ahead.dropFirst()).reduce(0) { $0 + hypot(x($1.1) - x($1.0), y($1.1) - y($1.0)) }
        metersOffRoute = nearest
    }

    /// A rough time for the rest of the way, about 24 km/h with lights and turns, at least one minute.
    var minutesAhead: Int { max(1, Int((metersAhead / 400).rounded())) }
}
