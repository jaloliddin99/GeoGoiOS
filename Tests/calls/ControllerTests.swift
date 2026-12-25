import Combine
import Foundation

private func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
    precondition(condition, "ControllerTests line \(line): \(message)")
}

/// Calls without a server or a SIP client: the test says what happens to them.
@MainActor
private final class FakeCalls: VoipCalling {
    let call = CurrentValueSubject<SipCall, Never>(.idle)
    /// What `callDriver` comes back with; nil keeps it waiting.
    var result: CallStart? = .ready(callId: "out")
    var isClosedByServer = true
    private(set) var started: [Int64] = []
    private(set) var isMuted = false

    func callDriver(orderId: Int64) async -> CallStart {
        started.append(orderId)
        while result == nil, !Task.isCancelled { await Task.yield() }
        guard let result else { return .refused(.failed) }
        if case .ready(let callId) = result { call.send(.dialing(callId: callId)) }
        return result
    }

    func hangUp() {
        if let id = call.value.activeCallId { call.send(.ended(callId: id, reason: .localHangup)) }
    }

    func answer() {
        if case .incoming(let id) = call.value { call.send(.answering(callId: id)) }
    }

    func setMuted(_ muted: Bool) { isMuted = muted }
    func setSpeaker(_ on: Bool) {}
    func isOver(_ callId: String) async -> Bool { isClosedByServer }
}

@main @MainActor
private enum ControllerTests {
    static var microphone = MicrophoneAccess.Status.granted
    static var answerToMicrophone = true
    static var openedSettings = 0
    static var dialled = 0

    static func make() -> (CallController, FakeCalls) {
        (microphone, answerToMicrophone, openedSettings, dialled) = (.granted, true, 0, 0)
        let calls = FakeCalls()
        let access = MicrophoneAccess(status: { microphone }, request: {
            microphone = answerToMicrophone ? .granted : .denied
            return answerToMicrophone
        }, openSettings: { openedSettings += 1 })
        return (CallController(calls: calls, microphone: access, driver: { DriverToCall(name: "Driver") }), calls)
    }

