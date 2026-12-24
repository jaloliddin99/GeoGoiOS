//
//  ChatViewModel.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 18/12/24.
//

import Foundation
import Combine
import SwiftUI
@_spi(Experimental) import MapboxMaps
import SocketIO

final class ChatViewModel: ObservableObject{
    
    @Published var messageObserver: [MessageObject] = []
    @Published var isTyping = false
    @Published var connectionError: String?
   
    init() {
        setupSocket()
    }
    
    private var socketManager: SocketManager!
    var socket: SocketIOClient!
    private let chatBaseURL = "https://chat.uz.taxi"
    private var activeOrderId: String = ""
    private var chatToken: String = ""
    
    
    private func setupSocket() {
        socketManager = SocketManager(
            socketURL: URL(string: chatBaseURL)!,
            config: [
                .log(false),
                .compress,
                .forceWebsockets(true),
                .reconnectAttempts(-1),
                .reconnectWait(10),
                .version(SocketIOVersion(rawValue: 2)!)
            ]
        )
        socket = socketManager.defaultSocket
        socket.on(clientEvent: .connect) { _, _ in
            self.joinOrderChat()
        }
        socket.on(clientEvent: .error) { [weak self] data, _ in
            self?.connectionError = data.first as? String ?? "Chat socket error"
        }
        connect()
    }
    
    
    func connect() {
        guard socket.status != .connected else {
            return
        }
        socket.connect()
    }
    
    func disconnect() {
        socket.disconnect()
        socket.removeAllHandlers()
    }
    
    func configure(orderId: Int64) {
        activeOrderId = "\(orderId)"
        chatToken = UserDefaults.standard.string(forKey: "chatToken")
            ?? UserDefaults.standard.string(forKey: Constants.userLoginKey)
            ?? ""
        DataHolder.messageList.removeAll()
        messageObserver = []
        startObserving()
        if socket.status == .connected {
            joinOrderChat()
        }
    }
    
    private func joinOrderChat() {
        guard !activeOrderId.isEmpty else {
            activeOrderId = "\(DataHolder.orderId)"
            return
        }
        guard !chatToken.isEmpty else {
            connectionError = "Chat token is missing"
            return
        }
        
        let payload: [String: Any] = [
            "orderId": activeOrderId,
            "token": chatToken
        ]
        
        socket.emitWithAck("join_order_chat", payload).timingOut(after: 10) { [weak self] data in
            guard let self = self else { return }
            if let ack: ChatJoinAck = parseSocketData(data: data, type: ChatJoinAck.self), ack.ok {
                self.fetchMessageHistory()
            } else {
                let ack = parseSocketData(data: data, type: ChatJoinAck.self)
                self.connectionError = ack?.error ?? "Unable to join order chat"
            }
        }
    }
    
