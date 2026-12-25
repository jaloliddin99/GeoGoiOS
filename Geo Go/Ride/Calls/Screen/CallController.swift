import Combine
import Foundation
import SwiftUI

/// Where a call stands, in the words the call screen and the in-call bar draw.
enum CallPhase: Equatable {
    case idle
    /// Everything between the tap and the driver's phone ringing.
    case connecting
    case ringing
    /// The driver is calling and this phone rings. Once accepted it goes on as `connecting`.
    case incoming
    /// `since` is `ProcessInfo.processInfo.systemUptime` when the talking began; the timer counts from it.
    case connected(since: TimeInterval)
    /// `duration` in seconds, only when the call was answered.
    case ended(CallOutcome, duration: Int?)
    /// The app may not use the microphone, so nothing was sent anywhere.
    case microphoneNeeded

    var isLive: Bool {
        switch self {
        case .connecting, .ringing, .incoming, .connected: return true
        case .idle, .ended, .microphoneNeeded: return false
        }
    }
}

enum CallOutcome: Equatable {
    case finished, noAnswer, busy
    /// Calls in the app are not for this passenger: the screen gives way to the phone.
    case usePhone
    /// The server refused this call. Asking again changes nothing, so the screen does not offer it.
    case notAllowed
    case network
    /// The server has not closed the call before this one yet.
    case previousCall
    /// The driver's app is not there to be called.
    case unreachable
    case tryLater
}

/// Whom the call screen shows. Whatever is not known is left out.
struct DriverToCall: Equatable {
    var name: String?
    /// The car and its plate, as one line.
    var car: String?
    var photo: Image?
}

struct CallUiState: Equatable {
    var phase: CallPhase = .idle
    var orderId: Int64 = 0
    var driver = DriverToCall()
    var muted = false
    var speaker = false
    /// Whether there is a number for an ordinary phone call when this one did not work out.
    var canCallByPhone = false
    /// False from the end of a call until the server has closed it. Until then no other call may be started, in the app
    /// or by phone, so the screen does not offer one.
    var isSettled = true
}

/// The microphone permission, kept out of the controller so its rules can be tested without a phone.
struct MicrophoneAccess {
    enum Status { case granted, denied, notAsked }

    let status: @MainActor () -> Status
    let request: @MainActor () async -> Bool
    let openSettings: @MainActor () -> Void
}

/// What the call screen shows, owned by the app and not by the screen, so that a call goes on while the passenger looks at
/// the map.
///
/// It never calls again by itself: every attempt is one tap. A call from the driver appears here once the server has
/// confirmed it, and waits for `answer` or `hangUp`.
@MainActor
final class CallController: ObservableObject {
    @Published private(set) var state = CallUiState()
    /// True while the full call screen is in front; the bar hides then.
    @Published private(set) var isScreenVisible = false

    private let calls: VoipCalling
    private let microphone: MicrophoneAccess
    private let driver: @MainActor () -> DriverToCall
    private var dialByPhone: (() -> Void)?
    private var attempt: Task<Void, Never>?
    private var following: AnyCancellable?
    private var listening: AnyCancellable?

    init(calls: VoipCalling, microphone: MicrophoneAccess, driver: @escaping @MainActor () -> DriverToCall) {
        self.calls = calls
        self.microphone = microphone
        self.driver = driver
        listening = calls.call.sink { [weak self] call in
            if case .incoming(let callId) = call { self?.received(callId) }
        }
    }

    // MARK: - Screen

    /// A tap on the call button. With a call already up this only brings its screen back.
    func open(orderId: Int64, byPhone: (() -> Void)?) {
        if !state.phase.isLive {
            dialByPhone = byPhone
            state = CallUiState(orderId: orderId, driver: driver(), canCallByPhone: byPhone != nil)
            startOrAsk()
        }
        isScreenVisible = true
    }

    /// Back from the bar to the call that is up; starts nothing.
    func reopen() {
        if state.phase.isLive { isScreenVisible = true }
    }

    func minimize() {
        isScreenVisible = false
    }

    func close() {
        if !state.phase.isLive {
            state = CallUiState()
            dialByPhone = nil
        }
        isScreenVisible = false
    }

    // MARK: - Call

    func callAgain() {
        if !state.phase.isLive { startOrAsk() }
    }

    func callByPhone() {
        let dial = dialByPhone
        close()
        dial?()
    }

    /// Ends, takes back or declines the call, whichever there is.
    func hangUp() {
        let phase = state.phase
        guard phase.isLive else { return }
        // Before the INVITE there is only a start to abandon: the server's permission runs out unused.
        attempt?.cancel()
        attempt = nil
        // Tells `follow` that this ending is written already.
        state.phase = .ended(.finished, duration: duration(of: phase))
        if let callId = calls.call.value.activeCallId { waitUntilClosed(callId) }
        calls.hangUp()
    }

    func toggleMute() {
        state.muted.toggle()
        calls.setMuted(state.muted)
    }

    func toggleSpeaker() {
        state.speaker.toggle()
        calls.setSpeaker(state.speaker)
    }

    // MARK: - The driver calls

