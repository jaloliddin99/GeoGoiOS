import Combine
import Foundation

/// Where the profile session is kept between starts of the app, apart from the phone session.
protocol ProfileStore {
    func load() -> SignupProfile?
    func save(_ profile: SignupProfile)
    func clear()
}

/// What the signup needs to know about a test server. No release build has one.
@MainActor
protocol SignupTestMode: AnyObject {
    /// The only number that may be sent there; nil until the server has given it.
    var phone: String? { get }

    /// The code that a real server would send by WhatsApp.
    func code(_ invitation: SignupChallenge.Invitation) -> String?

    func post(
        _ route: String, _ body: [String: String], _ token: String?, _ method: SignupMethod?, through api: SignupApi
    ) async throws -> SignupContract.Fields
}

/// The passenger's signup profile and the way to it: `begin`, then the provider's own page, then `finish`. There is one
/// attempt at a time: a new one replaces the one before it.
///
/// It says nothing about the phone login, which alone lets the passenger order.
@MainActor
final class SignupAccount: ObservableObject {
    static let maxWrongCodes = 5
    static let whatsAppWait: TimeInterval = 60
    private static let quiet: TimeInterval = 60

    private struct Attempt {
        let challenge: SignupChallenge
        let endsAt: TimeInterval
        var wrongCodes = 0
    }

    /// Nil without a profile session. `dropExpired` keeps it true to the clock.
    @Published private(set) var profile: SignupProfile?

    private let api: SignupApi
    private let testMode: SignupTestMode?
    private let store: ProfileStore
    /// The time of day, for the end of a session, which has to outlive a restart of the phone.
    private let now: () -> Date
    /// A clock that nobody can set, for the waits within one attempt.
    private let uptime: () -> TimeInterval

    private var attempt: Attempt?
    private var attemptsBegun = 0
    private var quietUntil: TimeInterval = 0
    private var whatsAppPhone: String?
    private var whatsAppAgainAt: TimeInterval = 0

    init(
        api: SignupApi, testMode: SignupTestMode? = nil, store: ProfileStore,
        now: @escaping () -> Date, uptime: @escaping () -> TimeInterval
    ) {
        self.api = api
        self.testMode = testMode
        self.store = store
        self.now = now
        self.uptime = uptime
        profile = store.load()
        dropExpired()
    }

    func offer() async throws -> SignupOffer {
        guard let offer = SignupContract.offer(try await ask("providers")) else { throw unreadable }
        return offer
    }

