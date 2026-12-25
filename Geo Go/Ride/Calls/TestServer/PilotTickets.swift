#if DEBUG
import Foundation

/// Asks the app's own server for a ticket to the test server (guide R6.7): the passenger's ordinary login, shown as a
/// signed request for the order. That request itself is never sent, and nothing of the ordinary login goes to the test
/// server.
@MainActor
struct PilotTickets {
    let server: PilotServer
    let deviceId: String
    /// The signed headers of the request for this order. Nil when nobody is logged in.
    let signature: @MainActor (_ orderId: Int64) -> [String: String]?

    func ticket(orderId: Int64) async throws -> String {
        guard let headers = signature(orderId) else { throw PilotLogin.Failure(code: "NOT_LOGGED_IN", place: "ticket") }
        return try await server.secret(
            "loginToken", from: "/client/mobile/voip/bootstrap", headers: headers,
            ["deviceId": deviceId, "orderId": String(orderId)]
        )
    }
}
#endif
