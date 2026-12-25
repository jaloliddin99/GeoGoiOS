import SwiftUI

/// The shell of the login pages: a purple top with the logo and the step dots, and under it a white sheet with the page.
/// `bottom` stays at the foot of the sheet, above the keyboard. The system's own bar gives the way back.
struct AuthPage<Header: View, Content: View, Bottom: View>: View {
    /// Which of the three steps this is, from 0: name, number, code. Nil shows no dots.
    var step: Int?
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @ViewBuilder var bottom: Bottom

    private let sheet = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottom
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .background(Look.surface)
            }
            .background(Look.surface)
            .clipShape(sheet)
            .background { sheet.fill(Look.surface).ignoresSafeArea(edges: .bottom) }
            .padding(.top, 12)
        }
        .background(Look.brand.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { AuthLogo() }
            if let step {
                if #available(iOS 26, *) {
                    ToolbarItem(placement: .topBarTrailing) { StepDots(step: step) }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { StepDots(step: step) }
                }
            }
        }
        .toolbarBackground(Look.brand, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

extension AuthPage where Header == EmptyView {
    init(step: Int?, @ViewBuilder content: () -> Content, @ViewBuilder bottom: () -> Bottom) {
        self.init(step: step, header: { EmptyView() }, content: content, bottom: bottom)
    }
}

private struct AuthLogo: View {
    var body: some View {
        HStack(spacing: 8) {
            Image("logo")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .frame(width: 30, height: 30)
                .background(.white, in: .circle)
            Text(verbatim: "Geo Go")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Three short pills, the current step solid and the others faint.
private struct StepDots: View {
    let step: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index == step ? 1 : 0.35))
                    .frame(width: 16, height: 4)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

/// The title of a login page and the line that explains it.
struct AuthHeading: View {
    let title: String
    var text: String?
    var isCentered = false

    var body: some View {
        VStack(alignment: isCentered ? .center : .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Look.textPrimary)
            if let text {
                Text(text)
                    .font(.system(size: 16))
                    .foregroundStyle(Look.textSecondary)
            }
        }
        .multilineTextAlignment(isCentered ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
    }
}

/// The frame of a login field, with an icon in front and a purple outline while the field is being filled in.
struct AuthFieldFrame<Field: View>: View {
    let icon: String
    let isFocused: Bool
    @ViewBuilder var field: Field

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(isFocused ? Look.onBrandSoft : Look.textSecondary)
                .frame(width: 22)
            field
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Look.surfaceRaised, in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Look.brand, lineWidth: 1.5)
                .opacity(isFocused ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}
