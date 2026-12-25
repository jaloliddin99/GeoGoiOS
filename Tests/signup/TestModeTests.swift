import Foundation

/// A stand-in that behaves as the backend's guide for the test server says.
@MainActor
private final class TestServer {
    var health = #"{"ready":true,"mode":"sandbox","production":false,"realProviders":false}"#
    var sessions: [String] = []
    var tokens: Set<String> = []
    private(set) var asked: [URLRequest] = []
    private var proofs: [String: (provider: String, proof: [String: String])] = [:]
    private var profiles: Set<String> = []

    func count(_ route: String) -> Int { asked.filter { $0.url!.path.hasSuffix("/" + route) }.count }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        asked.append(request)
        let (http, text) = answer(request)
        return (Data(text.utf8), http)
    }

    private func answer(_ request: URLRequest) -> (Int, String) {
        let route = request.url!.path.replacingOccurrences(of: "/v1/client/signup/", with: "")
        if route == "healthz" { return (200, health) }
        let body = try! JSONDecoder().decode([String: String].self, from: request.httpBody!)
        let session = request.value(forHTTPHeaderField: "X-Firebase-AppCheck")
        if route == "test/session" {
            check("no other header", session, nil)
            check("platform", body, ["platform": "ios"])
            sessions.append("session-\(count("session"))")
            return (200, #"{"testSession":"\#(sessions.last!)","testPhone":"+998000000001"}"#)
        }
        guard let session, sessions.contains(session) else { return (401, #"{"error":"TEST_SESSION_REQUIRED"}"#) }
        switch route {
        case "providers": return (200, #"{"providers":["google","apple","facebook","telegram","instagram","whatsapp"]}"#)
        case "start": return start(body)
        case "finish": return finish(body, session)
        default:
            let token = request.value(forHTTPHeaderField: "Authorization")!.replacingOccurrences(of: "Bearer ", with: "")
            guard tokens.contains(token) else { return (401, #"{"error":"SESSION_REQUIRED"}"#) }
            if route == "logout" { tokens.remove(token) }
            return (200, "{}")
        }
    }

    private func start(_ body: [String: String]) -> (Int, String) {
        let provider = body["provider"]!
        let id = "id-\(count("start"))"
        let proof: [String: String]
        switch provider {
        case "whatsapp":
            guard body["phone"] == "+998000000001" else { return (400, #"{"error":"USE_TEST_NUMBER_ONLY"}"#) }
            proof = ["code": "123456"]
        case "instagram": proof = ["code": "c-\(id)", "state": "s-\(id)"]
        default: proof = ["idToken": "t-\(id)"]
        }
        proofs[id] = (provider, proof)
        let text = String(decoding: try! JSONEncoder().encode(proof), as: UTF8.self)
        return (200, #"{"challengeId":"\#(id)","challengeSecret":"x","nonce":"n","expiresIn":300,"testProof":\#(text)}"#)
    }

    private func finish(_ body: [String: String], _ session: String) -> (Int, String) {
        guard let (provider, proof) = proofs.removeValue(forKey: body["challengeId"]!) else {
            return (401, #"{"error":"CHALLENGE_INVALID"}"#)
        }
        guard body["challengeSecret"] == "x", body.filter({ !$0.key.hasPrefix("challenge") }) == proof else {
            return (401, #"{"error":"TEST_PROOF_REQUIRED"}"#)
        }
        let token = "access-\(asked.count)"
        tokens.insert(token)
        let profile = "\(session)-\(provider)"
        let isNew = profiles.insert(profile).inserted
        return (200, #"{"created":\#(isNew),"profileId":"\#(profile)","accessToken":"\#(token)","expiresIn":900,"hiveLinked":false}"#)
    }
}

private final class MemoryTestSessionStore: TestSessionStore {
    var kept: TestSession?
    func load() -> TestSession? { kept }
    func save(_ session: TestSession) { kept = session }
}

@MainActor
private final class Phone {
    let server = TestServer()
    var now = Date(timeIntervalSince1970: 1_000_000)
    var log: [String] = []
    private let store = MemoryTestSessionStore()
    private(set) var mode: TestMode!
    private(set) var account: SignupAccount!

    init() { restart() }

    func restart() {
        let address = SignupAddress("https://uz.geogo.io/v1/client/signup/", isTest: true)!
        let send: SignupApi.Send = { @MainActor in try await self.server.send($0) }
        let mode = TestMode(address: address, send: send, store: store, now: { self.now }, log: { self.log.append($0) })
        let api = SignupApi(address: address, appCheck: { try await mode.token(renewed: $0) }, send: send, log: { self.log.append($0) })
        self.mode = mode
        account = SignupAccount(
            api: api, testMode: mode, store: MemoryProfileStore(), now: { self.now }, uptime: { self.now.timeIntervalSince1970 }
        )
    }

    func signIn(_ method: SignupMethod) async throws -> SignupProfile {
        let challenge = try await account.begin(method)
        guard let proof = mode.proof(for: challenge.invitation) else { throw SignupFailure(problem: .unavailable, code: "NO_TEST_PROOF") }
        return try await account.finish(challenge, proof)
    }
}

@MainActor
func testModeTests() async {
    func test(_ name: String, _ body: (Phone) async throws -> Void) async {
        do { try await body(Phone()) } catch { check("\(name) threw \(error)", false, true) }
    }

    await test("all six ways") { p in
        check("offer", try await p.account.offer().methods, Set(SignupMethod.allCases))
        for method in SignupMethod.allCases where method != .whatsapp {
            let first = try await p.signIn(method)
            let second = try await p.signIn(method)
            check("\(method) is new", [first.isNew, second.isNew], [true, false])
            check("\(method) is the same", second.id, first.id)
        }
        let challenge = try await p.account.begin(.whatsapp, phone: p.mode.phone)
        check("code", p.mode.code(challenge.invitation), "123456")
        check("WhatsApp is new", try await p.account.finish(challenge, .code("123456")).isNew, true)
        check("one session for all", p.server.count("session"), 1)
        check("one check of the server", p.server.count("healthz"), 1)
    }
    await test("two requests at once") { p in
        async let first = p.account.offer()
        async let second = p.account.offer()
        _ = try await (first, second)
        check("one session", p.server.count("session"), 1)
    }
    await test("not the test server") { p in
        for (part, other) in [
            ("sandbox", "live"), (#""production":false"#, #""production":true"#), (#""realProviders":false"#, #""realProviders":true"#),
            (#""ready":true"#, #""ready":false"#),
        ] {
            let good = p.server.health
            p.server.health = good.replacingOccurrences(of: part, with: other)
            check(other, await errorName { _ = try await p.account.offer() }, "NOT_A_TEST_SERVER")
            p.server.health = good
        }
        check("nothing else asked", p.server.asked.count, p.server.count("healthz"))
    }
    await test("other phone number") { p in
        _ = try await p.account.offer()
        check("refused", await errorName { _ = try await p.account.begin(.whatsapp, phone: "998001234567") }, "USE_TEST_NUMBER_ONLY")
        check("not sent", p.server.count("start"), 0)
    }
    await test("session") { p in
        _ = try await p.account.offer()
        p.restart()
        _ = try await p.account.offer()
        check("outlives the app", p.server.count("session"), 1)
        p.now += 3600
        _ = try await p.account.offer()
        check("not its hour", p.server.count("session"), 2)
        p.server.sessions = []
        _ = try await p.account.offer()
        check("replaced when the server forgot it", p.server.count("session"), 3)
    }
    await test("logout") { p in
        _ = try await p.signIn(.google)
        try await p.account.check()
        await p.account.logout()
        check("over", p.server.tokens, [])
        check("no profile", p.account.profile, nil)
    }
    await test("wrong proof") { p in
        let challenge = try await p.account.begin(.apple)
        check("wrong", await refused { try await p.account.finish(challenge, .idToken("wrong")) }, .startAgain)
        check("again", try await p.signIn(.apple).isNew, true)
    }
    await test("log") { p in
        _ = try await p.signIn(.google)
        let lines = p.log.joined(separator: ", ")
        check("created", lines.contains("created=true"), true)
        for secret in ["session-1,", "t-id", "access-", "998000"] { check("log has \(secret)", lines.contains(secret), false) }
    }
}
