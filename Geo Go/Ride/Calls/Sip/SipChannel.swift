import Foundation

enum SipChannelEvent {
    case opened
    case message(String)
    /// For whatever reason: failure to connect, remote close, lost network. Nothing follows it.
    case closed
}

/// One WebSocket to the registrar.
@MainActor
protocol SipChannel: AnyObject {
    /// False when the frame could not even be queued.
    func send(_ text: String) -> Bool
    func close()
}

@MainActor
protocol SipChannelFactory: AnyObject {
    /// Nil for an address that can never work.
    func open(_ url: URL, onEvent: @escaping @MainActor (SipChannelEvent) -> Void) -> SipChannel?
}

/// RFC 7118 over URLSession. A session of its own, outside NetworkService and its logging: the frames
/// carry the SIP Authorization header. Certificate and hostname checks are the system's defaults and
/// must stay that way.
@MainActor
final class WebSocketSipChannelFactory: SipChannelFactory {
    private let clock: SipClock

    init(clock: SipClock) {
        self.clock = clock
    }

    func open(_ url: URL, onEvent: @escaping @MainActor (SipChannelEvent) -> Void) -> SipChannel? {
        // URLSession raises an exception for other schemes, and plain ws:// would expose the credentials.
        guard url.scheme?.lowercased() == "wss", url.host != nil else { return nil }
        return WebSocketSipChannel(url: url, clock: clock, onEvent: onEvent)
    }
}

@MainActor
private final class WebSocketSipChannel: SipChannel {
    private static let pingSeconds: TimeInterval = 25

    private let clock: SipClock
    private let onEvent: @MainActor (SipChannelEvent) -> Void
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private var isClosed = false
    private var awaitsPong = false
    private var ping: SipTimer?

    init(url: URL, clock: SipClock, onEvent: @escaping @MainActor (SipChannelEvent) -> Void) {
        let events = WebSocketEvents()
        let session = URLSession(configuration: .ephemeral, delegate: events, delegateQueue: nil)
        self.clock = clock
        self.onEvent = onEvent
        self.session = session
        self.task = session.webSocketTask(with: url, protocols: ["sip"])
        // Set before resume(), so the session's queue only ever reads them.
        events.onOpen = { [weak self] in self?.opened() }
        events.onEnd = { [weak self] in self?.close() }
        task.resume()
        receiveNext()
    }

    func send(_ text: String) -> Bool {
        guard !isClosed else { return false }
        task.send(.string(text)) { [weak self] error in
            if error != nil { sipOnMain { self?.close() } }
        }
        return true
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        ping?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        // Lets the close frame out first. The session holds its delegate until it is invalidated.
        let session = self.session
        _ = clock.after(2) { session.invalidateAndCancel() }
        onEvent(.closed)
    }

    private func opened() {
        guard !isClosed else { return }
        schedulePing()
        onEvent(.opened)
    }

    private func receiveNext() {
        task.receive { [weak self] result in
            sipOnMain { self?.received(result) }
        }
    }

    private func received(_ result: Result<URLSessionWebSocketTask.Message, Error>) {
        guard !isClosed else { return }
        switch result {
        case .failure:
            close()
            return
        case .success(.string(let text)):
            onEvent(.message(text))
        case .success(.data(let data)):
            onEvent(.message(String(decoding: data, as: UTF8.self)))
        case .success:
            break
        }
        if !isClosed { receiveNext() }
    }

    /// Keeps the NAT binding open, and is how a silently dead network gets noticed.
    private func schedulePing() {
        ping = clock.after(WebSocketSipChannel.pingSeconds) { [weak self] in
            guard let self, !self.isClosed else { return }
            if self.awaitsPong {
                self.close()
                return
            }
            self.awaitsPong = true
            self.task.sendPing { [weak self] error in
                sipOnMain {
                    if error == nil { self?.awaitsPong = false } else { self?.close() }
                }
            }
            self.schedulePing()
        }
    }
}

/// URLSession calls this on its own queue.
private final class WebSocketEvents: NSObject, URLSessionWebSocketDelegate {
    var onOpen: (@MainActor () -> Void)?
    var onEnd: (@MainActor () -> Void)?

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol name: String?) {
        if let onOpen { sipOnMain(onOpen) }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        if let onEnd { sipOnMain(onEnd) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let onEnd { sipOnMain(onEnd) }
    }
}
