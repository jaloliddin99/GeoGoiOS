#if DEBUG
import Foundation

/// Log In With Telegram: the Telegram app if the phone has it, the browser if not.
struct TelegramProvider: SignupProvider {
    let method = SignupMethod.telegram
    private let address: ReturnAddress
    private let requests: TelegramRequests

    /// Nil unless the build was given both.
    init?(clientId: String?, returnUrl: String?) {
        guard let clientId, let returnUrl, let address = ReturnAddress(returnUrl) else { return nil }
        self.address = address
        requests = TelegramRequests(clientId: clientId, returnUrl: returnUrl, send: PrivateSession.shared.send)
    }

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        let login = try requests.newLogin(nonce: invitation.nonce)
        return .idToken(try await requests.idToken(login, code: try await answer(login).code()))
    }

    private func answer(_ login: TelegramRequests.Login) async throws -> ReturnAddress.Answer {
        if let link = await requests.appLink(login), let answer = try await AppReturn.shared.answer(at: address, after: link) {
            return answer
        }
        try Task.checkCancellation()
        guard let page = requests.page(login) else { throw SignupFailure(problem: .badRequest, code: "BAD_ADDRESS") }
        return try await WebPage.answer(at: address, from: page)
    }
}
#endif
