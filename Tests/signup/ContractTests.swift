import Foundation

private func json(_ text: String) -> SignupContract.Fields { SignupContract.fields(Data(text.utf8))! }

func contractTests() {
    let challenge = SignupContract.challenge(
        .google, json(#"{"challengeId":"i","challengeSecret":"s3cret","nonce":"n","expiresIn":300}"#)
    )!

    // The bodies carry exactly the fields of the guide.
    check("start", SignupContract.startBody(.google, phone: nil), ["provider": "google"])
    check("start WhatsApp", SignupContract.startBody(.whatsapp, phone: "998001234567"), ["provider": "whatsapp", "phone": "+998001234567"])
    let both = ["challengeId": "i", "challengeSecret": "s3cret"]
    check("finish token", SignupContract.finishBody(challenge, .idToken("t")), both.merging(["idToken": "t"]) { $1 })
    check("finish code", SignupContract.finishBody(challenge, .code("012345")), both.merging(["code": "012345"]) { $1 })
    check("finish state", SignupContract.finishBody(challenge, .codeAndState(code: "c", state: "n")), both.merging(["code": "c", "state": "n"]) { $1 })

    // Ways that the app does not know are left out.
    let offer = SignupContract.offer(json(#"{"providers":["google","vk",{"id":"apple"}]}"#))
    check("offer", offer, SignupOffer(methods: [.google], canLinkPhone: false))
    check("no offer", SignupContract.offer(json(#"{"error":"X"}"#)), nil)

    let errors: [(SignupProblem, Int, [String])] = [
        (.badRequest, 400, ["INVALID_REQUEST", "UNKNOWN_PROVIDER", "BODY_TOO_LARGE", "JSON_REQUIRED"]),
        (.appNotTrusted, 401, ["INVALID_APP", "TEST_SESSION_REQUIRED"]),
        (.signedOut, 401, ["SESSION_REQUIRED"]),
        (.startAgain, 409, ["CHALLENGE_INVALID", "PROOF_REPLAY", "ALREADY_USED", "TEST_PROOF_REQUIRED"]),
        (.wrongCode, 401, ["INVALID_PROOF"]),
        (.notAllowed, 403, ["APP_NOT_ALLOWED", "PROXY_REQUIRED", "FORBIDDEN"]),
        (.linkConflict, 409, ["LINK_CONFLICT"]),
        (.tooMany, 429, ["RATE_LIMIT"]),
        (.unavailable, 503, ["PROVIDER_DISABLED", "PROVIDER_UNAVAILABLE", "HIVE_LINK_DISABLED", "UNAVAILABLE"]),
    ]
    for (problem, http, names) in errors {
        for name in names { check(name, SignupContract.refusal(http: http, ["error": name]).problem, problem) }
    }
    check("429 without a name", SignupContract.refusal(http: 429, nil).problem, .tooMany)
    check("502 without a name", SignupContract.refusal(http: 502, nil).problem, .unavailable)
    // Something else in the place of the name does not get into the log.
    check("strange name", SignupContract.refusal(http: 400, ["error": "bad phone +998001234567"]).code, "HTTP_400")

    // Secrets do not show when printed.
    let profile = SignupContract.profile(.google, json(#"{"profileId":"p","accessToken":"t0ken","expiresIn":900}"#), now: .now)!
    var dumped = ""
    dump(challenge, to: &dumped)
    dump(profile, to: &dumped)
    dump(SignupProof.idToken("t0ken"), to: &dumped)
    let printed = "\(challenge) \(profile) \(SignupProof.idToken("t0ken")) \(String(reflecting: profile)) \(dumped)"
    check("secrets", printed.contains("s3cret") || printed.contains("t0ken"), false)

    check("address", SignupAddress("https://signup.example/")?.url("start")?.absoluteString, "https://signup.example/v1/client/signup/start")
    check("address with a port", SignupAddress("https://192.168.1.5:8443") == nil, false)
    for bad in [
        "", "http://signup.example", "https://uz.geogo.io", "https://R6.geogo.io:443/x", "https://uz.geogo.io.",
        "https://a:b@signup.example", "https://signup.example?x=1",
    ] { check("address \(bad)", SignupAddress(bad) == nil, true) }
    // The test server lives on a live host, so that is allowed for the test mode alone.
    check(
        "test address", SignupAddress("https://uz.geogo.io/v1/client/signup/", isTest: true)?.url("start")?.absoluteString,
        "https://uz.geogo.io/v1/client/signup/start"
    )
    check("other live host", SignupAddress("https://r6.geogo.io", isTest: true) == nil, true)
    check("test without https", SignupAddress("http://uz.geogo.io", isTest: true) == nil, true)

    check("profile without a token", SignupContract.profile(.google, json(#"{"profileId":"p","expiresIn":900}"#), now: .now), nil)
    check("challenge without a secret", SignupContract.challenge(.google, json(#"{"challengeId":"i"}"#)) == nil, true)
    check("page of a proxy", SignupContract.fields(Data("<html>".utf8)) == nil, true)
}
