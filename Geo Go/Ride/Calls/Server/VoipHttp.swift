import Foundation

struct VoipReply {
    let status: Int
    var body: Data?
    /// From the `Date` header.
    var serverNowMs: Int64?

    var isSuccess: Bool { (200..<300).contains(status) }
}

/// Throws when no response arrived. Any HTTP status is a reply, not an error.
@MainActor
protocol VoipHttp {
    func send(_ request: URLRequest) async throws -> VoipReply
}

/// Its own session, and not `NetworkService`: these replies carry a bearer token and a SIP password. Nothing is cached,
/// stored or printed here.
@MainActor
final class VoipHttpClient: VoipHttp {
    private let session: URLSession
    private let redirects = RedirectRefuser()

    init(timeoutSeconds: TimeInterval = 12) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> VoipReply {
        guard request.url?.scheme?.lowercased() == "https" else { throw URLError(.unsupportedURL) }
        let (data, response) = try await session.data(for: request, delegate: redirects)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return VoipReply(status: http.statusCode, body: data,
                         serverNowMs: VoipContract.httpDateMs(http.value(forHTTPHeaderField: "Date")))
    }
}

/// A redirect would send the bearer token somewhere else, so the 3xx itself is the reply.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The call server's requests, guide R6.
@MainActor
struct VoipApi {
    let endpoints: VoipEndpoints
    let http: VoipHttp

    func post(_ url: URL, _ fields: [String: String], bearer: String? = nil, key: String? = nil) async throws -> VoipReply {
        // Sorted, so that a repeated request carries the very same bytes.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var request = makeRequest("POST", url, bearer: bearer)
        request.httpBody = try encoder.encode(fields)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        return try await http.send(request)
    }

    /// Reading a status never calls anybody.
    func get(_ url: URL, bearer: String) async throws -> VoipReply {
        try await http.send(makeRequest("GET", url, bearer: bearer))
    }

    func delete(_ url: URL, bearer: String) async throws -> VoipReply {
        try await http.send(makeRequest("DELETE", url, bearer: bearer))
    }

    private func makeRequest(_ method: String, _ url: URL, bearer: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        return request
    }
}
