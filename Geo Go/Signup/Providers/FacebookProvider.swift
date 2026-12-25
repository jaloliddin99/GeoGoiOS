#if DEBUG && canImport(FacebookLogin)
import FacebookCore
import FacebookLogin
import FirebaseAuth
import UIKit

/// Facebook's "Limited Login": it proves who the passenger is and gives Facebook nothing to follow them with.
struct FacebookProvider: SignupProvider, OpensAddresses {
    let method = SignupMethod.facebook
    private let appId: String

    /// Nil unless the build was given both. Facebook comes back to the address "fb" + the app id.
    init?(appId: String?, clientToken: String?) {
        guard let appId, let clientToken else { return nil }
        self.appId = appId
        Settings.shared.appID = appId
        Settings.shared.clientToken = clientToken
        Settings.shared.isAutoLogAppEventsEnabled = false
        Settings.shared.isAdvertiserIDCollectionEnabled = false
    }

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        ApplicationDelegate.shared.initializeSDK()
        let manager = LoginManager()
        // Otherwise Facebook goes on with the account of the last time.
        manager.logOut()
        defer { manager.logOut() }
        return try await firebaseProof {
            let nonce = HashedNonce()
            let token = try await token(manager, nonce: nonce.hash)
            return OAuthProvider.credential(providerID: .facebook, idToken: token, rawNonce: nonce.raw)
        }
    }

    private func token(_ manager: LoginManager, nonce: String) async throws -> String {
        let settings = LoginConfiguration(permissions: ["public_profile"], tracking: .limited, nonce: nonce, messengerPageId: nil)
        return try await withCheckedThrowingContinuation { continuation in
            manager.logIn(viewController: UIApplication.shared.topController, configuration: settings) { result in
                switch result {
                case .success:
                    if let token = AuthenticationToken.current?.tokenString {
                        continuation.resume(returning: token)
                    } else {
                        continuation.resume(throwing: SignupFailure(problem: .unavailable, code: "NO_FACEBOOK_TOKEN"))
                    }
                case .cancelled:
                    continuation.resume(throwing: SignupCancelled())
                case .failed:
                    continuation.resume(throwing: SignupFailure(problem: .unavailable, code: "FACEBOOK_FAILED"))
                }
            }
        }
    }

    func open(_ url: URL) -> Bool {
        guard url.scheme == "fb" + appId else { return false }
        return ApplicationDelegate.shared.application(UIApplication.shared, open: url, options: [:])
    }
}
#endif
