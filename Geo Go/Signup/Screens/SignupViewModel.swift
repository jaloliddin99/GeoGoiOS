import Combine
import Foundation

/// The new ways to sign up on the phone number page. Without a server for them, and whenever that does not offer them,
/// `methods` is empty.
@MainActor
final class SignupViewModel: ObservableObject {
    @Published private(set) var methods: [SignupMethod] = []
    @Published private(set) var busy: SignupMethod?
    @Published private(set) var signedInWith: SignupMethod?
    /// The key of a text for the passenger.
    @Published private(set) var message: String?

    private let signup = Signup.current
    private var signingIn: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var watching: AnyCancellable?
    private var ending: Task<Void, Error>?

    init() {
        guard let signup else { return }
        watching = signup.account.$profile.sink { [weak self] in self?.show($0) }
        Task {
            // If the session is over, the account has already dropped it.
            try? await signup.account.check()
        }
        loadOffer()
    }

    deinit { loading?.cancel() }

    private func show(_ profile: SignupProfile?) {
        signedInWith = profile?.method
        ending?.cancel()
        guard let profile, let account = signup?.account else { return }
        ending = Task {
            try await Task.sleep(for: .seconds(max(0, profile.expiresAt.timeIntervalSinceNow)))
            account.dropExpired()
        }
    }

    private func loadOffer() {
        guard let signup else { return }
        loading?.cancel()
        loading = Task { [weak self] in
            let offered = (try? await signup.account.offerOnceConnected())?.methods ?? []
            guard !Task.isCancelled else { return }
            self?.methods = SignupMethod.allCases.filter { offered.contains($0) && signup.supported.contains($0) }
        }
    }

    /// Opens the page of the provider. WhatsApp has a page of the app instead: `WhatsAppScreen`.
    func signIn(_ method: SignupMethod) {
        guard let signup, let provider = signup.providers.first(where: { $0.method == method }) else { return }
        signingIn?.cancel()
        busy = method
        message = nil
        signingIn = Task {
            var message: String?
            do {
                let challenge = try await signup.account.begin(method)
                try await signup.account.finish(challenge, try await provider.signIn(challenge.invitation))
            } catch let failed as SignupFailure {
                if failed.problem == .unavailable { loadOffer() }
                message = failed.problem.text
            } catch {
                // The passenger changed their mind.
            }
            guard !Task.isCancelled else { return }
            busy = nil
            self.message = message
        }
    }

    func signOut() {
        Task { await signup?.account.logout() }
    }
}

extension SignupProblem {
    /// The key of what the passenger is told.
    var text: String {
        switch self {
        case .noConnection: "signup_no_connection"
        case .tooMany: "signup_too_many"
        case .startAgain, .wrongCode, .signedOut: "signup_again"
        case .linkConflict: "signup_link_conflict"
        case .badRequest, .appNotTrusted, .notAllowed, .unavailable: "signup_failed"
        }
    }
}
