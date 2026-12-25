import Foundation

/// The one https address that a provider may send the passenger back to.
struct ReturnAddress {
    let host: String
    let path: String
    let text: String

    /// Nil unless `address` is a whole https address without parameters.
    init?(_ address: String) {
        guard let url = URLComponents(string: address), url.scheme == "https", let host = url.host, !host.isEmpty,
              url.port == nil, url.user == nil, url.query == nil, url.fragment == nil else { return nil }
        self.host = host.lowercased()
        path = Self.path(url)
        text = address
    }

    /// The parameters of `url` if it is exactly this address; nil for any other.
    func read(_ url: URL) -> Answer? {
        guard let url = URLComponents(url: url, resolvingAgainstBaseURL: true), url.scheme?.lowercased() == "https",
              url.host?.lowercased() == host, url.port == nil || url.port == 443, url.user == nil, url.password == nil,
              Self.path(url) == path else { return nil }
        return Answer(items: url.queryItems ?? [])
    }

    private static func path(_ url: URLComponents) -> String { url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath }

    struct Answer {
        fileprivate let items: [URLQueryItem]

        private func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        var state: String? { value("state") }

        /// Throws when the passenger said no, or something else went wrong.
        func code() throws -> String {
            let error = value("error")
            if error == "access_denied" || value("error_reason") == "user_denied" { throw SignupCancelled() }
            guard error == nil, let code = value("code"), !code.isEmpty else {
                throw SignupFailure(problem: .unavailable, code: "NO_CODE")
            }
            return code
        }
    }
}

/// The rules for an answer from Instagram.
enum InstagramRules {
    static func isInstagram(_ address: String) -> Bool {
        guard let url = URLComponents(string: address), url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "instagram.com" || host.hasSuffix(".instagram.com")
    }

    /// The answer counts only if it belongs to this attempt: its state is the server's `nonce`.
    static func proof(_ answer: ReturnAddress.Answer, nonce: String) throws -> SignupProof {
        let code = try answer.code()
        guard !nonce.isEmpty, answer.state == nonce else {
            throw SignupFailure(problem: .startAgain, code: "STATE_MISMATCH")
        }
        return .codeAndState(code: code, state: nonce)
    }
}
