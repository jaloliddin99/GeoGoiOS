import AVFAudio
import Combine
import SwiftUI
import UIKit

/// The rest of the app's way to calls through the app. They exist only in a build that was given the address of a call
/// server (see `VoipConfig`); in any other, nothing here does anything and the call button dials the phone as it always has.
@MainActor
enum InAppCalls {
    /// Read once: logging out clears the saved one, and both servers must be told the same.
    static let deviceId = DeviceIdentity.deviceId()

    static let calls: VoipCalls? = VoipConfig.endpoints.map { endpoints in
        let api = VoipApi(endpoints: endpoints, http: VoipHttpClient())
        let sessions = VoipSession(api: api, clock: .live, deviceId: deviceId)
        return VoipCalls(
            sip: SipUserAgent(iceServers: { sessions.current?.iceServers ?? [] }), api: api, sessions: sessions, clock: .live,
            isMicrophoneAllowed: { AVAudioApplication.shared.recordPermission == .granted },
            currentOrder: { DataHolder.orderId }
        )
    }

    static let controller: CallController? = calls.map { calls in
        CallController(calls: calls, microphone: .system, driver: { DriverToCall(MainViewModel.shared) })
    }

    private static let window = controller.map(CallWindow.init)
    private static let haptics = controller.map(CallHaptics.init)
    private static let alert = controller.map(IncomingCallAlert.init)

    /// Driver found, driver waiting, riding: guide R6 allows no call in any other state.
    nonisolated static func areAllowed(for order: OrderInfo?) -> Bool {
        guard let order else { return false }
        return (2...4).contains(order.state)
    }

    /// The driver of the order that is going on. The phone is dialled when calls in the app are not for this build.
    static func callDriver(of order: OrderInfo) {
        guard let controller, DataHolder.orderId > 0, areAllowed(for: order) else { return makePhoneCall(order) }
        _ = window
        controller.open(orderId: DataHolder.orderId, byPhone: { makePhoneCall(order) })
    }

    /// Lets the driver call the passenger. Called when the map opens; does its work once.
    static func standBy(_ viewModel: MainViewModel) {
        guard let calls else { return }
        _ = (window, haptics, alert)
        calls.standBy(viewModel.$getOrderDetail.map { areAllowed(for: $0) }.receive(on: DispatchQueue.main).eraseToAnyPublisher())
#if DEBUG
        calls.signInForCall = { await PilotSignIn.shared?.signInForCall() }
        PilotSignIn.shared?.start()
#endif
    }

    static func logout() {
#if DEBUG
        if calls != nil { PilotSignIn.shared?.stop() }
#endif
        calls?.logout()
    }

    /// For the app's notification delegate. False when the notification is not a call's.
    static func handle(_ response: UNNotificationResponse) -> Bool {
        guard response.notification.request.content.categoryIdentifier == IncomingCallAlert.category else { return false }
        alert?.act(on: response.actionIdentifier)
        return true
    }
}

#if DEBUG
extension VoipCalls: PilotAccount {}

extension PilotSignIn {
    /// Nil in a build without calls.
    static let shared: PilotSignIn? = {
        guard let calls = InAppCalls.calls, let testServer = VoipConfig.endpoints?.base else { return nil }
        let deviceId = InAppCalls.deviceId
        // Short: over a VPN a kept connection is often dead, and then only another request helps.
        let http = VoipHttpClient(timeoutSeconds: 7)
        let tickets = PilotTickets(
            server: PilotServer(base: VoipConfig.mainServer, http: http), deviceId: deviceId,
            signature: { MainViewModel.shared.callSignature(orderId: $0) }
        )
        return PilotSignIn(
            login: PilotLogin(server: PilotServer(base: testServer, http: http),
                              ticket: { try await tickets.ticket(orderId: $0) }, deviceId: deviceId, clock: .live),
            account: calls,
            clock: .live,
            order: {
                let isCallable = DataHolder.orderId > 0 && InAppCalls.areAllowed(for: MainViewModel.shared.getOrderDetail)
                return isCallable ? DataHolder.orderId : nil
            }
        )
    }()
}
#endif

extension MainViewModel {
    /// The passenger's ordinary login as the headers of a signed request for this order.
    func callSignature(orderId: Int64) -> [String: String]? {
        guard UserDefaults.standard.bool(forKey: Constants.isUserLoggedIn), let request = generateResponse?.signOrder(orderId: orderId) else { return nil }
        return ["Authentication": request.hmac, "Hive-Profile": Constants.HIVE_PROFILE, "Date": request.data]
    }
}

extension DriverToCall {
    @MainActor
    init(_ viewModel: MainViewModel) {
        let car = viewModel.getOrderDetail?.assignee?.car
        name = viewModel.sOrderInfo?.driverFullName
        self.car = car.map { "\($0.brand) \($0.model) · \($0.regNum)" }
        photo = viewModel.driverImage
    }
}

extension MicrophoneAccess {
    static let system = MicrophoneAccess(
        status: {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .undetermined: return .notAsked
            default: return .denied
            }
        },
        request: { await AVAudioApplication.requestRecordPermission() },
        openSettings: {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
    )
}
