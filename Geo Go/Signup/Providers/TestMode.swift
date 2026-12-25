#if DEBUG
import Foundation

/// What the test server gave this phone: it stands in for the App Check token.
struct TestSession {
    let token: String
    let phone: String
    let endsAt: Date
}

/// Keeps the session between starts of the app, since each one has profiles of its own.
protocol TestSessionStore {
    func load() -> TestSession?
    func save(_ session: TestSession)
}

/// The signup against the backend's test server (guide "GeoGo S1 test", 2026-12-25). That server makes up the answers of
/// the providers itself: no page of a provider opens, no message is sent, and nothing real may go there, neither a phone
/// number nor a token of Firebase.
@MainActor
final class TestMode: SignupTestMode {
    private static let lifetime: TimeInterval = 3600

    private let address: SignupAddress
    private let send: SignupApi.Send
    private let store: TestSessionStore
    private let now: () -> Date
    private let log: (String) -> Void

    private var session: TestSession?
    private var isChecked = false
    /// Two requests at once must not open two sessions.
    private var opening: Task<String, Error>?
    /// The made-up answer of the provider, by the attempt it belongs to. Only the last one counts.
    private var proof: (attempt: String, proof: SignupProof)?

    init(
        address: SignupAddress, send: @escaping SignupApi.Send, store: TestSessionStore,
        now: @escaping () -> Date, log: @escaping (String) -> Void
    ) {
        self.address = address
        self.send = send
        self.store = store
        self.now = now
        self.log = log
        session = store.load()
    }

    var phone: String? { session?.phone }

    func code(_ invitation: SignupChallenge.Invitation) -> String? {
        if case .code(let code)? = proof(for: invitation) { code } else { nil }
    }

    func proof(for invitation: SignupChallenge.Invitation) -> SignupProof? {
        proof?.attempt == invitation.attempt ? proof?.proof : nil
    }

    func token(renewed: Bool) async throws -> String {
        if let opening { return try await opening.value }
        if !renewed, isChecked, let session, now() < session.endsAt { return session.token }
        let new = Task { try await open(renewed: renewed) }
        opening = new
        defer { opening = nil }
        return try await new.value
    }

    func post(
        _ route: String, _ body: [String: String], _ token: String?, _ method: SignupMethod?, through api: SignupApi
    ) async throws -> SignupContract.Fields {
        // The app asks with the test number anyway; this makes sure that no other one leaves the phone.
        if let phone = body["phone"], phone != "+" + (session?.phone ?? "") {
            throw SignupFailure(problem: .badRequest, code: "USE_TEST_NUMBER_ONLY")
        }
        let answer = try await api.post(route, body, token: token, method: method)
        if route == "start" {
            proof = SignupContract.text(answer["challengeId"]).flatMap { id in Self.proof(in: answer).map { (id, $0) } }
        } else if route == "finish" {
            log("test profile \(SignupContract.text(answer["profileId"]) ?? "?") created=\(answer["created"] as? Bool == true)")
        }
        return answer
    }

    private func open(renewed: Bool) async throws -> String {
        try await checkServer()
        if !renewed, let session, now() < session.endsAt { return session.token }
        var request = URLRequest(url: try url("test/session"))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"platform":"ios"}"#.utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let answer = try await ask(request)
        guard let token = SignupContract.text(answer["testSession"]), let phone = SignupContract.text(answer["testPhone"]) else {
            throw SignupFailure(problem: .unavailable, code: "UNREADABLE_ANSWER")
        }
        let new = TestSession(
            token: token, phone: phone.filter { $0.isASCII && $0.isNumber }, endsAt: now().addingTimeInterval(Self.lifetime)
        )
        session = new
        store.save(new)
        return token
    }

    /// Stops everything unless the server says that it is the test server. Once for each start of the app, and before each
    /// new session.
    private func checkServer() async throws {
        isChecked = false
        let state = try await ask(URLRequest(url: try url("healthz")))
        guard state["ready"] as? Bool == true, state["mode"] as? String == "sandbox", state["production"] as? Bool == false,
              state["realProviders"] as? Bool == false else {
            throw SignupFailure(problem: .unavailable, code: "NOT_A_TEST_SERVER")
        }
        isChecked = true
    }

    private func url(_ route: String) throws -> URL {
        guard let url = address.url(route) else { throw SignupFailure(problem: .badRequest, code: "BAD_ADDRESS") }
        return url
    }

    private func ask(_ request: URLRequest) async throws -> SignupContract.Fields {
        let name = "ios test \(request.url?.lastPathComponent ?? "")"
        let (data, http): (Data, Int)
        do {
            (data, http) = try await send(request)
        } catch {
            log("\(name) NO_CONNECTION")
            throw SignupFailure(problem: .noConnection, code: "NO_CONNECTION")
        }
        log("\(name) \(http)")
        let answer = SignupContract.fields(data)
        guard (200..<300).contains(http) else { throw SignupContract.refusal(http: http, answer) }
        guard let answer else { throw SignupFailure(problem: .unavailable, code: "UNREADABLE_ANSWER", http: http) }
        return answer
    }

    private static func proof(in answer: SignupContract.Fields) -> SignupProof? {
        guard let fields = answer["testProof"] as? SignupContract.Fields else { return nil }
        if let token = SignupContract.text(fields["idToken"]) { return .idToken(token) }
        guard let code = SignupContract.text(fields["code"]) else { return nil }
        return SignupContract.text(fields["state"]).map { .codeAndState(code: code, state: $0) } ?? .code(code)
    }
}

struct DefaultsTestSessionStore: TestSessionStore {
    private static let key = "signup_test_session"

    func load() -> TestSession? {
        guard let kept = UserDefaults.standard.dictionary(forKey: Self.key), let token = kept["token"] as? String,
              let phone = kept["phone"] as? String, let endsAt = kept["endsAt"] as? Date else { return nil }
        return TestSession(token: token, phone: phone, endsAt: endsAt)
    }

    func save(_ session: TestSession) {
        UserDefaults.standard.set(
            ["token": session.token, "phone": session.phone, "endsAt": session.endsAt] as [String: Any], forKey: Self.key
        )
    }
}
#endif
