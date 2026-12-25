import AudioToolbox
import Foundation
import SocketIO

/// The passenger's side of the chat with the driver of the current order, on chat.uz.taxi.
///
/// A chat is a room named after the order: join it with a signed token, then send and receive. It is connected as long
/// as the order has a driver, so that what the driver writes is heard outside the chat screen too. Use from the main
/// thread only.
final class OrderChat: ObservableObject {
    static let shared = OrderChat()

    @Published private(set) var messages: [MessageObject] = []

    private static let server = "https://chat.uz.taxi"
    private var manager: SocketManager?
    private var socket: SocketIOClient?
    private var orderId: String?
    /// True once the server has let us into the order's room on the current connection.
    private var isJoined = false

    /// The chat screen says when it is on screen; what the driver wrote then counts as read.
    var isVisible = false {
        didSet { if isVisible { markAllRead() } }
    }

    /// Opens the chat of `orderId`. Calling it again for the same order does nothing.
    func connect(_ orderId: Int64) {
        let id = String(orderId)
        guard orderId > 0, id != self.orderId else { return }
        disconnect()
        self.orderId = id

        let manager = SocketManager(socketURL: URL(string: Self.server)!, config: [
            .log(false), .forceWebsockets(true), .forceNew(true), .reconnects(true), .reconnectWait(1), .reconnectWaitMax(5),
        ])
        let socket = manager.defaultSocket
        self.manager = manager
        self.socket = socket

        // The server forgets the room on every new connection, so join on each connect.
        socket.on(clientEvent: .connect) { [weak self, weak socket] _, _ in
            guard let self, let socket, socket === self.socket else { return }
            self.join(socket, id)
        }
        socket.on(clientEvent: .disconnect) { [weak self, weak socket] _, _ in
            guard let self, socket === self.socket else { return }
            self.isJoined = false
            // The server closes the connection when the token runs out, and the socket does not come back from that itself.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak socket] in
                guard let self, let socket, socket === self.socket, socket.status == .disconnected else { return }
                socket.connect()
            }
        }
        on(socket, "message_created") { (chat, message: ChatDriverMessage) in chat.received(message) }
        on(socket, "message_read") { (chat, receipt: ChatMessageRead) in chat.change(receipt.id) { $0.isRead = true } }
        on(socket, "message_translated") { (chat, translation: ChatTranslation) in
            chat.change(translation.messageId) { $0.translatedText = translation.translatedText }
        }
        socket.connect()
    }

    func disconnect() {
        socket?.removeAllHandlers()
        manager?.disconnect()
        socket = nil
        manager = nil
        orderId = nil
        isJoined = false
        messages = []
    }

    /// False when the chat is not connected yet, so that the screen can keep the text. `failed` is called when the server
    /// did not take it after all.
    func send(_ text: String, failed: @escaping () -> Void) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isJoined, let socket, let id = orderId, !text.isEmpty else { return false }
        let message = ["orderId": id, "type": "text", "text": text, "targetLang": DataHolder.lang]
        socket.emitWithAck("send_message", message).timingOut(after: 10) { [weak self] data in
            if let ack = parseSocketData(data: data, type: ChatSendAck.self), ack.ok, let sent = ack.message {
                self?.add([sent], to: id)
            } else {
                failed()
            }
        }
        return true
    }

    private func on<T: Decodable>(_ socket: SocketIOClient, _ event: String, _ handle: @escaping (OrderChat, T) -> Void) {
        socket.on(event) { [weak self, weak socket] data, _ in
            guard let self, socket === self.socket, let value = parseSocketData(data: data, type: T.self) else { return }
            handle(self, value)
        }
    }

    private func join(_ socket: SocketIOClient, _ id: String) {
        // Signed fresh for every connection, so a reconnect late in a long ride still gets in.
        guard let token = OrderChatToken.forOrder(id, phone: getUserPhone()) else { return }
        socket.emitWithAck("join_order_chat", ["orderId": id, "token": token]).timingOut(after: 10) { [weak self, weak socket] data in
            guard let self, let socket, socket === self.socket,
                  parseSocketData(data: data, type: ChatJoinAck.self)?.ok == true else { return }
            self.isJoined = true
            self.loadHistory(id, token: token)
        }
    }

    /// Everything said so far, including what arrived while we were not connected.
    private func loadHistory(_ id: String, token: String) {
        Task { @MainActor [weak self] in
            let history: ChatMessagesResponse? = await NetworkService.shared.read(
                "\(Self.server)/api/orders/\(id)/messages?limit=100", headers: ["Authorization": "Bearer \(token)"]
            )
            guard let self, let history, id == self.orderId else { return }
            self.add(history.messages, to: id)
            history.messages.filter { $0.senderType != "client" && $0.deliveredAt == nil }.forEach { self.receipt("message_delivered", $0.id) }
            if self.isVisible { self.markAllRead() }
        }
    }

    private func received(_ message: ChatDriverMessage) {
        guard let id = orderId, message.orderId == id else { return }
        add([message], to: id)
        guard message.senderType != "client" else { return }
        AudioServicesPlaySystemSound(1007)
        receipt("message_delivered", message.id)
        if isVisible { receipt("message_read", message.id) }
    }

    private func markAllRead() {
        messages.filter { !$0.isMe && !$0.isRead }.forEach { receipt("message_read", $0.messageId) }
    }

    private func receipt(_ event: String, _ messageId: String) {
        guard let orderId else { return }
        socket?.emit(event, ["orderId": orderId, "messageId": messageId])
    }

    /// Adds or replaces by message id; `id` guards against a late answer for a previous order.
    private func add(_ new: [ChatDriverMessage], to id: String) {
        guard id == orderId else { return }
        let ids = Set(new.map(\.id))
        messages = (messages.filter { !ids.contains($0.messageId) } + new.map { $0.toMessageObject() }).sorted { $0.chatDate < $1.chatDate }
    }

    private func change(_ messageId: String, _ edit: (inout MessageObject) -> Void) {
        guard let index = messages.firstIndex(where: { $0.messageId == messageId }) else { return }
        edit(&messages[index])
    }
}
