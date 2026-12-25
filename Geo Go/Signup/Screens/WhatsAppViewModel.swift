import Foundation

/// The sign-up with a code from WhatsApp.
@MainActor
final class WhatsAppViewModel: ObservableObject {
    static let codeLength = 6

    /// Nil until a code is on its way; the page asks for the number until then.
    @Published private(set) var sentTo: String?
    @Published var code = "" {
        didSet { if code != oldValue { problem = nil } }
    }
    @Published private(set) var isBusy = false
    @Published private(set) var problem: SignupProblem?
    /// How often a wrong code can still be corrected.
    @Published private(set) var codesLeft = 0
    /// Goes up with each wrong code, and the boxes shake.
    @Published private(set) var wrongCodes = 0
    /// When another code can be asked for.
    @Published private(set) var resendAt = Date.now
    @Published private(set) var isDone = false
    /// Only from a test server, which sends no message.
    @Published private(set) var testCode: String?

    /// The number to use instead of the passenger's own; nil but for a test server.
    static var testPhone: String? { Signup.current?.testMode?.phone }

    private let account = Signup.current?.account
    private var challenge: SignupChallenge?

    /// Sends a code to `phone`, digits with the country code. A new code ends the one before it.
    func send(_ phone: String) {
        let phone = Self.testPhone ?? phone
        work { account in
            let challenge = try await account.begin(.whatsapp, phone: phone)
            self.challenge = challenge
            self.testCode = Signup.current?.testMode?.code(challenge.invitation)
            self.code = ""
            self.sentTo = phone
            self.resendAt = .now + account.whatsAppWait(phone)
        }
    }

    func resend() {
        if let sentTo { send(sentTo) }
    }

    func confirm() {
        guard let challenge else { return }
        work { account in
            do {
                try await account.finish(challenge, .code(self.code))
                self.isDone = true
            } catch let failed as SignupFailure where failed.problem == .wrongCode {
                self.codesLeft = account.codesLeft(challenge)
                self.wrongCodes += 1
                throw failed
            }
        }
    }

    private func work(_ action: @escaping @MainActor (SignupAccount) async throws -> Void) {
        guard let account, !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            do {
                try await action(account)
            } catch {
                problem = (error as? SignupFailure)?.problem
            }
            isBusy = false
        }
    }
}
