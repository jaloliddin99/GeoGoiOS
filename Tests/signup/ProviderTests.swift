import Foundation

private let address = ReturnAddress("https://login.example/return")!

private func read(_ text: String) -> ReturnAddress.Answer? { address.read(URL(string: text)!) }

private func instagram(_ query: String, nonce: String = "n") async -> String? {
    await errorName { _ = try InstagramRules.proof(read("https://login.example/return?\(query)")!, nonce: nonce) }
}

private func token(_ payload: String) -> String { "h.\(TelegramRequests.base64Url(Data(payload.utf8))).s" }

private func telegram(_ http: Int, _ answer: String, asked: @escaping (URLRequest) -> Void = { _ in }) -> TelegramRequests {
    TelegramRequests(clientId: "42", returnUrl: "https://app42-login.tg.dev") {
        asked($0)
        return (Data(answer.utf8), http)
    }
}

private func parameters(_ url: URL?) -> [String: String] {
    let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: true)?.queryItems } ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
}

func providerTests() async {
    check("return address", read("https://login.example/return?code=c&state=n#_")?.state, "n")
    for bad in [
        "http://login.example/return?code=c", "https://login.example/return/?code=c",
        "https://login.example.evil.example/return?code=c", "https://login.example/other?code=c",
        "https://login.example:444/return?code=c", "https://a@login.example/return?code=c", "geogo://return?code=c",
    ] { check("return address \(bad)", read(bad) == nil, true) }
    check("http", ReturnAddress("http://login.example/return") == nil, true)
    check("no address", ReturnAddress("") == nil, true)
    // The address of Telegram has no path, and the system may add a "/".
    check("no path", ReturnAddress("https://app42-login.tg.dev")?.read(URL(string: "https://app42-login.tg.dev/?code=c")!) == nil, false)

    // An answer counts for its own attempt only. Instagram adds "#_", which is not part of the code.
    if case .codeAndState(let code, let state)? = try? InstagramRules.proof(read("https://login.example/return?code=c&state=n#_")!, nonce: "n") {
        check("code and state", [code, state], ["c", "n"])
    } else {
        check("Instagram proof", false, true)
    }
    check("other state", await instagram("code=c&state=other"), "STATE_MISMATCH")
    check("no state", await instagram("code=c"), "STATE_MISMATCH")
    check("no nonce", await instagram("code=c&state=", nonce: ""), "STATE_MISMATCH")
    check("said no", await instagram("error=access_denied&error_reason=user_denied&state=n"), "cancelled")
    check("error", await instagram("error=server_error&state=n"), "NO_CODE")

    check("Instagram's page", InstagramRules.isInstagram("https://www.instagram.com/oauth/authorize?client_id=1"), true)
    for bad in ["http://www.instagram.com/", "https://instagram.com.evil.example/", "https://evilinstagram.com/", "tg://x"] {
        check("page \(bad)", InstagramRules.isInstagram(bad), false)
    }
    await telegramTests()
}

private func telegramTests() async {
    var asked: [URLRequest] = []
    let requests = telegram(200, #"{"url":"tg://resolve?x=1"}"#) { asked.append($0) }
    guard let login = try? requests.newLogin(nonce: "n") else { return check("login", false, true) }
    check("no nonce", await errorName { _ = try requests.newLogin(nonce: "") }, "NO_NONCE")
    check("link", await requests.appLink(login)?.absoluteString, "tg://resolve?x=1")
    for url in [asked.first?.url, requests.page(login)] {
        let sent = parameters(url)
        check("host", url?.host, "oauth.telegram.org")
        check("nonce", sent["nonce"], "n")
        check("client", sent["client_id"], "42")
        check("return", sent["redirect_uri"], "https://app42-login.tg.dev")
        check("method", sent["code_challenge_method"], "S256")
        check("challenge", sent["code_challenge"]?.count, 43)
        check("the verifier stays here", url?.absoluteString.contains(login.verifier), false)
    }
    check("no foreign links", await telegram(200, #"{"url":"https://evil.example"}"#).appLink(login) == nil, true)
    check("the browser has to do", await telegram(500, "").appLink(login) == nil, true)

    let good = token(#"{"nonce":"n"}"#)
    var form = ""
    let answers = telegram(200, #"{"id_token":"\#(good)"}"#) { form = String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
    check("token", try? await answers.idToken(login, code: "c+/="), good)
    check("form", form.contains("code_verifier=\(login.verifier)") && form.contains("code=c%2B%2F%3D"), true)
    let without = telegram(200, #"{"id_token":"\#(token(#"{"sub":"1"}"#))"}"#)
    check("token without the nonce", await errorName { _ = try await without.idToken(login, code: "c") }, "NONCE_MISSING")
    check("no token", await errorName { _ = try await telegram(400, "{}").idToken(login, code: "c") }, "NO_TELEGRAM_TOKEN")
}
