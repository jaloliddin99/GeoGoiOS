import CoreLocation
import Foundation

/// The parts of an address server's answer that make up a name.
struct FoundPlace: Decodable {
    struct Parts: Decodable {
        var house_number: String?
        var road: String?
        var neighbourhood: String?
    }

    var name: String?
    var display_name: String?
    var address: Parts?

    /// Nil when there is nothing to call the place by, so that another server can be asked.
    var title: String? {
        let name = name.nonEmpty
        let house = address?.house_number.nonEmpty
        let road = address?.road.nonEmpty
        let area = address?.neighbourhood.nonEmpty

        let title: String?
        if let road {
            title = house.map { "\(road), \($0)" } ?? name ?? road
        } else if let area {
            title = house.map { "\(area), \($0)" } ?? area
        } else {
            title = house ?? name
        }
        return title?
            .replacingOccurrences(of: "улица", with: "")
            .replacingOccurrences(of: "проезд", with: "пр-д")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The answer of the second address server.
struct FoundFeatures: Decodable {
    struct Feature: Decodable {
        struct Properties: Decodable {
            var name: String?
            var street: String?
            var housenumber: String?
        }
        var properties: Properties
    }

    var features: [Feature]

    var title: String? {
        guard let place = features.first?.properties, let street = place.street.nonEmpty ?? place.name.nonEmpty else {
            return nil
        }
        return place.housenumber.nonEmpty.map { "\(street), \($0)" } ?? street
    }
}

enum PickupAddress {
    typealias Lookup = () async -> String?

    /// How long one server may take before the next one is asked.
    static let wait: TimeInterval = 6

    /// The name of a point, from the first of `lookups` that knows it.
    static func name(fallback: String, lookups: [Lookup]) async -> String {
        for lookup in lookups where !Task.isCancelled {
            if let name = await lookup().nonEmpty { return name }
        }
        return fallback
    }

    /// Asks the region's own server first, then the two that Android falls back on.
    static func name(of point: CLLocationCoordinate2D, server: String, lang: String) async -> String {
        let lat = String(point.latitude)
        let lon = String(point.longitude)
        let network = NetworkService.shared
        let headers = ["Accept-Language": lang]
        let base = server.hasSuffix("/") ? server : server + "/"

        return await name(fallback: pointName(lang: lang), lookups: [
            {
                let place: FoundPlace? = await network.read(base + "reverse", params: [
                    "format": Constants.FORMAT, "lat": lat, "lon": lon,
                    "addressdetails": "1", "accept-language": lang,
                ], headers: headers, timeout: wait)
                return place?.title
            },
            {
                let found: FoundFeatures? = await network.read("http://map.uz.taxi:4000/v1/reverse", params: [
                    "point.lat": lat, "point.lon": lon, "zoom": "18", "format": Constants.FORMAT,
                ], headers: headers, timeout: wait)
                return found?.title
            },
            {
                let place: FoundPlace? = await network.read("https://nominatim.openstreetmap.org/reverse", params: [
                    "lat": lat, "lon": lon, "zoom": "18", "format": Constants.FORMAT,
                ], headers: headers, timeout: wait)
                return place?.title ?? place?.display_name
            },
        ])
    }

    /// What a point without an address is called.
    static func pointName(lang: String) -> String {
        switch lang {
        case "uz": return "Xaritadagi nuqta"
        case "en": return "Point on the map"
        case "kaa": return "Kartadaǵı noqat"
        default: return "Точка на карте"
        }
    }
}

extension Optional where Wrapped == String {
    /// Nil for text with nothing in it: servers send both.
    var nonEmpty: String? {
        guard let text = self?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
