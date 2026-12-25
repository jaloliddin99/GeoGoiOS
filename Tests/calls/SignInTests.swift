import Foundation

private func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
    precondition(condition, "SignInTests line \(line) \(message)")
}

private func reply(_ status: Int, _ body: String) -> VoipReply {
    VoipReply(status: status, body: Data(body.utf8))
}

private let healthy = #"{"voip":true,"sip":true,"pairing":false}"#
private let ticketed = reply(200, #"{"appId":"geogo-client","loginToken":"ticket","expiresAt":"2026-12-23T18:00:00Z"}"#)
private let loggedIn = reply(200, #"{"appId":"geogo-client","loginToken":"token","expiresAt":"2026-12-23T18:00:00Z"}"#)
private let passed = reply(200, #"{"bootstrapBearer":"pass","expiresIn":120}"#)
private let peerMissing = reply(409, #"{"error":{"code":"PEER_LOGIN_REQUIRED"}}"#)
private let loginRequired = reply(401, #"{"error":{"code":"LOGIN_REQUIRED"}}"#)

private let sessionMs: Int64 = 900_000
private let startMs: Int64 = 1_800_000_000_000

/// A clock that jumps over every pause and stops the code under test at `limit`.
@MainActor
private final class JumpClock {
    private(set) var now: Int64 = 0
    var limit: Int64 = 3_600_000
    /// Run once, when their time has come.
    var events: [(at: Int64, run: () -> Void)] = []

    var clock: VoipClock {
        VoipClock(elapsedMs: { self.now }, wallMs: { startMs + self.now }, sleep: { milliseconds in
            guard self.now < self.limit else { throw CancellationError() }
            self.now += milliseconds
            let due = self.events.filter { $0.at <= self.now }
            self.events.removeAll { $0.at <= self.now }
            due.forEach { $0.run() }
            await Task.yield()
        })
    }
}

/// Both servers. Everything succeeds, unless `answers` has something else for that step; an answer that
/// is nil stands for none at all.
@MainActor
private final class FakeServers: VoipHttp {
    static let ticket = "uz.test bootstrap"
    static let login = "r6.test test-login"
    static let access = "r6.test access"

    let time: JumpClock
    var health = healthy
    /// By step, in turn; the last one for good.
    var answers: [String: [VoipReply?]] = [:]
    private(set) var requests: [URLRequest] = []

    init(_ time: JumpClock) { self.time = time }

    func send(_ request: URLRequest) async throws -> VoipReply {
        let step = Self.step(request)
        if step == "r6.test healthz" { return reply(200, health) }
        requests.append(request)
        guard let answer = next(step) else { throw URLError(.timedOut) }
        return answer
    }

    private func next(_ step: String) -> VoipReply? {
        if var left = answers[step], let first = left.first {
            if left.count > 1 { left.removeFirst() }
            answers[step] = left
            return first
        }
        switch step {
        case Self.ticket: return ticketed
        case Self.login: return loggedIn
        default: return passed
        }
    }

    private static func step(_ request: URLRequest) -> String {
        "\(request.url?.host ?? "") \(request.url?.lastPathComponent ?? "")"
    }

    /// Each step with the bearer it was sent with.
    var log: [String] {
        requests.map { "\(Self.step($0)) \($0.value(forHTTPHeaderField: "Authorization") ?? "none")" }
    }

    func count(_ step: String) -> Int { requests.filter { Self.step($0) == step }.count }

    func fields(_ index: Int) -> [String: String] {
        requests[index].httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
}

@MainActor
private final class FakeAccount: PilotAccount {
    let time: JumpClock
    var endsAt: Int64 = 0
    var limit = Int64.max
    var mayExtend = true
    var isInCall = false
    private(set) var done: [String] = []

    init(_ time: JumpClock) { self.time = time }

    var sessionLeftMs: Int64 { max(endsAt - time.now, 0) }

    func signIn(pass: String) async -> Bool {
        done.append("signIn")
        endsAt = time.now + sessionMs
        return true
    }

    func extend(pass: String) async -> Bool {
        done.append("extend")
        if mayExtend { endsAt = min(time.now + sessionMs, limit) }
        return mayExtend
    }
}

@MainActor
private final class World {
    let time = JumpClock()
    lazy var servers = FakeServers(time)
    lazy var account = FakeAccount(time)
    var isLoggedIn = true
    lazy var login = makeLogin()
    lazy var pilot = makePilot()

    func makeLogin() -> PilotLogin {
        let tickets = PilotTickets(
            server: PilotServer(base: "https://uz.test", http: servers), deviceId: "device",
            signature: { self.isLoggedIn ? ["Authentication": "signed \($0)"] : nil }
        )
        return PilotLogin(
            server: PilotServer(base: "https://r6.test", http: servers), ticket: { try await tickets.ticket(orderId: $0) }, deviceId: "device",
            clock: time.clock
        )
    }

    func makePilot() -> PilotSignIn {
        PilotSignIn(login: login, account: account, clock: time.clock, order: { nil })
    }

    /// One login: the pass or the failure, and how often it waited for the driver's app.
    func logIn() async -> (pass: String?, failure: PilotLogin.Failure?, waits: Int) {
        var waits = 0
        do {
            return (try await login.run(orderId: 700) { waits += 1 }, nil, waits)
        } catch {
            return (nil, error as? PilotLogin.Failure, waits)
        }
    }

    /// Runs one order until `limit`.
    func run(until limit: Int64) async {
        time.limit = limit
        await pilot.keepSignedIn(orderId: 700)
    }
}

@main
private enum SignInTests {
    @MainActor
    static func main() async {
        await testEachSecretGoesOnlyWhereItBelongs()
        await testNothingIsSentToAClosedServer()
        await testRefusalsAndTheMissingPeer()
        await testTheSessionIsExtendedAndThenReplaced()
        await testAFailedExtensionIsTriedThreeTimes()
        await testARestartSignsInAgainAtOnce()
        await testARefusalStopsEverythingUntilATap()
        await testATapOnCallSignsInAgainAfterARefusal()
        await testATapOnCallDoesNotWaitForEver()
        await testATapOnCallWaitsForTheDriversApp()
        await testAnOrderTheServerDoesNotKnowYetIsAskedAboutAgain()
        await testAClosedServerIsUsedAsSoonAsItOpens()
        await testWithoutALoginItIsTriedAgain()
        print("Calls, signing in: passed")
    }

    // MARK: One login

    @MainActor
    private static func testEachSecretGoesOnlyWhereItBelongs() async {
        let world = World()
        world.servers.answers[FakeServers.access] = [peerMissing, passed]
        let result = await world.logIn()
        expect(result.pass == "pass" && result.waits == 1 && world.time.now == 2_000)
        expect(world.servers.requests.map { $0.url?.absoluteString } == [
            "https://uz.test/client/mobile/voip/bootstrap", "https://r6.test/v1/voip/app/test-login",
            "https://r6.test/v1/voip/app/access", "https://r6.test/v1/voip/app/access"
        ])
        expect(world.servers.log == [
            "uz.test bootstrap none", "r6.test test-login Bearer ticket",
            "r6.test access Bearer token", "r6.test access Bearer token"
        ])
        // The passenger's own login goes to the app's own server and nowhere else.
        expect(world.servers.requests.map { $0.value(forHTTPHeaderField: "Authentication") } == ["signed 700", nil, nil, nil])
        expect(world.servers.fields(0) == ["deviceId": "device", "orderId": "700"])
        expect(world.servers.fields(1) == ["appId": "geogo-client", "deviceId": "device"])
        expect(world.servers.fields(2) == ["deviceId": "device", "orderId": "700"])
    }

    @MainActor
    private static func testNothingIsSentToAClosedServer() async {
        for health in [
            #"{"voip":true,"sip":true,"pairing":true}"#, #"{"voip":true,"sip":false,"pairing":false}"#, "<html>"
        ] {
            let world = World()
            world.servers.health = health
            let result = await world.logIn()
            expect(result.failure?.status == 200 && result.failure?.code == PilotLogin.closed)
            expect(world.servers.requests.isEmpty)
        }
    }

    @MainActor
    private static func testRefusalsAndTheMissingPeer() async {
        let refusals: [(step: String, answer: VoipReply?, code: String?, requests: Int)] = [
            (FakeServers.ticket, reply(403, #"{"error":{"code":"ORDER_DENIED"}}"#), "ORDER_DENIED", 1),
            (FakeServers.login, reply(503, #"{"code":"WINDOW_CLOSED"}"#), "WINDOW_CLOSED", 2),
            (FakeServers.login, reply(200, #"{"loginToken":"two words"}"#), nil, 2),
            (FakeServers.access, loginRequired, "LOGIN_REQUIRED", 3),
            (FakeServers.access, nil, nil, 3)
        ]
        for refusal in refusals {
            let world = World()
            world.servers.answers[refusal.step] = [refusal.answer]
            let result = await world.logIn()
            expect(result.failure == PilotLogin.Failure(
                status: refusal.answer?.status, code: refusal.code, place: refusal.step
            ), refusal.step)
            expect(world.servers.requests.count == refusal.requests, refusal.step)
        }

        let alone = World()
        alone.servers.answers[FakeServers.access] = [peerMissing]
        let result = await alone.logIn()
        expect(result.failure == PilotLogin.Failure(status: 409, code: PilotLogin.peerMissing))
        expect(alone.time.now == 600_000)
    }

    // MARK: One order

    @MainActor
    private static func testTheSessionIsExtendedAndThenReplaced() async {
        let world = World()
        world.account.limit = sessionMs + 60_000
        world.time.events = [
            (at: 600_000, run: { expect(world.account.done == ["signIn"]) }),
            (at: 730_000, run: {
                expect(world.account.done == ["signIn", "extend"])
                world.account.isInCall = true
            }),
            (at: 1_200_000, run: {
                expect(world.account.done.count == 2, "no new session during a call")
                world.account.isInCall = false
            })
        ]
        await world.run(until: 1_210_000)
        expect(world.account.done == ["signIn", "extend", "signIn"])
        expect(world.servers.count(FakeServers.login) == 3)
    }

    @MainActor
    private static func testAFailedExtensionIsTriedThreeTimes() async {
        let world = World()
        world.account.mayExtend = false
        world.time.events = [
            (at: 725_000, run: { expect(world.account.done == ["signIn", "extend"]) }),
            (at: 890_000, run: { expect(world.account.done == ["signIn", "extend", "extend", "extend"]) })
        ]
        await world.run(until: 910_000)
        expect(world.account.done == ["signIn", "extend", "extend", "extend", "signIn"])
    }

    @MainActor
    private static func testARestartSignsInAgainAtOnce() async {
        let world = World()
        await world.run(until: 60_000)
        world.account = FakeAccount(world.time)
        world.login = world.makeLogin()
        world.pilot = world.makePilot()
        await world.run(until: 61_000)
        expect(world.account.done == ["signIn"])
    }

    @MainActor
    private static func testARefusalStopsEverythingUntilATap() async {
        let world = World()
        let closed = reply(503, #"{"code":"WINDOW_CLOSED"}"#)
        world.time.events = [
            (at: 60_000, run: { world.servers.answers[FakeServers.login] = [closed] }),
            (at: 1_000_000, run: { world.servers.answers = [:] }),
            (at: 1_500_000, run: {
                expect(world.account.done == ["signIn"])
                expect(world.pilot.state == .failed(PilotLogin.Failure(
                    status: 503, code: "WINDOW_CLOSED", place: FakeServers.login
                )))
                world.pilot.signInNow()
            })
        ]
        await world.run(until: 1_510_000)
        expect(world.account.done == ["signIn", "signIn"])
    }

    @MainActor
    private static func testATapOnCallSignsInAgainAfterARefusal() async {
        let world = World()
        world.servers.answers[FakeServers.login] = [reply(503, #"{"code":"WINDOW_CLOSED"}"#), loggedIn]
        world.time.events = [(at: 60_000, run: {
            expect(world.account.done.isEmpty)
            Task { @MainActor in
                await world.pilot.signInForCall()
                expect(world.account.done == ["signIn"] && world.account.sessionLeftMs > 0)
                expect(world.time.now < 80_000)
            }
        })]
        await world.run(until: 200_000)
        expect(world.account.done == ["signIn"], "the tap is used up")
    }

    @MainActor
    private static func testATapOnCallDoesNotWaitForEver() async {
        let world = World()
        await world.pilot.signInForCall()
        expect(world.time.now == 40_000)
    }

    @MainActor
    private static func testATapOnCallWaitsForTheDriversApp() async {
        let world = World()
        world.servers.answers[FakeServers.access] = [peerMissing]
        var isOver = false
        world.time.events = [
            (at: 2_000, run: {
                expect(world.pilot.state == .waitingForPeer)
                Task { @MainActor in
                    await world.pilot.signInForCall()
                    isOver = true
                    expect(world.account.sessionLeftMs > 0)
                }
            }),
            (at: 20_000, run: {
                expect(!isOver)
                world.servers.answers = [:]
            })
        ]
        await world.run(until: 60_000)
        expect(isOver && world.account.done == ["signIn"])
    }

    @MainActor
    private static func testAnOrderTheServerDoesNotKnowYetIsAskedAboutAgain() async {
        let denied = reply(403, #"{"error":{"code":"ORDER_DENIED"}}"#)
        let late = World()
        late.servers.answers[FakeServers.ticket] = [denied, denied, denied, ticketed]
        await late.run(until: 12_000)
        expect(late.account.done == ["signIn"])

        let never = World()
        never.servers.answers[FakeServers.ticket] = [denied]
        await never.run(until: 600_000)
        expect(never.account.done.isEmpty && never.servers.count(FakeServers.ticket) == 7)
        expect(never.pilot.state.isSettled)
    }

    @MainActor
    private static func testAClosedServerIsUsedAsSoonAsItOpens() async {
        let world = World()
        world.servers.health = "<html>"
        world.time.events = [(at: 60_000, run: {
            expect(world.servers.requests.isEmpty)
            world.servers.health = healthy
        })]
        await world.run(until: 75_000)
        expect(world.account.done == ["signIn"])
    }

    @MainActor
    private static func testWithoutALoginItIsTriedAgain() async {
        let world = World()
        world.isLoggedIn = false
        world.time.events = [
            (at: 25_000, run: {
                expect(world.pilot.state == .failed(PilotLogin.Failure(
                    code: "NOT_LOGGED_IN", place: "ticket"
                ), willRetry: true))
                expect(world.servers.requests.isEmpty)
                world.isLoggedIn = true
            })
        ]
        await world.run(until: 40_000)
        expect(world.account.done == ["signIn"])
    }
}
