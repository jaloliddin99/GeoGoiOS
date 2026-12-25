import Foundation
import Network

/// Kept apart from SipUserAgent.swift so that its tests build without WebRTC.
extension SipUserAgent {
    /// The real one: SIP over a secure WebSocket, sound through WebRTC.
    convenience init(iceServers: @escaping @MainActor () -> [IceServer]) {
        let clock = SystemSipClock()
        self.init(channels: WebSocketSipChannelFactory(clock: clock),
                  media: WebRtcCallMediaFactory(clock: clock, iceServers: iceServers,
                                                relayTest: { SipUserAgent.relayTest }, log: { callLog($0) }),
                  clock: clock,
                  viaTransport: "WSS",
                  log: { callLog($0) })
        networkMonitor = SipNetworkMonitor { [weak self] in self?.networkChanged() }
    }

    /// For guide R4's relay tests. In Xcode: Edit Scheme, Run, Arguments, then add
    /// `-VoipRelay ANY` (or UDP, TCP, TLS). Without the argument calls go the normal way.
    private static var relayTest: RelayTest {
#if DEBUG
        return UserDefaults.standard.string(forKey: "VoipRelay").flatMap { RelayTest(rawValue: $0) } ?? .off
#else
        return .off
#endif
    }
}

/// Reports when the phone's traffic has moved to another network, not the network it starts on.
@MainActor
private final class SipNetworkMonitor {
    private let monitor = NWPathMonitor()
    private let onChange: @MainActor () -> Void
    private var last: String?
    private var wasLost = false

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        monitor.pathUpdateHandler = { [weak self] path in
            let network = path.status == .satisfied ? path.availableInterfaces.first?.name : nil
            sipOnMain { self?.update(network) }
        }
        monitor.start(queue: .main)
    }

    deinit {
        monitor.cancel()
    }

    private func update(_ network: String?) {
        guard let network else {
            wasLost = true
            return
        }
        let hasMoved = last != nil && (wasLost || last != network)
        last = network
        wasLost = false
        if hasMoved { onChange() }
    }
}
