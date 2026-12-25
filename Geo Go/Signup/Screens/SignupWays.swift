import SwiftUI

/// "Signed in with Google. Confirm your phone number…"; nothing without a profile.
struct SignupNotice: View {
    @ObservedObject var viewModel: SignupViewModel

    var body: some View {
        if let method = viewModel.signedInWith {
            SignedInCard(method: method) { viewModel.signOut() }
                .padding(.bottom, 24)
        }
    }
}

/// The other ways to sign up, under the phone number. Nothing at all while there are none. They work once the agreement is
/// ticked, as the main button does.
struct SignupWays: View {
    @ObservedObject var viewModel: SignupViewModel
    let isAgreed: Bool
    let openWhatsApp: () -> Void

    var body: some View {
        if viewModel.signedInWith == nil, !viewModel.methods.isEmpty {
            SignupButtons(
                methods: viewModel.methods,
                busy: viewModel.busy,
                message: viewModel.message
            ) { method in
                if method == .whatsapp { openWhatsApp() } else { viewModel.signIn(method) }
            }
            .disabled(!isAgreed)
            .padding(.top, 28)
        }
    }
}

private struct SignupButtons: View {
    let methods: [SignupMethod]
    let busy: SignupMethod?
    let message: String?
    let choose: (SignupMethod) -> Void

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible())]

    var body: some View {
        VStack(spacing: 8) {
            Text("signup_or".localize())
                .foregroundStyle(Look.textSecondary)
                .padding(.bottom, 4)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(methods.filter { $0 != .instagram }, id: \.self, content: button)
            }
            // Instagram has a long name, so it gets a row of its own.
            if methods.contains(.instagram) { button(.instagram) }
            if let message {
                Text(message.localize())
                    .foregroundStyle(Look.danger)
                    .padding(.top, 4)
            }
        }
        .font(.system(size: 14))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func button(_ method: SignupMethod) -> some View {
        WayButton(method: method, isLoading: busy == method) { choose(method) }
    }
}

private struct WayButton: View {
    let method: SignupMethod
    let isLoading: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 8) {
                    icon.frame(width: 20, height: 20)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .opacity(isLoading ? 0 : 1)
                if isLoading { ProgressView().tint(Look.textPrimary) }
            }
            .foregroundStyle(Look.textPrimary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Look.surfaceRaised, in: .rect(cornerRadius: 16))
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressedStyle())
        .allowsHitTesting(!isLoading)
    }

    /// Instagram works for professional accounts only, and the button says so.
    private var title: String { method == .instagram ? "signup_instagram".localize() : method.brand }

    @ViewBuilder private var icon: some View {
        if method == .apple {
            Image(systemName: "applelogo").font(.system(size: 18))
        } else {
            Image("brand_\(method.rawValue)").resizable().scaledToFit()
        }
    }
}

private struct SignedInCard: View {
    let method: SignupMethod
    let signOut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "signup_done".localize(), method.brand))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Look.textPrimary)
            Text("signup_confirm_phone".localize())
                .font(.system(size: 14))
                .foregroundStyle(Look.textSecondary)
            Button(action: signOut) {
                Text("signup_out".localize())
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Look.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Look.surface, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(PressedStyle())
            .padding(.top, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.surfaceRaised, in: .rect(cornerRadius: 16))
    }
}

private extension SignupMethod {
    /// Names of companies are the same in every language.
    var brand: String {
        switch self {
        case .google: "Google"
        case .apple: "Apple"
        case .facebook: "Facebook"
        case .telegram: "Telegram"
        case .whatsapp: "WhatsApp"
        case .instagram: "Instagram"
        }
    }
}

#Preview {
    VStack(spacing: 24) {
        SignedInCard(method: .google) {}
        SignupButtons(methods: SignupMethod.allCases, busy: .google, message: "signup_no_connection") { _ in }
        SignupButtons(methods: SignupMethod.allCases, busy: nil, message: nil) { _ in }.disabled(true)
    }
    .padding(24)
}
