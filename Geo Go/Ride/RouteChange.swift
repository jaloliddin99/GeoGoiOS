/// A change of where a ride that is going on leads.
enum RouteChange: String, Identifiable {
    case stop, destination

    var id: String { rawValue }

    /// The most places an order can have and still take one more stop.
    static let mostPlaces = 4

    /// `route` with `place` in it, as the server wants it: without the pickup, which it puts in front itself.
    func stops<Place>(of route: [Place], with place: Place) -> [Place] {
        let stops = Array(route.dropFirst())
        switch self {
            case .stop: return stops.dropLast() + [place] + stops.suffix(1)
            case .destination: return stops.dropLast() + [place]
        }
    }
}
