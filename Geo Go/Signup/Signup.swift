import Foundation

/// A provider with a sign-in of its own.
@MainActor
protocol SignupProvider {
    var method: SignupMethod { get }

    /// Lets the passenger sign in, anew each time, and returns what proves it. Throws `SignupCancelled` when they change
    /// their mind and `SignupFailure` when it fails.
    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof
}

/// The new ways to sign up (docs/social-signup.md in the Android repository). Only a debug build that was given a server
/// has them, as long as that server is a test version.
@MainActor
final class Signup {
    static let current: Signup? = make()

    let account: SignupAccount
    let providers: [SignupProvider]
    let testMode: SignupTestMode?

    /// WhatsApp needs nothing of its own in the app: the passenger types the code.
    var supported: Set<SignupMethod> { Set(providers.map(\.method)).union([.whatsapp]) }

    private init(account: SignupAccount, providers: [SignupProvider], testMode: SignupTestMode?) {
        self.account = account
        self.providers = providers
        self.testMode = testMode
    }

    /// Has to come before Firebase starts.
    static func prepare() {
#if DEBUG
        if address != nil, !isTest { AppCheckTokens.useDebugTokens() }
#endif
    }

    /// Takes the addresses with which a provider brings the passenger back to the app.
    static func open(_ url: URL) {
#if DEBUG
        guard let current, !AppReturn.shared.take(url) else { return }
        for case let provider as OpensAddresses in current.providers where provider.open(url) { return }
#endif
    }

#if DEBUG
    /// The git-ignored file Ride/Secrets.plist, on the computer that builds the app.
    private static let settings: NSDictionary? =
        Bundle.main.url(forResource: "Secrets", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }

    private static let address = setting("SignupApiBaseUrl").flatMap { SignupAddress($0, isTest: isTest) }

    private static var isTest: Bool { isOn("SignupTestMode") }

    private static func log(_ line: String) { print("Signup:", line) }

    private static func setting(_ name: String) -> String? { SignupContract.text(settings?[name]) }

    private static func isOn(_ name: String) -> Bool { settings?[name] as? Bool == true }
#endif

    private static func make() -> Signup? {
#if DEBUG
        guard let address else { return nil }
        let testMode = !isTest ? nil : TestMode(
            address: address, send: PrivateSession.shared.send, store: DefaultsTestSessionStore(), now: { .now }, log: log
        )
        let api = SignupApi(
            address: address,
            appCheck: { renewed in
                if let testMode { return try await testMode.token(renewed: renewed) }
                return try await AppCheckTokens.token(renewed: renewed)
            },
            send: PrivateSession.shared.send,
            log: log
        )
        let account = SignupAccount(
            api: api,
            testMode: testMode,
            store: KeychainProfileStore(),
            now: { .now },
            // Unlike the uptime of the process it goes on while the phone sleeps.
            uptime: { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
        )
        // Nothing of Firebase or of a real provider is touched then.
        if let testMode {
            let made = SignupMethod.allCases.filter { $0 != .whatsapp }.map { TestProvider(method: $0, testMode: testMode) }
            return Signup(account: account, providers: made, testMode: testMode)
        }
        let providers: [SignupProvider?] = [
            isOn("SignupGoogle") ? GoogleProvider() : nil,
            isOn("SignupApple") ? AppleProvider() : nil,
            facebook,
            TelegramProvider(clientId: setting("SignupTelegramClientId"), returnUrl: setting("SignupTelegramReturnUrl")),
            InstagramProvider(returnUrl: setting("SignupInstagramReturnUrl")),
        ]
        return Signup(account: account, providers: providers.compactMap { $0 }, testMode: nil)
#else
        return nil
#endif
    }

#if DEBUG
    /// Facebook's library is added to the project when there is a Facebook app to use it with.
    private static var facebook: SignupProvider? {
#if canImport(FacebookLogin)
        return FacebookProvider(appId: setting("SignupFacebookAppId"), clientToken: setting("SignupFacebookClientToken"))
#else
        return nil
#endif
    }
#endif
}
