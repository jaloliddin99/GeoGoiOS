import Foundation

/// A rating the server does not have yet.
struct PendingRating: Codable, Equatable {
    let userId: Int
    let orderId: Int64
    let stars: Int
    let comment: String
    let givenAt: Date
}

/// Keeps ratings until the server has them, and remembers running orders, so that their end is noticed even after a
/// restart. Both live in the app's settings and go with them at sign-out.
struct RideMemory {
    private let settings: UserDefaults
    private static let ratingsKey = "WAITING_RATINGS"
    private static let ordersKey = "OPEN_ORDERS"
    static let keepFor: TimeInterval = 7 * 24 * 60 * 60

    init(settings: UserDefaults = .standard) {
        self.settings = settings
    }

    var ratings: [PendingRating] {
        guard let data = settings.data(forKey: Self.ratingsKey) else { return [] }
        return (try? JSONDecoder().decode([PendingRating].self, from: data)) ?? []
    }

    /// A second rating of the same order replaces the first.
    func keep(_ rating: PendingRating) {
        save(ratings.filter { $0.orderId != rating.orderId } + [rating])
    }

    func forget(_ rating: PendingRating) {
        save(ratings.filter { $0 != rating })
    }

    /// Those of this passenger that are still worth sending; older ones are thrown away.
    func waiting(userId: Int, now: Date = Date()) -> [PendingRating] {
        let fresh = ratings.filter { now.timeIntervalSince($0.givenAt) < Self.keepFor }
        save(fresh)
        return fresh.filter { $0.userId == userId }
    }

    private func save(_ ratings: [PendingRating]) {
        settings.set(try? JSONEncoder().encode(ratings), forKey: Self.ratingsKey)
    }

    var openOrders: [Int64] {
        (settings.array(forKey: Self.ordersKey) as? [NSNumber] ?? []).map(\.int64Value)
    }

    func rememberOpen(_ orderId: Int64) {
        guard orderId > 0, !openOrders.contains(orderId) else { return }
        settings.set((openOrders + [orderId]).map(NSNumber.init), forKey: Self.ordersKey)
    }

    func forgetOpen(_ orderId: Int64) {
        settings.set(openOrders.filter { $0 != orderId }.map(NSNumber.init), forKey: Self.ordersKey)
    }

    /// Whether asking again could not change the answer: the server took it, or refused it for good. A refused signature
    /// (a wrong phone clock), a timeout, too many requests and the server's own failures are worth another try later.
    static func isFinal(_ status: Int?) -> Bool {
        guard let status else { return false }
        return (200...299).contains(status) || ((400...499).contains(status) && ![401, 408, 429].contains(status))
    }
}
