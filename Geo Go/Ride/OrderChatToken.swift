import CryptoKit
import Foundation

/// The signed note the order chat asks for when joining a room: who is joining, as what, and for which order.
enum OrderChatToken {
    /// Six hours, longer than any ride.
    static let lifetime: TimeInterval = 6 * 60 * 60

    /// Signs with the chat server's key if this build was given one: a file "Secrets.plist" with "OrderChatKey", next to
    /// this one on the computer that builds the app. Git ignores that file. Whoever has the key can enter every order's
    /// chat, so the lasting way is for the main server to hand out these tokens.
    static func forOrder(_ orderId: String, phone: String, now: Date = Date()) -> String? {
        guard let file = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let secrets = NSDictionary(contentsOf: file),
              let key = secrets["OrderChatKey"] as? String, !key.isEmpty else { return nil }
        return create(key: key, subject: phone.filter(\.isNumber), orderId: orderId, now: now)
    }

    static func create(key: String, subject: String, orderId: String, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince1970)
        let header = #"{"alg":"HS256","typ":"JWT"}"#
        let payload = #"{"sub":"\#(subject)","role":"client","orderIds":["\#(orderId)"],"iat":\#(seconds),"exp":\#(seconds + Int(lifetime))}"#
        let unsigned = "\(base64Url(Data(header.utf8))).\(base64Url(Data(payload.utf8)))"
        let signature = HMAC<SHA256>.authenticationCode(for: Data(unsigned.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return "\(unsigned).\(base64Url(Data(signature)))"
    }

    private static func base64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
