#if DEBUG
import Foundation

/// Logs in to the test server and gets the one-time pass for a session (guide R6.7). The app's own login must never be
/// sent there: the app's own server gives a one-time ticket for it instead. No secret is ever logged or shown.
@MainActor
final class PilotLogin {
    struct Failure: Error, Equatable {
        /// Nil when no answer came.
        var status: Int?
        var code: String?
        /// Which server and step it was.
        var place = ""
    }

    /// The server's window for tests is not open.
    nonisolated static let closed = "CLOSED"
    nonisolated static let peerMissing = "PEER_LOGIN_REQUIRED"
    nonisolated static let orderDenied = "ORDER_DENIED"
    private static let checkEveryMs: Int64 = 2_000
    /// Ten minutes; then a tap is needed.
    private static let peerChecks = 300

    private let server: PilotServer
    /// From the app's own server; see `PilotTickets`.
    private let ticket: @MainActor (_ orderId: Int64) async throws -> String
    private let deviceId: String
    private let clock: VoipClock
    /// The server was open the last time, so it need not be asked first.
    private var isKnownOpen = false

    init(server: PilotServer, ticket: @escaping @MainActor (Int64) async throws -> String, deviceId: String, clock: VoipClock) {
        self.server = server
        self.ticket = ticket
        self.deviceId = deviceId
        self.clock = clock
    }

    /// Between orders: does ahead what needs no order, so that the next `run` is short.
    func prepare() async {
        if !isKnownOpen { try? await checkOpen() }
    }

    /// The pass, which works once and for seconds. `onWaiting`: the driver's app has not logged in yet.
    func run(orderId: Int64, onWaiting: () -> Void) async throws -> String {
        let wasKnownOpen = isKnownOpen
        if !wasKnownOpen { try await checkOpen() }
        do {
            return try await logIn(orderId, onWaiting)
        } catch {
            isKnownOpen = false
            if wasKnownOpen, (error as? Failure)?.status == 503 { try await checkOpen() }
            throw error
        }
    }

    private func logIn(_ orderId: Int64, _ onWaiting: () -> Void) async throws -> String {
        let ticket = try await self.ticket(orderId)
        let token = try await server.secret(
            "loginToken", from: "/v1/voip/app/test-login", bearer: ticket,
            ["appId": VoipContract.appId, "deviceId": deviceId]
        )
        return try await access(orderId, token, onWaiting)
    }

    private func checkOpen() async throws {
        let reply = await server.send("/healthz", method: "GET")
        isKnownOpen = Health(reply?.body)?.isOpen == true
        guard !isKnownOpen else { return }
        var failure = server.failure("/healthz", reply)
        if reply != nil { failure.code = Self.closed }
        throw failure
    }

    /// Asks again and again while the driver's app is missing.
    private func access(_ orderId: Int64, _ token: String, _ onWaiting: () -> Void) async throws -> String {
        let fields = ["deviceId": deviceId, "orderId": String(orderId)]
        for _ in 0..<Self.peerChecks {
            do {
                return try await server.secret("bootstrapBearer", from: "/v1/voip/app/access", bearer: token, fields)
            } catch let failure as Failure where failure.code == Self.peerMissing {
                onWaiting()
            }
            try await clock.sleep(Self.checkEveryMs)
        }
        throw Failure(status: 409, code: Self.peerMissing)
    }
}

/// Requests to one server.
@MainActor
struct PilotServer {
    /// Without a slash at the end.
    let base: String
    let http: VoipHttp

    /// Nil when no answer came.
    func send(
        _ path: String, method: String = "POST", bearer: String? = nil, headers: [String: String] = [:],
        fields: [String: String]? = nil
    ) async -> VoipReply? {
        guard let url = URL(string: base + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let fields {
            request.httpBody = try? JSONEncoder().encode(fields)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        return try? await http.send(request)
    }

    /// `name` from a 200 reply; anything else throws `PilotLogin.Failure`.
    func secret(
        _ name: String, from path: String, bearer: String? = nil, headers: [String: String] = [:],
        _ fields: [String: String]
    ) async throws -> String {
        let answer = await send(path, bearer: bearer, headers: headers, fields: fields)
        guard let reply = answer, reply.status == 200, let body = reply.body,
              let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let value = root[name] as? String, Self.fitsHeader(value)
        else { throw failure(path, answer) }
        return value
    }

    func failure(_ path: String, _ reply: VoipReply?) -> PilotLogin.Failure {
        let host = URL(string: base)?.host ?? base
        let step = path.split(separator: "/").last ?? ""
        return PilotLogin.Failure(
            status: reply?.status, code: VoipContract.errorCode(reply?.body), place: "\(host) \(step)"
        )
    }

    /// Whether `text` can travel in an `Authorization` header.
    private static func fitsHeader(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }
}

private struct Health: Decodable {
    let pairing: Bool?
    let voip: Bool
    let sip: Bool

    init?(_ body: Data?) {
        guard let body, let health = try? JSONDecoder().decode(Self.self, from: body) else { return nil }
        self = health
    }

    /// `pairing` belongs to the earlier tests: while it is on, the server is not ready for this one.
    var isOpen: Bool { voip && sip && pairing != true }
}
#endif
