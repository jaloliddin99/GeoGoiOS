import Foundation

/// A place the passenger can choose: one they have ridden to, or one that was searched for.
struct RecentPlace: Identifiable, Equatable {
    let name: String
    let latitude: Double
    let longitude: Double

    var id: String { "\(name) \(latitude) \(longitude)" }

    /// The places as given, without those that cannot be driven to and those that came before.
    static func distinct(_ places: [RecentPlace]) -> [RecentPlace] {
        var known = Set<String>()
        return places.filter { place in
            let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !name.isEmpty && (place.latitude != 0 || place.longitude != 0) && known.insert(name).inserted
        }
    }
}
