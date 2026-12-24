//
//  ChatModel.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 18/12/24.
//

import Foundation

struct ChatJoinAck: Codable {
    let ok: Bool
    let error: String?
}

struct ChatSendAck: Codable {
    let ok: Bool
    let error: String?
    let message: ChatDriverMessage?
}

struct ChatMessagesResponse: Codable {
    let messages: [ChatDriverMessage]
}

struct ChatDriverMessage: Codable {
    let id: String
    let roomId: String?
    let orderId: String
    let senderType: String
    let senderId: String?
    let messageType: String
    let text: String?
    let mediaUrl: String?
    let mimeType: String?
    let durationSeconds: Int?
    let createdAt: String
    let deliveredAt: String?
    let readAt: String?
    
    func toMessageObject() -> MessageObject {
        MessageObject(
            creatorId: senderId ?? senderType,
            message: text ?? "",
            messageId: id,
            chatDate: createdAt,
            isMe: senderType == "client",
            isRead: readAt != nil,
            isDelete: false,
            messageType: messageType,
            mediaUrl: mediaUrl,
            mimeType: mimeType,
            durationSeconds: durationSeconds,
            translatedText: nil,
            deliveredAt: deliveredAt,
            readAt: readAt
        )
    }
}

struct ChatTranslation: Codable {
    let messageId: String
    let sourceLang: String?
    let targetLang: String?
    let translatedText: String
    let provider: String?
}

struct ChatMessageDelivered: Codable {
    let id: String
    let deliveredAt: String
}

struct ChatMessageRead: Codable {
    let id: String
    let readAt: String
}

struct ChatTypingEvent: Codable {
    let orderId: String
    let actor: String?
}

struct MessageObject: Codable {
    let creatorId: String
    let message: String
    let messageId: String
    let chatDate: String
    let isMe: Bool
    var isRead: Bool
    let isDelete: Bool
    let messageType: String
    let mediaUrl: String?
    let mimeType: String?
    let durationSeconds: Int?
    var translatedText: String?
    var deliveredAt: String?
    var readAt: String?
}
