import Foundation

// What the app has and these tests do without.

enum Constants {
    static let FORMAT = "jsonv2"
}

final class NetworkService {
    static let shared = NetworkService()
    func read<T: Decodable>(_ address: String, params: [String: String], headers: [String: String], timeout: TimeInterval) async -> T? { nil }
}
