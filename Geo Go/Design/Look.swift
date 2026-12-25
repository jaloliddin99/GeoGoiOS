import SwiftUI

/// The app's colours, named by what they are for. The values are those of the Android app's light theme.
enum Look {
    /// The one main action of a screen, and what is selected. Text on it is white.
    static let brand = Color.main
    /// A quiet tint of the brand, and the text and icons that sit on it.
    static let brandSoft = Color(hex: "ECECFF")
    static let onBrandSoft = Color(hex: "4141E0")

    /// Sheets and cards, and the fields and chips that sit on them.
    static let surface = Color.white
    static let surfaceRaised = Color(hex: "F1F2F6")
    /// Thin lines: around what floats over the map, and between rows.
    static let outline = Color(hex: "E4E6EC")
    static let shadow = Color(hex: "1B1F3B")
    /// Over the map while something else has the passenger's attention.
    static let scrim = Color.black.opacity(0.45)

    static let textPrimary = Color(hex: "15161A")
    static let textSecondary = Color(hex: "6A6F7D")
    /// Hints, and anything switched off.
    static let textDisabled = Color(hex: "A6ABB8")

    static let success = Color(hex: "17A66A")
    static let danger = Color(hex: "E5484D")
    static let dangerSoft = Color(hex: "FDECEC")
    static let warning = Color(hex: "E99A0C")
    static let star = Color(hex: "F5B400")
}

/// The main action of a screen. While `isLoading` it shows a spinner and takes no taps.
struct PrimaryButton: View {
    let title: String
    var isLoading = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isLoading ? 0 : 1)
                if isLoading { ProgressView().tint(.white) }
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(isEnabled ? .white : Look.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(isEnabled ? Look.brand : Look.surfaceRaised, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(PressedStyle())
        .allowsHitTesting(!isLoading)
        .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// Unlike the system's plain style it leaves the colours of a switched-off button as they are.
struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A button beside or below the main one, by what it is for.
struct SoftButton: View {
    enum Kind { case secondary, quiet, danger }

    let title: String
    var kind = Kind.quiet
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isLoading ? 0 : 1)
                if isLoading { ProgressView().tint(text) }
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(fill, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(PressedStyle())
        .allowsHitTesting(!isLoading)
    }

    private var fill: Color {
        switch kind {
            case .secondary: Look.brandSoft
            case .quiet: Look.surfaceRaised
            case .danger: Look.dangerSoft
        }
    }

    private var text: Color {
        switch kind {
            case .secondary: Look.onBrandSoft
            case .quiet: Look.textPrimary
            case .danger: Look.danger
        }
    }
}