    private func fetchMessageHistory() {
        guard let url = URL(string: "\(chatBaseURL)/api/orders/\(activeOrderId)/messages?limit=100") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self = self, let data = data else { return }
            guard let response = try? JSONDecoder().decode(ChatMessagesResponse.self, from: data) else { return }
            let messages = response.messages.map { $0.toMessageObject() }
            DispatchQueue.main.async {
                DataHolder.messageList = messages
                self.publishMessages()
                messages.filter { !$0.isMe && !$0.isRead }.forEach {
                    self.markDelivered($0.messageId)
                    self.markRead($0.messageId)
                }
            }
        }.resume()
    }
    
    private func markDelivered(_ messageId: String) {
        let payload: [String: Any] = [
            "orderId": activeOrderId,
            "messageId": messageId
        ]
        socket.emitWithAck("message_delivered", payload).timingOut(after: 5) { _ in }
    }
    
    private func markRead(_ messageId: String) {
        let payload: [String: Any] = [
            "orderId": activeOrderId,
            "messageId": messageId
        ]
        socket.emitWithAck("message_read", payload).timingOut(after: 5) { _ in }
    }
    
    func startObserving(){
        socket.off("message_created")
        socket.on("message_created") { [weak self] data, _ in
            guard let self = self else { return }
            if let message: ChatDriverMessage = parseSocketData(data: data, type: ChatDriverMessage.self) {
                self.upsert(message.toMessageObject())
                if message.senderType != "client" {
                    self.markDelivered(message.id)
                    self.markRead(message.id)
                }
            }
        }
        
        socket.off("message_translated")
        socket.on("message_translated") { [weak self] data, _ in
            guard let self = self else { return }
            if let translation: ChatTranslation = parseSocketData(data: data, type: ChatTranslation.self) {
                self.updateMessage(translation.messageId) { message in
                    message.translatedText = translation.translatedText
                }
            }
        }
        
        socket.off("message_delivered")
        socket.on("message_delivered") { [weak self] data, _ in
            guard let self = self else { return }
            if let delivered: ChatMessageDelivered = parseSocketData(data: data, type: ChatMessageDelivered.self) {
                self.updateMessage(delivered.id) { message in
                    message.deliveredAt = delivered.deliveredAt
                }
            }
        }
        
        socket.off("message_read")
        socket.on("message_read") { [weak self] data, _ in
            guard let self = self else { return }
            if let read: ChatMessageRead = parseSocketData(data: data, type: ChatMessageRead.self) {
                self.updateMessage(read.id) { message in
                    message.isRead = true
                    message.readAt = read.readAt
                }
            }
        }
        
        socket.off("typing_started")
        socket.on("typing_started") { [weak self] data, _ in
            if let typing: ChatTypingEvent = parseSocketData(data: data, type: ChatTypingEvent.self),
               typing.actor != "client" {
                self?.isTyping = true
            }
        }
        
        socket.off("typing_stopped")
        socket.on("typing_stopped") { [weak self] data, _ in
            if let typing: ChatTypingEvent = parseSocketData(data: data, type: ChatTypingEvent.self),
               typing.actor != "client" {
                self?.isTyping = false
            }
        }
    }
    
    func sendMessage(_ orderId: Int64, _ message: String) {
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty else { return }
        if activeOrderId.isEmpty {
            activeOrderId = "\(orderId)"
        }
        
        let payload: [String: Any] = [
            "orderId": activeOrderId,
            "type": "text",
            "text": trimmedMessage,
            "targetLang": DataHolder.lang
        ]
        
        socket.emitWithAck("send_message", payload).timingOut(after: 10) { [weak self] data in
            guard let self = self else { return }
            if let ack: ChatSendAck = parseSocketData(data: data, type: ChatSendAck.self), ack.ok {
                if let message = ack.message {
                    self.upsert(message.toMessageObject())
                }
            } else {
                let ack = parseSocketData(data: data, type: ChatSendAck.self)
                self.connectionError = ack?.error ?? "Unable to send message"
            }
        }
    }
    
    func typingStarted() {
        guard !activeOrderId.isEmpty else { return }
        socket.emit("typing_started", ["orderId": activeOrderId])
    }
    
    func typingStopped() {
        guard !activeOrderId.isEmpty else { return }
        socket.emit("typing_stopped", ["orderId": activeOrderId])
    }
    
    private func upsert(_ message: MessageObject) {
        DispatchQueue.main.async {
            DataHolder.messageList.removeAll { $0.messageId == message.messageId }
            DataHolder.messageList.append(message)
            self.publishMessages()
        }
    }
    
    private func updateMessage(_ messageId: String, update: @escaping (inout MessageObject) -> Void) {
        DispatchQueue.main.async {
            guard let index = DataHolder.messageList.firstIndex(where: { $0.messageId == messageId }) else { return }
            update(&DataHolder.messageList[index])
            self.publishMessages()
        }
    }
    
    private func publishMessages() {
        messageObserver = DataHolder.messageList
            .sorted { $0.chatDate < $1.chatDate }
            .reduce(into: [MessageObject]()) { uniqueList, message in
                if !uniqueList.contains(where: { $0.messageId == message.messageId }) {
                    uniqueList.append(message)
                }
            }
    }
    
    
    deinit {
        disconnect()
    }
    
}
