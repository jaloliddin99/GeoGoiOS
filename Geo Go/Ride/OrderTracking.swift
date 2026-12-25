import Foundation
import SocketIO

/// Follows one order on the region's tracking server: its status, its driver, and where the driver is.
///
/// The connection exists only while there is an order to follow and the app is on screen. Every subscribe is answered
/// with the order's current state, so nothing that happened meanwhile is lost. Use from the main thread only.
final class OrderTracking {
    /// Called when the status changes, not for every message.
    var onStatus: ((_ orderId: Int64, _ status: Int, _ driver: TrackedDriver?) -> Void)?
    /// Nil when the driver is no longer known, for instance because another one took the order.
    var onPosition: ((DriverPosition?) -> Void)?

    private let address: () -> TrackingAddress?
    private let sign: (Int64) -> GenerateReturn?

    private var manager: SocketManager?
    private var socket: SocketIOClient?
    private var retry: DispatchWorkItem?

    private var followed: Int64?
    private var finished: Int64?
    private var driver: TrackedDriver?
    private var lastStatus: Int?
    private var position: DriverPosition?
    private var isOnScreen = true

    private static let retryAfter: TimeInterval = 15
    private static let ended = [5, 6]

    init(address: @escaping () -> TrackingAddress?, sign: @escaping (Int64) -> GenerateReturn?) {
        self.address = address
        self.sign = sign
    }

    /// Whether this region's server has tracking. Its address is given at login.
    var isAvailable: Bool { address() != nil }

    /// Starts following `orderId` instead of any other order. Safe to call repeatedly.
    func follow(_ orderId: Int64) {
        guard orderId > 0, orderId != followed, orderId != finished else { return }
        if let old = followed { socket?.emit("order:unsubscribe", ["orderId": old]) }
        forgetOrder()
        followed = orderId
        guard isOnScreen else { return }
        if socket == nil {
            open()
        } else if socket?.status == .connected {
            subscribe()
        }
        // Otherwise it is still connecting, and subscribes once it is connected.
    }

    /// The app has left the screen: positions nobody sees would only cost battery and data.
    func pause() {
        isOnScreen = false
        close()
    }

    func resume() {
        isOnScreen = true
        if followed != nil, socket == nil { open() }
    }

    func stop() {
        close()
        forgetOrder()
        followed = nil
        finished = nil
    }

    private func open() {
        guard let address = address() else { return }
        let manager = SocketManager(socketURL: address.server, config: [
            .log(false),
            .path(address.path),
            .forceWebsockets(true),
            .forceNew(true),
            .reconnects(true),
            .reconnectWait(3),
            .reconnectWaitMax(15),
        ])
        let socket = manager.socket(forNamespace: address.path)
        self.manager = manager
        self.socket = socket

        // Also after every reconnect: the server forgets a subscription with the connection.
        socket.on(clientEvent: .connect) { [weak self, weak socket] _, _ in
            guard let self, socket === self.socket else { return }
            self.subscribe()
        }
        // The library reconnects by itself, except when the server closed the connection.
        socket.on(clientEvent: .disconnect) { [weak self, weak socket] _, _ in
            guard let self, socket === self.socket else { return }
            self.retryLater()
        }
        on(socket, "order:snapshot") { $0.receiveSnapshot($1) }
        on(socket, "order:status") { tracking, message in
            if let status = message.status { tracking.receive(status: status) }
        }
        on(socket, "order:driver-location") { $0.receive(position: $1.position) }
        // Any refusal may be passing: the server busy, or a phone clock just being corrected.
        on(socket, "order:error") { tracking, _ in tracking.retryLater() }
        socket.connect()
    }

    /// Hands a message on if it is about the order being followed now.
    private func on(_ socket: SocketIOClient, _ event: String, _ handle: @escaping (OrderTracking, TrackingMessage) -> Void) {
        socket.on(event) { [weak self, weak socket] data, _ in
            guard let self, socket === self.socket, let message = TrackingMessage(data),
                  message.orderId == self.followed else { return }
            handle(self, message)
        }
    }

    private func close() {
        retry?.cancel()
        retry = nil
        socket?.removeAllHandlers()
        manager?.disconnect()
        socket = nil
        manager = nil
    }

    private func forgetOrder() {
        retry?.cancel()
        driver = nil
        lastStatus = nil
        show(nil)
    }

    /// Asks for the order with a signature made fresh each time; the main server decides whether it is this passenger's.
    private func subscribe() {
        guard let orderId = followed, let signature = sign(orderId) else { return }
        socket?.emit("order:subscribe", [
            "orderId": orderId,
            "date": signature.data,
            "authentication": signature.hmac,
            "hiveProfile": Constants.HIVE_PROFILE,
            "language": DataHolder.lang,
        ] as [String: Any])
    }

    private func receiveSnapshot(_ message: TrackingMessage) {
        let current = message.driver
        if current?.id != driver?.id { show(nil) }
        driver = current
        if let status = message.status { receive(status: status) }
        // Nothing to place on the map once the order has ended.
        if followed != nil { receive(position: message.position) }
    }

    private func receive(status: Int) {
        guard let orderId = followed else { return }
        let driver = driver
        let isNew = status != lastStatus
        lastStatus = status
        if Self.ended.contains(status) {
            finished = orderId
            followed = nil
            forgetOrder()
            close()
        }
        if isNew { onStatus?(orderId, status, driver) }
    }

    private func receive(position next: DriverPosition?) {
        guard let next, next.measuredAt >= position?.measuredAt ?? 0 else { return }
        show(next)
    }

    private func show(_ next: DriverPosition?) {
        guard next != position else { return }
        position = next
        onPosition?(next)
    }

    private func retryLater() {
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.followed != nil, self.isOnScreen else { return }
            if self.socket?.status == .connected {
                self.subscribe()
            } else {
                // Anew: the old connection may be one that no longer reconnects.
                self.close()
                self.open()
            }
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryAfter, execute: work)
    }
}
