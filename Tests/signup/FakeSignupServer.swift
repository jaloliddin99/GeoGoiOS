import Foundation

/// A signup server that behaves as the guide says, inside the test.
@MainActor
final class FakeSignupServer {
    var now: TimeInterval = 1_000_000
    var isReachable = true
    var goodAppCheck = "app-check-1"
    var offer = #"{"providers":["google","whatsapp"],"hiveLinkEnabled":true}"#
    /// The next answers, ahead of the usual ones.
    var next: [(Int, String)] = []
    /// What happens in the app while the server thinks, once.
    var meanwhile: (() async -> Void)?

    /// What was asked, as "route" or "route provider".
    private(set) var asked: [String] = []
    private(set) var requests: [URLRequest] = []

    private struct Challenge {
        let provider: String
        let secret: String
        let endsAt: TimeInterval
        var isUsed = false
        var wrong = 0
    }

    private var challenges: [String: Challenge] = [:]
    private var profiles: Set<String> = []
    private var sessions: [String: TimeInterval] = [:]

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        let route = request.url!.path.replacingOccurrences(of: "/v1/client/signup/", with: "")
        let body = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
        asked.append([route, body["provider"]].compactMap { $0 }.joined(separator: " "))
        if let meanwhile {
            self.meanwhile = nil
            await meanwhile()
        }
        guard isReachable else { throw URLError(.notConnectedToInternet) }
        let (http, text): (Int, String)
        if !next.isEmpty {
            (http, text) = next.removeFirst()
        } else if request.value(forHTTPHeaderField: "X-Firebase-AppCheck") != goodAppCheck {
            (http, text) = (401, error("INVALID_APP"))
        } else {
            let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
            (http, text) = handle(route, body, token ?? "")
        }
        return (Data(text.utf8), http)
    }

    private func handle(_ route: String, _ body: [String: String], _ token: String) -> (Int, String) {
        switch route {
        case "providers": return (200, offer)
        case "start": return open(body["provider"]!)
        case "finish": return finish(body)
        case "me", "logout", "hive/start", "hive/confirm":
            guard sessions[token, default: 0] > now else { return (401, error("SESSION_REQUIRED")) }
            switch route {
            case "logout": sessions[token] = nil
            case "hive/start": return open("hive")
            case "hive/confirm": if let refusal = use(body, "idToken") { return refusal }
            default: break
            }
            return (200, "{}")
        default: return (404, "<html>")
        }
    }

    private func open(_ provider: String) -> (Int, String) {
        let id = "id-\(challenges.count + 1)"
        let seconds = provider == "whatsapp" ? 180 : 300
        if provider == "whatsapp" {
            for (id, old) in challenges where old.provider == provider { challenges[id]?.isUsed = true }
        }
        challenges[id] = Challenge(provider: provider, secret: "secret-\(id)", endsAt: now + TimeInterval(seconds))
        return (200, """
        {"challengeId":"\(id)","challengeSecret":"secret-\(id)","nonce":"nonce-\(id)","expiresIn":\(seconds)}
        """)
    }

    private func finish(_ body: [String: String]) -> (Int, String) {
        let challenge = challenges[body["challengeId"]!]
        if let refusal = use(body, challenge?.provider == "whatsapp" ? "code" : "idToken") { return refusal }
        let provider = challenge!.provider
        let isNew = profiles.insert(provider).inserted
        let token = "token-\(sessions.count + 1)"
        sessions[token] = now + 900
        return (200, """
        {"created":\(isNew),"profileId":"profile-\(provider)","provider":"\(provider)","accessToken":"\(token)",
        "expiresIn":900,"hiveLinked":false,"orderLogin":"existing_hive"}
        """)
    }

    /// Nil when the proof in `field` is "right", which uses the challenge up.
    private func use(_ body: [String: String], _ field: String) -> (Int, String)? {
        let id = body["challengeId"]!
        guard let challenge = challenges[id], challenge.secret == body["challengeSecret"], challenge.endsAt > now,
              challenge.wrong < 5 else { return (401, error("CHALLENGE_INVALID")) }
        if challenge.isUsed { return (409, error("ALREADY_USED")) }
        guard body[field] == "right" else {
            challenges[id]?.wrong += 1
            return (401, error("INVALID_PROOF"))
        }
        challenges[id]?.isUsed = true
        return nil
    }

    private func error(_ name: String) -> String { #"{"error":"\#(name)"}"# }
}

final class MemoryProfileStore: ProfileStore {
    var kept: SignupProfile?

    func load() -> SignupProfile? { kept }
    func save(_ profile: SignupProfile) { kept = profile }
    func clear() { kept = nil }
}
