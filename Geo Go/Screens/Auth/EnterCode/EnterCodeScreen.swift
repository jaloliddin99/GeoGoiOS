//  EnterCodeScreen.swift
//  Geo Go
//
//  Created by macbook pro on 27/06/24.
//
import Lottie
import SwiftUI

/// The code from the SMS. Once it is right the login is saved, and the app shows the map by itself.
struct EnterCodeScreen: View {
    let userId: Int
    let phoneNumber: String

    @StateObject private var viewModel = EnterCodeViewModel()
    @State private var code = ""
    @State private var resendAt = Date.now + Self.wait
    @State private var isAskingToLeave = false
    @Environment(\.dismiss) private var dismiss

    /// How long the passenger waits before asking for another SMS.
    private static let wait: TimeInterval = 120
    private static let codeLength = 4

    var body: some View {
        AuthPage(step: 2) {
            LottieView(animation: .named("loading_sms"))
                .looping()
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            AuthHeading(
                title: "enter_sms_code".localize(),
                text: String(format: "sms_code_sent".localize(), shownNumber),
                isCentered: true
            )
            .padding(.top, 8)
            CodeField(code: $code, isWrong: viewModel.isWrong, attempts: viewModel.wrongAttempts, length: Self.codeLength)
                .padding(.top, 20)
            Text("wrong_code".localize())
                .font(.system(size: 14))
                .foregroundStyle(Look.danger)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .opacity(viewModel.isWrong ? 1 : 0)
            resend
        } bottom: {
            PrimaryButton(title: "send".localize(), isLoading: viewModel.isLoading) {
                viewModel.confirm(id: String(userId), code: code, phone: phoneNumber)
            }
            .disabled(code.count < Self.codeLength)
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { isAskingToLeave = true } label: { Image(systemName: "chevron.left") }
                    .tint(.white)
            }
        }
        .onChange(of: code) { viewModel.isWrong = false }
        .alert("cancel_sms".localize(), isPresented: $isAskingToLeave) {
            Button("yes".localize(), role: .destructive) { dismiss() }
            Button("no".localize(), role: .cancel) {}
        }
        .alert(item: $viewModel.alertItem) { alertItem in
            Alert(title: alertItem.title, message: alertItem.message, dismissButton: alertItem.dismissButton)
        }
        .onAppear {
            UserDefaults.standard.setValue(phoneNumber, forKey: Constants.USER_PHONE)
        }
    }

    /// The number in groups, with spaces that keep it on one line.
    private var shownNumber: String {
        PhoneFormat.grouped(PhoneFormat.digits(phoneNumber)).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// How long until another SMS can be asked for, then the button for it.
    private var resend: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(resendAt.timeIntervalSince(context.date).rounded(.up))
            HStack(spacing: 8) {
                if left > 0 {
                    Text("code_not_arrived".localize())
                        .foregroundStyle(Look.textSecondary)
                    Text(String(format: "%02d:%02d", left / 60, left % 60))
                        .monospacedDigit()
                        .foregroundStyle(Look.onBrandSoft)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Look.brandSoft, in: .rect(cornerRadius: 8))
                } else {
                    Button {
                        viewModel.resend(id: String(userId))
                        resendAt = .now + Self.wait
                    } label: {
                        Label("resend_code".localize(), systemImage: "arrow.clockwise")
                            .fontWeight(.medium)
                            .foregroundStyle(Look.onBrandSoft)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .background(Look.brandSoft, in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 14))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
        }
    }
}

/// The boxes of the code. One unseen field over them takes what is typed, or what iOS reads from the SMS.
struct CodeField: View {
    @Binding var code: String
    let isWrong: Bool
    /// Each time this goes up the boxes shake.
    let attempts: Int
    let length: Int

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: length > 4 ? 8 : 12) {
            ForEach(0..<length, id: \.self) { box($0) }
        }
        .frame(maxWidth: 320)
        .overlay {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFocused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture { isFocused = true }
        }
        .modifier(Shake(count: CGFloat(attempts)))
        .animation(.linear(duration: 0.3), value: attempts)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.error, trigger: attempts)
        .onChange(of: code) { _, typed in
            let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(length))
            if digits != typed { code = digits }
        }
        .onAppear { isFocused = true }
    }

    private func box(_ index: Int) -> some View {
        let digits = Array(code)
        let isNext = isFocused && index == min(digits.count, length - 1)
        let shape = RoundedRectangle(cornerRadius: 14)
        return Text(index < digits.count ? String(digits[index]) : "")
            .font(.system(size: 26, weight: .bold).monospacedDigit())
            .foregroundStyle(Look.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(isWrong ? Look.dangerSoft : index < digits.count ? Look.brandSoft : Look.surfaceRaised, in: shape)
            .overlay { shape.strokeBorder(isWrong ? Look.danger : isNext ? Look.brand : .clear, lineWidth: 1.5) }
    }

    private struct Shake: GeometryEffect {
        var count: CGFloat
        var animatableData: CGFloat {
            get { count }
            set { count = newValue }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: 10 * sin(count * .pi * 6), y: 0))
        }
    }
}

#Preview {
    NavigationStack { EnterCodeScreen(userId: 12, phoneNumber: "+998001234567") }
}
