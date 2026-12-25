import SwiftUI

/// The sign-up with a code from WhatsApp: first the number, then the code.
struct WhatsAppScreen: View {
    /// What was already typed on the phone page.
    @State var digits: String

    @StateObject private var viewModel = WhatsAppViewModel()
    @State private var isFocused = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let phone = viewModel.sentTo { codePage(phone) } else { phonePage }
        }
        // The phone page, which is below, shows that the passenger is signed in.
        .onChange(of: viewModel.isDone) { dismiss() }
    }

    private var phonePage: some View {
        AuthPage(step: nil) {
            AuthHeading(title: "whatsapp_title".localize(), text: "whatsapp_text".localize())
            AuthFieldFrame(icon: "phone.fill", isFocused: isFocused) {
                PhoneField(digits: $digits, isFocused: $isFocused)
            }
            .padding(.top, 24)
            if let problem = viewModel.problem { problemText(problem.text.localize()) }
        } bottom: {
            PrimaryButton(title: "whatsapp_get_code".localize(), isLoading: viewModel.isBusy) { viewModel.send(digits) }
                .disabled(!PhoneFormat.isComplete(digits))
        }
    }

    private func codePage(_ phone: String) -> some View {
        AuthPage(step: nil) {
            AuthHeading(
                title: "whatsapp_code_title".localize(),
                text: String(format: "whatsapp_sent".localize(), shown(phone)),
                isCentered: true
            )
            CodeField(
                code: $viewModel.code,
                isWrong: viewModel.problem == .wrongCode,
                attempts: viewModel.wrongCodes,
                length: WhatsAppViewModel.codeLength
            )
            .padding(.top, 24)
            if let code = viewModel.testCode {
                Text(verbatim: "TEST: \(code)")
                    .font(.system(size: 14))
                    .foregroundStyle(Look.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }
            if let problem = viewModel.problem { problemText(codeProblem(problem)) }
            resend
                .padding(.top, 20)
        } bottom: {
            PrimaryButton(title: "send".localize(), isLoading: viewModel.isBusy) { viewModel.confirm() }
                .disabled(viewModel.code.count < WhatsAppViewModel.codeLength || viewModel.problem == .startAgain)
        }
    }

    /// The number in groups, with spaces that keep it on one line.
    private func shown(_ phone: String) -> String {
        PhoneFormat.grouped(phone).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    private func codeProblem(_ problem: SignupProblem) -> String {
        switch problem {
        case .wrongCode: String(format: "whatsapp_wrong_code".localize(), viewModel.codesLeft)
        case .startAgain: "whatsapp_code_over".localize()
        default: problem.text.localize()
        }
    }

    private func problemText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Look.danger)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
    }

    /// How long until another code can be asked for, then the button for it.
    private var resend: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(viewModel.resendAt.timeIntervalSince(context.date).rounded(.up))
            Group {
                if left > 0 {
                    Text(verbatim: "code_not_arrived".localize() + String(format: " %02d:%02d", left / 60, left % 60))
                        .monospacedDigit()
                        .foregroundStyle(Look.textSecondary)
                } else {
                    Button { viewModel.resend() } label: {
                        Label("resend_code".localize(), systemImage: "arrow.clockwise")
                            .fontWeight(.medium)
                            .foregroundStyle(Look.onBrandSoft)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .background(Look.brandSoft, in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(PressedStyle())
                }
            }
            .font(.system(size: 14))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
        }
    }
}

#Preview {
    NavigationStack { WhatsAppScreen(digits: "998001234567") }
}
