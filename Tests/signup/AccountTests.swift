import Foundation

/// A fresh server, phone and account for each test.
@MainActor
private final class Stand {
    let server = FakeSignupServer()
    let store = MemoryProfileStore()
    var log: [String] = []
    var renewals = 0
    private var appCheckToken = "app-check-1"
    lazy var account = newAccount()

    func newAccount() -> SignupAccount {
        let api = SignupApi(
            address: SignupAddress("https://signup.example")!,
            appCheck: { @MainActor renewed in
                if renewed {
                    self.renewals += 1
                    self.appCheckToken = self.server.goodAppCheck
                }
                return self.appCheckToken
            },
            send: { @MainActor in try await self.server.send($0) },
            log: { self.log.append($0) }
        )
        return SignupAccount(
            api: api, store: store, now: { Date(timeIntervalSince1970: self.server.now) }, uptime: { self.server.now }
        )
    }

    @discardableResult
    func signIn() async throws -> SignupProfile { try await account.finish(try await account.begin(.google), .idToken("right")) }

    func count(_ asked: String) -> Int { server.asked.filter { $0 == asked }.count }
}

private let phone = "998001234567"

@MainActor
func accountTests() async {
    func test(_ name: String, _ body: (Stand) async throws -> Void) async {
        do { try await body(Stand()) } catch { check("\(name) threw \(error)", false, true) }
    }

    await test("offer") { s in
        check("offer", try await s.account.offer(), SignupOffer(methods: [.google, .whatsapp], canLinkPhone: true))
        s.server.next = [(503, #"{"error":"UNAVAILABLE"}"#), (200, "<html>")]
        check("offer refused", await refused { _ = try await s.account.offer() }, .unavailable)
        check("offer unreadable", await refused { _ = try await s.account.offer() }, .unavailable)
    }
    await test("offer after a cut connection") { s in
        s.server.isReachable = false
        var waits: [Duration] = []
        let offer = try await s.account.offerOnceConnected { wait in
            waits.append(wait)
            s.server.isReachable = waits.count == 6
        }
        check("came at last", offer.methods, [.google, .whatsapp])
        check("waits", waits, [1, 2, 4, 8, 10, 10].map { .seconds($0) })
        s.server.next = [(503, #"{"error":"UNAVAILABLE"}"#)]
        check("a refusal is final", await refused { _ = try await s.account.offerOnceConnected() }, .unavailable)
    }
    await test("new profile") { s in
        let profile = try await s.signIn()
        check("is new", profile.isNew, true)
        check("id", profile.id, "profile-google")
        check("ends", profile.expiresAt.timeIntervalSince1970, s.server.now + 900)
        check("kept", s.store.kept, profile)
        check("shown", s.account.profile, profile)
        check("after a restart", s.newAccount().profile, profile)
    }
    await test("repeat login") { s in
        let first = try await s.signIn()
        let second = try await s.signIn()
        check("not new", second.isNew, false)
        check("same profile", second.id, first.id)
        check("two attempts", s.count("start google"), 2)
    }
    await test("wrong code") { s in
        let challenge = try await s.account.begin(.whatsapp, phone: phone)
        check("wrong", await refused { try await s.account.finish(challenge, .code("000000")) }, .wrongCode)
        check("left", s.account.codesLeft(challenge), 4)
        check("corrected", try await s.account.finish(challenge, .code("right")).method, .whatsapp)
    }
    await test("five wrong codes") { s in
        let challenge = try await s.account.begin(.whatsapp, phone: phone)
        for _ in 1...4 { check("wrong", await refused { try await s.account.finish(challenge, .code("000000")) }, .wrongCode) }
        check("fifth", await refused { try await s.account.finish(challenge, .code("000000")) }, .startAgain)
        check("over", await refused { try await s.account.finish(challenge, .code("right")) }, .startAgain)
        check("nothing is sent for an attempt that is over", s.count("finish"), 5)
    }
    await test("refused token") { s in
        let challenge = try await s.account.begin(.google)
        check("refused", await refused { try await s.account.finish(challenge, .idToken("wrong")) }, .startAgain)
        check("over", await refused { try await s.account.finish(challenge, .idToken("right")) }, .startAgain)
        check("no profile", s.account.profile, nil)
    }
    await test("expired challenge") { s in
        let challenge = try await s.account.begin(.google)
        s.server.now += 300
        check("expired", await refused { try await s.account.finish(challenge, .idToken("right")) }, .startAgain)
        check("not sent", s.count("finish"), 0)
    }
    await test("used proof") { s in
        let challenge = try await s.account.begin(.google)
        s.server.next = [(409, #"{"error":"PROOF_REPLAY"}"#)]
        check("used", await refused { try await s.account.finish(challenge, .idToken("right")) }, .startAgain)
        try await s.signIn()
    }
    await test("rate limit") { s in
        s.server.next = [(429, #"{"error":"RATE_LIMIT"}"#)]
        check("too many", await refused { _ = try await s.account.begin(.google) }, .tooMany)
        check("quiet", await refused { _ = try await s.account.begin(.apple) }, .tooMany)
        check("asked once", s.server.asked, ["start google"])
        s.server.now += 60
        try await s.signIn()
    }
    await test("another code") { s in
        let first = try await s.account.begin(.whatsapp, phone: phone)
        check("wait", s.account.whatsAppWait(phone), 60)
        check("other number", s.account.whatsAppWait("998007654321"), 0)
        check("too early", await refused { _ = try await s.account.begin(.whatsapp, phone: phone) }, .tooMany)
        check("the first code is still good", s.account.codesLeft(first), 5)
        s.server.now += 60
        let second = try await s.account.begin(.whatsapp, phone: phone)
        check("the first is over", await refused { try await s.account.finish(first, .code("right")) }, .startAgain)
        try await s.account.finish(second, .code("right"))
    }
    await test("logout") { s in
        let token = try await s.signIn().token
        await s.account.logout()
        check("no profile", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
        check("told", s.server.asked.last, "logout")
        check("with its token", s.server.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
    }
    await test("logout without a connection") { s in
        try await s.signIn()
        s.server.isReachable = false
        await s.account.logout()
        check("no profile", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
    }
    await test("expired token") { s in
        try await s.signIn()
        try await s.account.check()
        check("stands", s.account.profile == nil, false)
        s.server.now += 900
        let asked = s.server.asked.count
        try await s.account.check()
        check("dropped", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
        check("the app knows it by itself", s.server.asked.count, asked)
    }
    await test("session ended by the server") { s in
        try await s.signIn()
        s.server.next = [(401, #"{"error":"SESSION_REQUIRED"}"#)]
        check("signed out", await refused { try await s.account.check() }, .signedOut)
        check("dropped", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
    }
    await test("old session") { s in
        s.store.kept = SignupProfile(
            id: "p", method: .google, token: "t", expiresAt: Date(timeIntervalSince1970: s.server.now), isNew: false, isPhoneLinked: false
        )
        check("not read", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
    }
    await test("lost connection") { s in
        let google = try await s.account.begin(.google)
        s.server.isReachable = false
        check("lost", await refused { try await s.account.finish(google, .idToken("right")) }, .noConnection)
        check("not repeated", s.count("finish"), 1)
        s.server.isReachable = true
        // The server may have seen the token, so a new sign-in is needed.
        check("over", await refused { try await s.account.finish(google, .idToken("right")) }, .startAgain)
    }
    await test("code after a lost connection") { s in
        let challenge = try await s.account.begin(.whatsapp, phone: phone)
        s.server.isReachable = false
        check("lost", await refused { try await s.account.finish(challenge, .code("right")) }, .noConnection)
        check("not counted", s.account.codesLeft(challenge), 5)
        s.server.isReachable = true
        try await s.account.finish(challenge, .code("right"))
    }
    await test("two attempts") { s in
        let first = try await s.account.begin(.google)
        let second = try await s.account.begin(.apple)
        check("the first is over", await refused { try await s.account.finish(first, .idToken("right")) }, .startAgain)
        check("the second counts", try await s.account.finish(second, .idToken("right")).method, .apple)
    }
    await test("two attempts at the same moment") { s in
        var second: SignupChallenge?
        s.server.meanwhile = { second = try? await s.account.begin(.apple) }
        check("the first is over", await refused { _ = try await s.account.begin(.google) }, .startAgain)
        check("the second counts", try await s.account.finish(second!, .idToken("right")).method, .apple)
    }
    await test("logout during the sign-in") { s in
        let challenge = try await s.account.begin(.google)
        s.server.meanwhile = { await s.account.logout() }
        check("the logout wins", await refused { try await s.account.finish(challenge, .idToken("right")) }, .startAgain)
        check("no profile", s.account.profile, nil)
        check("nothing kept", s.store.kept, nil)
    }
    await test("App Check") { s in
        s.server.goodAppCheck = "app-check-2"
        try await s.signIn()
        check("renewed once", s.renewals, 1)
        s.server.next = [(401, #"{"error":"INVALID_APP"}"#), (401, #"{"error":"INVALID_APP"}"#)]
        check("not trusted", await refused { _ = try await s.account.offer() }, .appNotTrusted)
        check("not again and again", s.renewals, 2)
    }
    await test("phone link") { s in
        try await s.signIn()
        var nonce = ""
        try await s.account.linkPhone { nonce = $0; return "right" }
        check("nonce", nonce, "nonce-id-2")
        check("linked", s.account.profile?.isPhoneLinked, true)
        check("kept", s.store.kept?.isPhoneLinked, true)
        s.server.next = [
            (200, #"{"challengeId":"i","challengeSecret":"s","nonce":"n","expiresIn":90}"#), (409, #"{"error":"LINK_CONFLICT"}"#),
        ]
        check("conflict", await refused { try await s.account.linkPhone { _ in "right" } }, .linkConflict)
        check("the profile stays", s.account.profile == nil, false)
    }
    await test("requests and log") { s in
        try await s.signIn()
        try await s.account.check()
        for request in s.server.requests {
            check("method", request.httpMethod, "POST")
            check("host", request.url?.host, "signup.example")
            check("App Check", request.value(forHTTPHeaderField: "X-Firebase-AppCheck"), "app-check-1")
            check("type", request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        }
        check("token", s.server.requests.map { $0.value(forHTTPHeaderField: "Authorization") }, [nil, nil, "Bearer token-1"])
        let challenge = try await s.account.begin(.whatsapp, phone: phone)
        check("wrong", await refused { try await s.account.finish(challenge, .code("123456")) }, .wrongCode)
        check("log", s.log, [
            "ios start google 200", "ios finish google 200", "ios me 200",
            "ios start whatsapp 200", "ios finish whatsapp 401 INVALID_PROOF",
        ])
    }
}
