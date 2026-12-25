import CryptoKit
import Foundation

/// The requests of Log In With Telegram (core.telegram.org/bots/telegram-login), as Telegram's own library for iOS (1.0.0)
/// makes them. The library itself cannot send a nonce, which the server needs to see in the token.
struct TelegramRequests {
    private static let host = "https://oauth.telegram.org"

    let clientId: String
    let returnUrl: String
    let send: SignupApi.Send

    /// One sign-in. The `verifier` shows Telegram that the code is used by who asked for it.
    struct Login {
        let nonce: String
        let verifier: String
    }

    func newLogin(nonce: String) throws -> Login {
        guard !nonce.isEmpty else { throw SignupFailure(problem: .unavailable, code: "NO_NONCE") }
        let random = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return Login(nonce: nonce, verifier: Self.base64Url(random))
    }

    /// The page for the browser.
    func page(_ login: Login) -> URL? { address("auth", login) }

    /// The link that opens the Telegram app; nil when the browser has to do.
    func appLink(_ login: Login) async -> URL? {
        guard let url = address("crossapp", login), let (data, http) = try? await send(URLRequest(url: url)), http == 200,
              let answer = SignupContract.fields(data), let link = SignupContract.text(answer["url"]),
              link.hasPrefix("tg://") || link.hasPrefix("https://t.me/") else { return nil }
        return URL(string: link)
    }

    /// Exchanges the `code` for the token, and makes sure it is the one for this sign-in.
    func idToken(_ login: Login, code: String) async throws -> String {
        guard let url = URL(string: Self.host + "/token") else { throw SignupFailure(problem: .badRequest, code: "BAD_ADDRESS") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form([
            ("grant_type", "authorization_code"), ("client_id", clientId), ("code", code),
            ("redirect_uri", returnUrl), ("code_verifier", login.verifier),
        ]).utf8)
        let (data, http): (Data, Int)
        do {
            (data, http) = try await send(request)
        } catch {
            try Task.checkCancellation()
            throw SignupFailure(problem: .noConnection, code: "NO_CONNECTION")
        }
        guard http == 200, let token = SignupContract.text(SignupContract.fields(data)?["id_token"]) else {
            throw SignupFailure(problem: .unavailable, code: "NO_TELEGRAM_TOKEN", http: http)
        }
        // The server checks the token itself. This only names the reason if Telegram left it out.
        guard Self.nonce(of: token) == login.nonce else { throw SignupFailure(problem: .unavailable, code: "NONCE_MISSING") }
        return token
    }

    private func address(_ route: String, _ login: Login) -> URL? {
        let challenge = Self.base64Url(Data(SHA256.hash(data: Data(login.verifier.utf8))))
        return URL(string: "\(Self.host)/\(route)?" + Self.form([
            ("client_id", clientId), ("response_type", "code"), ("scope", "openid"), ("redirect_uri", returnUrl),
            ("ios_sdk", "1"), ("code_challenge", challenge), ("code_challenge_method", "S256"), ("nonce", login.nonce),
        ]))
    }

    static func nonce(of token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text).flatMap(SignupContract.fields)?["nonce"] as? String
    }

    static func base64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Every character but the plainest is escaped, a "+" too, which iOS would leave as it is.
    private static func form(_ values: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }
}
