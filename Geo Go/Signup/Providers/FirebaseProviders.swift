#if DEBUG
import AuthenticationServices
import CryptoKit
import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import GoogleSignIn
import UIKit

/// App Check with a debug token. Firebase prints it to the Xcode console on the first request; it has to be added in the
/// Firebase console, once for each phone.
enum AppCheckTokens {
    /// Has to come before `FirebaseApp.configure()`.
    static func useDebugTokens() {
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
    }

    static func token(renewed: Bool) async throws -> String {
        do {
            return try await AppCheck.appCheck().token(forcingRefresh: renewed).token
        } catch {
            try Task.checkCancellation()
            throw SignupFailure(problem: .appNotTrusted, code: "NO_APP_CHECK_TOKEN")
        }
    }
}

/// Signs in to Firebase for the token that the server wants to see. The sign-in has to be younger than the attempt, so
/// Firebase never stays signed in: a renewed token of an older sign-in would keep its old time.
@MainActor
func firebaseProof(_ signInToProvider: () async throws -> AuthCredential) async throws -> SignupProof {
    let auth = Auth.auth()
    try? auth.signOut()
    defer { try? auth.signOut() }
    let credential = try await signInToProvider()
    do {
        return .idToken(try await auth.signIn(with: credential).user.getIDToken())
    } catch {
        try Task.checkCancellation()
        let failed = error as NSError
        if failed.domain == AuthErrors.domain, failed.code == AuthErrorCode.networkError.rawValue {
            throw SignupFailure(problem: .noConnection, code: "NO_CONNECTION")
        }
        throw SignupFailure(problem: .unavailable, code: "FIREBASE_\(failed.code)")
    }
}

/// A secret for one sign-in. The provider sees only its hash, and Firebase compares the two.
struct HashedNonce {
    let raw = TelegramRequests.base64Url(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    var hash: String { SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined() }
}

struct GoogleProvider: SignupProvider, OpensAddresses {
    let method = SignupMethod.google
    private let clientId: String

    /// Google's library stops the whole app when the address for the way back is not in the Info.plist.
    init?() {
        guard let clientId = FirebaseApp.app()?.options.clientID,
              Self.addresses.contains(clientId.split(separator: ".").reversed().joined(separator: ".")) else { return nil }
        self.clientId = clientId
    }

    private static var addresses: [String] {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
    }

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        try await firebaseProof {
            guard let page = UIApplication.shared.topController else {
                throw SignupFailure(problem: .unavailable, code: "NO_WINDOW")
            }
            let google = GIDSignIn.sharedInstance
            google.configuration = GIDConfiguration(clientID: clientId)
            defer { google.signOut() }
            do {
                let user = try await google.signIn(withPresenting: page).user
                guard let token = user.idToken?.tokenString else {
                    throw SignupFailure(problem: .unavailable, code: "NO_GOOGLE_TOKEN")
                }
                return GoogleAuthProvider.credential(withIDToken: token, accessToken: user.accessToken.tokenString)
            } catch let failed as GIDSignInError {
                if failed.code == .canceled { throw SignupCancelled() }
                throw SignupFailure(problem: .unavailable, code: "GOOGLE_\(failed.code.rawValue)")
            }
        }
    }

    func open(_ url: URL) -> Bool { GIDSignIn.sharedInstance.handle(url) }
}

struct AppleProvider: SignupProvider {
    let method = SignupMethod.apple

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        try await firebaseProof {
            let nonce = HashedNonce()
            let token = try await AppleSheet().token(nonce: nonce.hash)
            return OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce.raw, fullName: nil)
        }
    }
}

/// The system's sheet for Sign in with Apple. It asks for neither the name nor the e-mail.
@MainActor
private final class AppleSheet: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<String, Error>?

    func token(nonce: String) async throws -> String {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.nonce = nonce
        let sheet = ASAuthorizationController(authorizationRequests: [request])
        sheet.delegate = self
        sheet.presentationContextProvider = self
        // The sheet does not keep its delegate, but this function does until the answer is there.
        return try await withCheckedThrowingContinuation {
            continuation = $0
            sheet.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { UIApplication.shared.front }

    func authorizationController(
        controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        let token = (authorization.credential as? ASAuthorizationAppleIDCredential)?.identityToken
        if let text = token.flatMap({ String(data: $0, encoding: .utf8) }) {
            end(.success(text))
        } else {
            end(.failure(SignupFailure(problem: .unavailable, code: "NO_APPLE_TOKEN")))
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        let code = (error as? ASAuthorizationError)?.code
        if code == .canceled {
            end(.failure(SignupCancelled()))
        } else {
            end(.failure(SignupFailure(problem: .unavailable, code: "APPLE_\(code?.rawValue ?? 0)")))
        }
    }

    private func end(_ result: Result<String, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
#endif
