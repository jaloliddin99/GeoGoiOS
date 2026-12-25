import CryptoKit
import Foundation

/// HTTP digest as SIP uses it (RFC 3261 §22, RFC 7616): MD5 or SHA-256, with `qop=auth` or none.
struct SipChallenge {
    private let realm: String
    private let nonce: String
    private let opaque: String?
    private let algorithm: String?
    private let qopAuth: Bool
    let stale: Bool
    /// True for a 407: the answer then goes into Proxy-Authorization.
    private let proxy: Bool

    var headerName: String { proxy ? "Proxy-Authorization" : "Authorization" }

    /// The first challenge in `response` this type can answer, or nil.
    static func from(_ response: SipMessage) -> SipChallenge? {
        guard response.status == 401 || response.status == 407 else { return nil }
        let proxy = response.status == 407
        for value in response.headers(proxy ? "Proxy-Authenticate" : "WWW-Authenticate") {
            if let challenge = SipChallenge(value, proxy: proxy) { return challenge }
        }
        return nil
    }

    private init?(_ value: String, proxy: Bool) {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard text.lowercased().hasPrefix("digest") else { return nil }
        let params = SipChallenge.params(String(text.dropFirst(6)))
        let algorithm = params["algorithm"]
        if let algorithm, !["MD5", "SHA-256"].contains(algorithm.uppercased()) { return nil }
        let qop = params["qop"]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if let qop, !qop.contains("auth") { return nil }
        guard let realm = params["realm"], let nonce = params["nonce"] else { return nil }
        self.realm = realm
        self.nonce = nonce
        self.opaque = params["opaque"]
        self.algorithm = algorithm
        self.qopAuth = qop != nil
        self.stale = params["stale"]?.lowercased() == "true"
        self.proxy = proxy
    }

    /// The whole header: `headerName` and the credentials for one request.
    func answer(username: String, password: String, method: String, uri: String, cnonce: String) -> SipHeader {
        let nonceCount = "00000001"
        let ha1 = hash("\(username):\(realm):\(password)")
        let ha2 = hash("\(method):\(uri)")
        let response = qopAuth
            ? hash("\(ha1):\(nonce):\(nonceCount):\(cnonce):auth:\(ha2)")
            : hash("\(ha1):\(nonce):\(ha2)")
        var text = "Digest username=\"\(username)\", realm=\"\(realm)\", nonce=\"\(nonce)\", uri=\"\(uri)\""
        text += ", response=\"\(response)\""
        if let algorithm { text += ", algorithm=\(algorithm)" }
        if let opaque { text += ", opaque=\"\(opaque)\"" }
        if qopAuth { text += ", qop=auth, nc=\(nonceCount), cnonce=\"\(cnonce)\"" }
        return SipHeader(headerName, text)
    }

    private func hash(_ text: String) -> String {
        let data = Data(text.utf8)
        let bytes = algorithm?.uppercased() == "SHA-256"
            ? Array(SHA256.hash(data: data))
            : Array(Insecure.MD5.hash(data: data))
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func params(_ text: String) -> [String: String] {
        let pattern = #"([A-Za-z0-9_-]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s,]+))"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var params: [String: String] = [:]
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let name = Range(match.range(at: 1), in: text) else { continue }
            guard let value = Range(match.range(at: 2), in: text) ?? Range(match.range(at: 3), in: text) else { continue }
            params[text[name].lowercased()] = String(text[value])
        }
        return params
    }
}
