#if DEBUG
import Foundation

/// Instagram for professional accounts: the page that the server names, in the browser.
struct InstagramProvider: SignupProvider {
    let method = SignupMethod.instagram
    private let address: ReturnAddress

    init?(returnUrl: String?) {
        guard let returnUrl, let address = ReturnAddress(returnUrl) else { return nil }
        self.address = address
    }

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        guard let text = invitation.authorizeUrl, InstagramRules.isInstagram(text), let page = URL(string: text) else {
            throw SignupFailure(problem: .unavailable, code: "NO_INSTAGRAM_PAGE")
        }
        return try InstagramRules.proof(try await WebPage.answer(at: address, from: page), nonce: invitation.nonce)
    }
}
#endif
