import CoreLocation
import Foundation

/// Where a region's tracking server is. Its path is both the Socket.IO path and the namespace.
struct TrackingAddress: Equatable {
    let server: URL
    let path: String

    /// Tashkent's server has tracking, but the server lookup gives its address without the path.
    private static let tashkent = "https://uz.geogo.io"

    /// `given` is the address saved at login. One without a path belongs to a region that has no tracking, except Tashkent.
    init?(_ given: String?) {
        guard var address = given?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        while address.hasSuffix("/") { address.removeLast() }
        if address == Self.tashkent { address += "/tracking" }

        guard var parts = URLComponents(string: address), parts.scheme == "https", !parts.path.isEmpty else { return nil }
        path = parts.path
        parts.path = ""
        guard let server = parts.url else { return nil }
        self.server = server
    }
}

/// Where the driver is. `heading` is in degrees from north, when it is known.
struct DriverPosition: Equatable {
    let latitude: Double
    let longitude: Double
    var heading: Double?
    var speed: Double?
    /// False for the last known position of a driver who has stopped sending.
    var isLive = true
    var measuredAt: Int64 = 0

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

struct TrackedDriver: Equatable {
    let id: String
    let name: String
    let rating: Double?
}

/// One message of the tracking server.
struct TrackingMessage {
    let body: [String: Any]

    init?(_ data: [Any]) {
        guard let body = data.first as? [String: Any] else { return nil }
        self.body = body
    }

    var orderId: Int64? { (body["orderId"] as? NSNumber)?.int64Value }
    var status: Int? { (body["status"] as? NSNumber)?.intValue }

    var driver: TrackedDriver? {
        guard let driver = body["driver"] as? [String: Any] else { return nil }
        return TrackedDriver(
            id: driver["id"].map { "\($0)" } ?? "",
            name: driver["name"] as? String ?? "",
            rating: (driver["rating"] as? NSNumber)?.doubleValue
        )
    }

    /// The position itself, or the one inside a snapshot; nil when there is none.
    var position: DriverPosition? {
        guard let place = body["lat"] != nil ? body : body["location"] as? [String: Any],
              let latitude = (place["lat"] as? NSNumber)?.doubleValue,
              let longitude = (place["lon"] as? NSNumber)?.doubleValue else { return nil }
        return DriverPosition(
            latitude: latitude,
            longitude: longitude,
            heading: (place["heading"] as? NSNumber)?.doubleValue,
            speed: (place["speed"] as? NSNumber)?.doubleValue,
            isLive: !((place["stale"] as? NSNumber)?.boolValue ?? false),
            measuredAt: (place["measuredAt"] as? NSNumber)?.int64Value ?? 0
        )
    }
}
