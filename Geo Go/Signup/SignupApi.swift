import Foundation

/// The requests to the signup server. The bodies carry secrets, so nothing here may print them. `log` gets the route, the
/// way, the HTTP code and the name of the error, never more.
struct SignupApi {
    /// The body and the HTTP code of the answer. Throws when there is none.
    typealias Send = (URLRequest) async throws -> (Data, Int)

    let address: SignupAddress
    /// A Firebase App Check token, from memory or newly made: it shows the server that the request comes from this app.
    let appCheck: (_ renewed: Bool) async throws -> String
    let send: Send
    var log: (String) -> Void = { _ in }

    /// The answer to a POST of `body`; every refusal and failure comes as a `SignupFailure`.
    @discardableResult
    func post(
        _ route: String,
        _ body: [String: String] = [:],
        token: String? = nil,
        method: SignupMethod? = nil
    ) async throws -> SignupContract.Fields {
        let name = ["ios", route, method?.rawValue].compactMap { $0 }.joined(separator: " ")
        do {
            let answer: SignupContract.Fields
            do {
                answer = try await request(route, body, token, renewed: false)
            } catch let refused as SignupFailure where refused.problem == .appNotTrusted {
                // Refused before it was looked at, so sending it once more is safe.
                answer = try await request(route, body, token, renewed: true)
            }
            log("\(name) 200")
            return answer
        } catch let failed as SignupFailure {
            log("\(name) \(failed.http) \(failed.code)")
            throw failed
        }
    }

    private func request(
        _ route: String, _ body: [String: String], _ token: String?, renewed: Bool
    ) async throws -> SignupContract.Fields {
        guard let url = address.url(route) else { throw SignupFailure(problem: .badRequest, code: "BAD_ADDRESS") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(try await appCheck(renewed), forHTTPHeaderField: "X-Firebase-AppCheck")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        let (data, http): (Data, Int)
        do {
            (data, http) = try await send(request)
        } catch {
            try Task.checkCancellation()
            throw SignupFailure(problem: .noConnection, code: "NO_CONNECTION")
        }
        let answer = SignupContract.fields(data)
        guard (200..<300).contains(http) else { throw SignupContract.refusal(http: http, answer) }
        guard let answer else { throw SignupFailure(problem: .unavailable, code: "UNREADABLE_ANSWER", http: http) }
        return answer
    }
}

/// Its own connection to the signup server and to Telegram: nothing is kept on the phone, and no redirect is followed, since
/// it could carry a secret elsewhere.
final class PrivateSession: NSObject, URLSessionTaskDelegate {
    static let shared = PrivateSession()

    private lazy var session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.timeoutIntervalForResource = 30
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        return URLSession(configuration: settings, delegate: self, delegateQueue: nil)
    }()

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http.statusCode)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
