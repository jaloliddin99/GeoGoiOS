#if DEBUG
import AuthenticationServices
import UIKit

/// The page of a provider in a browser sheet that the system shows and that the app cannot look into.
@MainActor
final class WebPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?

    /// The answer at `address`. The app has to be linked with that host ("webcredentials" in its entitlements).
    static func answer(at address: ReturnAddress, from page: URL) async throws -> ReturnAddress.Answer {
        let url = try await WebPage().open(page, address)
        guard let answer = address.read(url) else { throw SignupFailure(problem: .unavailable, code: "WRONG_RETURN") }
        return answer
    }

    private func open(_ page: URL, _ address: ReturnAddress) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                continuation = $0
                let new = ASWebAuthenticationSession(
                    url: page, callback: .https(host: address.host, path: address.path)
                ) { [weak self] url, error in
                    Task { @MainActor in self?.end(url, error) }
                }
                new.presentationContextProvider = self
                session = new
                if !new.start() { end(nil, nil) }
            }
        } onCancel: {
            Task { @MainActor in
                self.session?.cancel()
                self.end(nil, CancellationError())
            }
        }
    }

    private func end(_ url: URL?, _ error: Error?) {
        let waiting = continuation
        continuation = nil
        session = nil
        if let url {
            waiting?.resume(returning: url)
        } else if error is CancellationError || (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
            waiting?.resume(throwing: SignupCancelled())
        } else {
            waiting?.resume(throwing: SignupFailure(problem: .unavailable, code: "BROWSER_FAILED"))
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { UIApplication.shared.front }
}

extension UIApplication {
    /// The window that the passenger looks at.
    var front: UIWindow {
        let windows = connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? UIWindow()
    }

    /// What a provider can put its own page on.
    var topController: UIViewController? {
        var top = front.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
#endif