    static func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }

    static func main() async {
        await answered()
        await notAnswered()
        await hungUpEarly()
        await refused()
        await microphoneRules()
        await incoming()
        cues()
        expect(formatCallDuration(42) == "00:42" && formatCallDuration(3_723) == "1:02:03" && formatCallDuration(-5) == "00:00")
        print("Calls, screen: passed")
    }

    static func answered() async {
        let (controller, calls) = make()
        controller.open(orderId: 7, byPhone: {})
        expect(controller.state.phase == .connecting && controller.isScreenVisible && controller.state.driver.name == "Driver")
        controller.toggleMute()
        await settle()
        expect(calls.isMuted, "muting before there is a call must reach it")
        calls.call.send(.ringing(callId: "out"))
        expect(controller.state.phase == .ringing)
        let now = ProcessInfo.processInfo.systemUptime
        calls.call.send(.connected(callId: "out", connectedAt: now))
        expect(controller.state.phase == .connected(since: now))
        controller.minimize()
        controller.open(orderId: 7, byPhone: {})
        expect(controller.isScreenVisible && calls.started == [7], "the running call comes back")
        controller.hangUp()
        expect(controller.state.phase == .ended(.finished, duration: 0) && !calls.call.value.isActive)
        controller.close()
        expect(controller.state == CallUiState() && !controller.isScreenVisible)
    }

    static func notAnswered() async {
        for (reason, outcome) in [(SipEndReason.noAnswer, CallOutcome.noAnswer), (.busy, .busy), (.failed, .network), (.remoteHangup, .finished)] {
            let (controller, calls) = make()
            calls.isClosedByServer = false
            controller.open(orderId: 7, byPhone: {})
            await settle()
            calls.call.send(.ended(callId: "out", reason: reason))
            await settle()
            expect(controller.state.phase == .ended(outcome, duration: nil))
            expect(!controller.state.isSettled, "nothing new while the server has not closed the call")
            expect(calls.started.count == 1, "never called again by itself")
            calls.isClosedByServer = true
            controller.callAgain()
            await settle()
            expect(calls.started.count == 2)
            calls.call.send(.ended(callId: "out", reason: reason))
            await settle()
            expect(controller.state.isSettled)
        }
    }

    static func hungUpEarly() async {
        let (controller, calls) = make()
        calls.result = nil
        controller.open(orderId: 7, byPhone: {})
        await settle()
        controller.hangUp()
        calls.result = .ready(callId: "out")
        await settle()
        expect(controller.state.phase == .ended(.finished, duration: nil) && !calls.call.value.isActive)
    }

    static func refused() async {
        let expected: [(CallRefusal, CallOutcome)] = [
            (.unavailable, .usePhone), (.notAllowed, .notAllowed), (.network, .network), (.peerUnavailable, .unreachable),
            (.callInProgress, .previousCall), (.tryLater, .tryLater), (.notConnected, .tryLater), (.failed, .tryLater)
        ]
        for (refusal, outcome) in expected {
            let (controller, calls) = make()
            calls.result = .refused(refusal)
            controller.open(orderId: 7, byPhone: { dialled += 1 })
            await settle()
            expect(controller.state.phase == .ended(outcome, duration: nil) && dialled == 0)
            expect(controller.state.canCallByPhone == (refusal != .notAllowed), "the phone is no way around a refusal")
            controller.callByPhone()
            expect(dialled == 1 && !controller.isScreenVisible && controller.state.phase == .idle)
        }
    }

    static func microphoneRules() async {
        let (controller, calls) = make()
        microphone = .notAsked
        answerToMicrophone = false
        controller.open(orderId: 7, byPhone: nil)
        await settle()
        expect(controller.state.phase == .microphoneNeeded && calls.started.isEmpty)
        controller.allowMicrophone()
        controller.startIfMicrophoneAllowed()
        expect(openedSettings == 1 && calls.started.isEmpty)
        microphone = .granted
        controller.startIfMicrophoneAllowed()
        await settle()
        expect(calls.started == [7])
    }

    static func incoming() async {
        let (controller, calls) = make()
        calls.call.send(.offered(callId: "in-1"))
        expect(controller.state.phase == .idle, "silent until the server has confirmed it")
        calls.call.send(.incoming(callId: "in-1"))
        expect(controller.state.phase == .incoming && controller.isScreenVisible)
        controller.answer()
        expect(controller.state.phase == .connecting)
        controller.hangUp()

        // Declined here, and given up over there.
        calls.call.send(.incoming(callId: "in-2"))
        controller.hangUp()
        expect(controller.state.phase == .ended(.finished, duration: nil) && !calls.call.value.isActive)
        calls.call.send(.incoming(callId: "in-3"))
        calls.call.send(.ended(callId: "in-3", reason: .noAnswer))
        expect(controller.state.phase == .ended(.finished, duration: nil))

        // Without the microphone it goes on ringing.
        microphone = .denied
        calls.call.send(.incoming(callId: "in-4"))
        controller.answer()
        expect(openedSettings == 1 && controller.state.phase == .incoming)
        controller.hangUp()

        // The driver's call takes the place of our own start.
        microphone = .granted
        calls.result = nil
        controller.open(orderId: 7, byPhone: {})
        await settle()
        calls.call.send(.incoming(callId: "in-5"))
        await settle()
        expect(controller.state.phase == .incoming && calls.call.value == .incoming(callId: "in-5"))
    }

    static func cues() {
        func cues(_ phases: CallPhase...) -> [CallCue] {
            zip(phases, phases.dropFirst()).compactMap { CallCue.between($0, $1) }
        }
        let talking = CallPhase.connected(since: 1)
        let over = CallPhase.ended(.finished, duration: 12)
        expect(cues(.idle, .connecting, .ringing, talking, over, .idle) == [.pickedUp, .ended])
        expect(cues(.idle, .incoming, .connecting, talking, over) == [.pickedUp, .pickedUp, .ended])
        expect(cues(.connecting, .ringing, .ended(.busy, duration: nil)) == [.notReached])
        expect(cues(.connecting, .ended(.usePhone, duration: nil)).isEmpty)
    }
}