    /// The `offer`, asked for again for as long as there is no connection.
    func offerOnceConnected(
        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws -> SignupOffer {
        var pause = 1
        while true {
            do {
                return try await offer()
            } catch let failed as SignupFailure where failed.problem == .noConnection {
                try await wait(.seconds(pause))
                pause = min(pause * 2, 10)
            }
        }
    }

    /// Opens an attempt. `phone`, digits with the country code, is where WhatsApp sends the code.
    func begin(_ method: SignupMethod, phone: String? = nil) async throws -> SignupChallenge {
        if uptime() < quietUntil || (method == .whatsapp && whatsAppWait(phone) > 0) {
            throw SignupFailure(problem: .tooMany, code: "WAITING")
        }
        // The last code from WhatsApp stays good until the next one is on its way.
        if method != .whatsapp { attempt = nil }
        attemptsBegun += 1
        let number = attemptsBegun
        let answer = try await quietly {
            try await self.ask("start", SignupContract.startBody(method, phone: phone), method: method)
        }
        guard let challenge = SignupContract.challenge(method, answer) else { throw unreadable }
        if method == .whatsapp {
            whatsAppPhone = phone
            whatsAppAgainAt = uptime() + Self.whatsAppWait
        }
        guard number == attemptsBegun else { throw replaced }
        attempt = Attempt(challenge: challenge, endsAt: uptime() + challenge.lifetime)
        return challenge
    }

    /// How long until another code can be sent to `phone`; 0 when it can be now.
    func whatsAppWait(_ phone: String?) -> TimeInterval {
        phone == whatsAppPhone ? max(0, whatsAppAgainAt - uptime()) : 0
    }

    /// How often the code of `challenge` can still be typed.
    func codesLeft(_ challenge: SignupChallenge) -> Int {
        guard let attempt, attempt.challenge === challenge else { return 0 }
        return Self.maxWrongCodes - attempt.wrongCodes
    }

    /// Shows the server the `proof` for `challenge` and signs in to the profile it answers with.
    @discardableResult
    func finish(_ challenge: SignupChallenge, _ proof: SignupProof) async throws -> SignupProfile {
        guard let attempt, attempt.challenge === challenge, let method = challenge.method else { throw replaced }
        guard uptime() < attempt.endsAt else {
            self.attempt = nil
            throw SignupFailure(problem: .startAgain, code: "EXPIRED")
        }
        let answer: SignupContract.Fields
        do {
            answer = try await quietly {
                try await self.ask("finish", SignupContract.finishBody(challenge, proof), method: method)
            }
        } catch let failed as SignupFailure {
            throw afterRefusal(challenge, method, failed)
        }
        guard self.attempt?.challenge === challenge else { throw replaced }
        self.attempt = nil
        guard let profile = SignupContract.profile(method, answer, now: now()) else { throw unreadable }
        keep(profile)
        return profile
    }

    /// Whether the attempt goes on after `failed`: only a code can be typed or sent again.
    private func afterRefusal(_ challenge: SignupChallenge, _ method: SignupMethod, _ failed: SignupFailure) -> SignupFailure {
        let isCurrent = attempt?.challenge === challenge
        if method == .whatsapp {
            if failed.problem == .wrongCode, isCurrent {
                attempt?.wrongCodes += 1
                if codesLeft(challenge) > 0 { return failed }
            }
            // The code may have arrived all the same; the server then says that it is used.
            if failed.problem == .noConnection || failed.problem == .tooMany { return failed }
        }
        if isCurrent { attempt = nil }
        guard failed.problem == .wrongCode else { return failed }
        return SignupFailure(problem: .startAgain, code: failed.code, http: failed.http)
    }

    /// Asks the server whether the session still stands, and ends it here when it does not.
    func check() async throws {
        dropExpired()
        guard let profile else { return }
        try await withSession(profile) { _ = try await self.ask("me", token: profile.token) }
    }

    /// Ends the session here at once, whatever the server says to it.
    func logout() async {
        attempt = nil
        attemptsBegun += 1
        guard let profile else { return }
        keep(nil)
        // Without an answer it ends by itself within minutes.
        _ = try? await ask("logout", token: profile.token)
    }

    /// Links the profile with the phone account, after the passenger has clearly agreed and only if the offer allows it.
    /// `documentFor` gets a nonce and returns the document that the phone system signs for it. Orders still need the phone
    /// login.
    func linkPhone(documentFor: @escaping (_ nonce: String) async throws -> String) async throws {
        dropExpired()
        guard let profile else { throw SignupFailure(problem: .signedOut, code: "SIGNED_OUT") }
        try await withSession(profile) {
            let answer = try await self.quietly { try await self.ask("hive/start", token: profile.token) }
            guard let challenge = SignupContract.challenge(nil, answer) else { throw self.unreadable }
            let document = try await documentFor(challenge.invitation.nonce)
            _ = try await self.quietly {
                try await self.ask(
                    "hive/confirm", SignupContract.finishBody(challenge, .idToken(document)), token: profile.token
                )
            }
        }
        guard self.profile == profile else { return }
        var linked = profile
        linked.isPhoneLinked = true
        keep(linked)
    }

    /// Ends a session whose time is over.
    func dropExpired() {
        if let profile, now() >= profile.expiresAt { keep(nil) }
    }

    private func withSession(_ profile: SignupProfile, _ request: () async throws -> Void) async throws {
        do {
            try await request()
        } catch let failed as SignupFailure {
            if failed.problem == .signedOut, self.profile == profile { keep(nil) }
            throw failed
        }
    }

    /// After "too many" the app asks for nothing for a while, however often a button is tapped.
    private func quietly(_ request: () async throws -> SignupContract.Fields) async throws -> SignupContract.Fields {
        do {
            return try await request()
        } catch let failed as SignupFailure {
            if failed.problem == .tooMany { quietUntil = uptime() + Self.quiet }
            throw failed
        }
    }

    private func ask(
        _ route: String, _ body: [String: String] = [:], token: String? = nil, method: SignupMethod? = nil
    ) async throws -> SignupContract.Fields {
        if let testMode { return try await testMode.post(route, body, token, method, through: api) }
        return try await api.post(route, body, token: token, method: method)
    }

    private func keep(_ profile: SignupProfile?) {
        if let profile { store.save(profile) } else { store.clear() }
        self.profile = profile
    }

    private var replaced: SignupFailure { SignupFailure(problem: .startAgain, code: "REPLACED") }
    private var unreadable: SignupFailure { SignupFailure(problem: .unavailable, code: "UNREADABLE_ANSWER") }
}