    private func received(_ callId: String) {
        // A start of our own that lost the race is abandoned; nothing was sent for it.
        attempt?.cancel()
        attempt = nil
        dialByPhone = nil
        calls.setMuted(false)
        calls.setSpeaker(false)
        state = CallUiState(phase: .incoming, driver: driver())
        following = calls.call.sink { [weak self] call in self?.follow(call, callId: callId) }
        isScreenVisible = true
    }

    /// It goes on ringing while the microphone is asked for.
    func answer() {
        guard state.phase == .incoming else { return }
        switch microphone.status() {
        case .granted:
            calls.answer()
        case .notAsked:
            Task {
                if await microphone.request(), state.phase == .incoming { calls.answer() }
            }
        case .denied:
            microphone.openSettings()
        }
    }

    // MARK: - Microphone

    func allowMicrophone() {
        switch microphone.status() {
        case .granted: startIfMicrophoneAllowed()
        case .notAsked: askForMicrophone()
        // The system asks only once; after a refusal only its settings page helps.
        case .denied: microphone.openSettings()
        }
    }

    /// Also called when the app comes back to the front, possibly from the system settings.
    func startIfMicrophoneAllowed() {
        guard state.phase == .microphoneNeeded, microphone.status() == .granted else { return }
        start()
    }

    /// The microphone comes first: a refusal on the phone must not cost a call on the server.
    private func startOrAsk() {
        switch microphone.status() {
        case .granted:
            start()
        case .notAsked:
            state.phase = .microphoneNeeded
            askForMicrophone()
        case .denied:
            state.phase = .microphoneNeeded
        }
    }

    private func askForMicrophone() {
        Task {
            if await microphone.request() { startIfMicrophoneAllowed() }
        }
    }

    // MARK: - Attempt

    private func start() {
        guard !state.phase.isLive else { return }
        let orderId = state.orderId
        state = CallUiState(phase: .connecting, orderId: orderId, driver: state.driver, canCallByPhone: state.canCallByPhone)
        following = nil
        // The SIP client remembers both settings until told otherwise; a new call starts plain.
        calls.setMuted(false)
        calls.setSpeaker(false)
        attempt = Task {
            let result = await calls.callDriver(orderId: orderId)
            if Task.isCancelled {
                // Hung up during the set-up; the INVITE may have left in the meantime.
                if case .ready(let callId) = result, calls.call.value.activeCallId == callId { calls.hangUp() }
                return
            }
            attempt = nil
            switch result {
            case .ready(let callId):
                following = calls.call.sink { [weak self] call in self?.follow(call, callId: callId) }
            case .refused(let reason):
                state.phase = Self.phase(for: reason)
                // The phone is no way around the server's refusal.
                if reason == .notAllowed { state.canCallByPhone = false }
            }
        }
    }

    private func follow(_ call: SipCall, callId: String) {
        // Hanging up here has already written its own ending.
        guard state.phase.isLive else { return }
        switch call {
        case .dialing(callId), .answering(callId):
            state.phase = .connecting
        case .ringing(callId):
            state.phase = .ringing
        case .connected(callId, let since):
            state.phase = .connected(since: since)
        case .ended(callId, let reason):
            // A call that stopped ringing here is simply over, whatever the reason.
            let outcome: CallOutcome = state.phase == .incoming ? .finished : Self.outcome(for: reason)
            state.phase = .ended(outcome, duration: duration(of: state.phase))
            waitUntilClosed(callId)
            return
        default:
            return
        }
        // Both buttons work from the first second, before the call has any sound to apply them to.
        if state.muted { calls.setMuted(true) }
        if state.speaker { calls.setSpeaker(true) }
    }

    private func waitUntilClosed(_ callId: String) {
        state.isSettled = false
        Task {
            // Too late if another call is up or over already.
            guard await calls.isOver(callId), case .ended(callId, _) = calls.call.value else { return }
            state.isSettled = true
        }
    }

    private func duration(of phase: CallPhase) -> Int? {
        guard case .connected(let since) = phase else { return nil }
        return max(0, Int(ProcessInfo.processInfo.systemUptime - since))
    }

    private static func outcome(for reason: SipEndReason) -> CallOutcome {
        switch reason {
        case .localHangup, .remoteHangup: return .finished
        case .noAnswer: return .noAnswer
        case .busy: return .busy
        case .failed: return .network
        }
    }

    private static func phase(for refusal: CallRefusal) -> CallPhase {
        switch refusal {
        case .microphoneDenied: return .microphoneNeeded
        case .unavailable: return .ended(.usePhone, duration: nil)
        case .notAllowed: return .ended(.notAllowed, duration: nil)
        case .peerUnavailable: return .ended(.unreachable, duration: nil)
        case .callInProgress: return .ended(.previousCall, duration: nil)
        case .network: return .ended(.network, duration: nil)
        case .notConnected, .tryLater, .failed: return .ended(.tryLater, duration: nil)
        }
    }
}

/// 00:42, and 1:02:03 for the rare call that runs past an hour.
func formatCallDuration(_ totalSeconds: Int) -> String {
    let seconds = max(0, totalSeconds)
    let (h, m, s) = (seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}
