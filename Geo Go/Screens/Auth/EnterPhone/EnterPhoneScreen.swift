//
//  EnterPhoneScreen.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 22/06/24.
//

import SwiftUI

struct EnterPhoneScreen: View {
    let username: String

    @StateObject private var viewModel = EnterPhoneViewModel()
    @StateObject private var signup = SignupViewModel()
    @State private var digits = Self.countryCode
    @State private var isFocused = false
    @State private var isAgreed = false
    @State private var document: Document?
    @State private var isWhatsAppOpen = false

    /// What the agreement sentence links to.
    private enum Document: String, Identifiable {
        case terms, privacy
        var id: Self { self }
    }

    private var phone: String { "+" + digits }

    private static var countryCode: String {
        PhoneFormat.code(country: UserDefaults.standard.string(forKey: Constants.residence))
    }

    var body: some View {
        AuthPage(step: 1) {
            SignupNotice(viewModel: signup)
            AuthHeading(title: "enter_your_phone".localize(), text: "we_send_code".localize())
            AuthFieldFrame(icon: "phone.fill", isFocused: isFocused) {
                PhoneField(digits: $digits, isFocused: $isFocused)
            }
            .padding(.top, 24)
            agreement
                .padding(.top, 20)
            SignupWays(viewModel: signup, isAgreed: isAgreed) { isWhatsAppOpen = true }
        } bottom: {
            PrimaryButton(title: "get_code".localize(), isLoading: viewModel.isLoading) {
                viewModel.submitRegistration(regRequest: RegistrationRequest(
                    confirmationType: Constants.CONFIRMATION_TYPE,
                    phone: phone,
                    info: ClientInfo(firstName: username)
                ))
            }
            .disabled(!PhoneFormat.isComplete(digits) || !isAgreed)
        }
        .navigationDestination(item: $viewModel.postData) { user in
            EnterCodeScreen(userId: user.id, phoneNumber: phone)
        }
        .navigationDestination(isPresented: $isWhatsAppOpen) { WhatsAppScreen(digits: WhatsAppViewModel.testPhone ?? digits) }
        .onChange(of: signup.methods) { _, methods in
            // The keyboard, which opens with the page, would hide them. Someone already typing keeps it.
            guard !methods.isEmpty, digits == Self.countryCode else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .sheet(item: $document) { document in
            TermsOfUseAndPPScreen(url: address(of: document))
        }
        .alert(item: $viewModel.alertItem) { alertItem in
            Alert(title: alertItem.title, message: alertItem.message, dismissButton: alertItem.dismissButton)
        }
    }

    private var agreement: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { isAgreed.toggle() } label: {
                Image(systemName: isAgreed ? "checkmark.square.fill" : "square")
                    .font(.system(size: 24))
                    .foregroundStyle(isAgreed ? Look.brand : Look.textSecondary)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: isAgreed)
            .accessibilityLabel(Text(sentence))
            .accessibilityAddTraits(isAgreed ? .isSelected : [])

            Text(sentence)
                .font(.system(size: 14))
                .foregroundStyle(Look.textSecondary)
                .tint(Look.onBrandSoft)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    document = Document(rawValue: url.absoluteString)
                    return .handled
                })
        }
    }

    /// The sentence, with its links to "terms" and "privacy" underlined.
    private var sentence: AttributedString {
        let text = "agreement_sentence".localize()
        guard var sentence = try? AttributedString(markdown: text) else { return AttributedString(text) }
        for run in sentence.runs where run.link != nil {
            sentence[run.range].underlineStyle = .single
            sentence[run.range].font = .system(size: 14, weight: .semibold)
        }
        return sentence
    }

    private func address(of document: Document) -> String {
        let site = UserDefaults.standard.string(forKey: Constants.userUrl) ?? "https://geogo.uz"
        return switch document {
        case .terms: termsOfUse(lang: DataHolder.lang, url: site)
        case .privacy: privacyPolicyUrl(lang: DataHolder.lang, url: site)
        }
    }
}

#Preview {
    NavigationStack { EnterPhoneScreen(username: "Tom") }
}
