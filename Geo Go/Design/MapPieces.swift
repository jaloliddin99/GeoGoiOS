import SwiftUI

// What the panels over the map and the sheets that open from them are made of.

extension Shape where Self == UnevenRoundedRectangle {
    /// The panel at the foot of the map: round at the top only.
    static var panel: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
    }
}

extension View {
    /// White with a soft shadow and a thin edge, for what floats over the map.
    func floating(in shape: some InsettableShape) -> some View {
        background {
            shape
                .fill(Look.surface)
                .shadow(color: Look.shadow.opacity(0.14), radius: 12, y: 4)
                .overlay { shape.strokeBorder(Look.outline, lineWidth: 1) }
        }
    }

    /// A panel at the foot of the map. Its height, without the strip under the home indicator, goes to `height`.
    func mapPanel(height: Binding<CGFloat>) -> some View {
        frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height.wrappedValue = $0 }
            .background { Color.clear.floating(in: .panel).ignoresSafeArea(edges: .bottom) }
    }

    /// A sheet that is as high as what is in it, or scrolls when the phone is too small.
    func fittedSheet() -> some View { modifier(FittedSheet()) }

    func sheetLook() -> some View {
        presentationDragIndicator(.hidden)
            .presentationCornerRadius(28)
            .presentationBackground(Look.surface)
    }

    /// The card that rows and fields are grouped in.
    func raisedCard() -> some View {
        background(Look.surfaceRaised, in: .rect(cornerRadius: 16))
    }
}

private struct FittedSheet: ViewModifier {
    @State private var height: CGFloat = 320

    func body(content: Self.Content) -> some View {
        VStack(spacing: 0) {
            SheetGrip()
            ScrollView {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 + SheetGrip.height }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents([.height(height)])
        .sheetLook()
    }
}

/// The small bar that shows a sheet can be dragged.
struct SheetGrip: View {
    static let height: CGFloat = 16

    var body: some View {
        Capsule()
            .fill(Look.outline)
            .frame(width: 36, height: 4)
            .padding(.top, 8)
            .frame(height: Self.height, alignment: .top)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

/// The title of a sheet with the button that closes it.
struct SheetHeader: View {
    let title: String
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Look.textPrimary)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(PressedStyle())
            .accessibilityLabel("close".localize())
            SheetTitle(title)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SheetTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(Look.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A round button that floats over the map.
struct CircleButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Look.textPrimary)
                .frame(width: 48, height: 48)
                .floating(in: .circle)
        }
        .buttonStyle(PressedStyle())
        .accessibilityLabel(label)
    }
}

/// An icon on a round tile.
struct IconTile: View {
    let icon: String
    var size: CGFloat = 40
    var fill = Look.surfaceRaised
    var tint = Look.textPrimary

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(fill, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A small label on another element, such as a count or a surcharge.
struct SmallTag: View {
    let text: String
    var fill = Look.brandSoft
    var tint = Look.onBrandSoft

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(fill, in: .rect(cornerRadius: 8))
    }
}

struct Hairline: View {
    var body: some View { Look.outline.frame(height: 1) }
}

/// Stands where something is still being loaded.
struct Skeleton: View {
    var cornerRadius: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Look.outline)
            .phaseAnimator([1, 0.45]) { block, opacity in block.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.7) }
            .accessibilityHidden(true)
    }
}

/// A row of a sheet: an icon, a title with a line under it, and something at the end.
struct SheetRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon { IconTile(icon: icon) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(Look.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(Look.textSecondary)
                }
            }
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

/// A one-line field to type in, in a frame that turns purple while it is being filled in.
struct SheetField: View {
    let hint: String
    @Binding var text: String

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Look.textDisabled))
            .font(.system(size: 16))
            .foregroundStyle(Look.textPrimary)
            .tint(Look.brand)
            .focused($isFocused)
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .raisedCard()
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Look.brand, lineWidth: 1.5)
                    .opacity(isFocused ? 1 : 0)
            }
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
    }
}

/// The number plate of a car.
struct NumberPlate: View {
    let number: String

    var body: some View {
        Text(number)
            .font(.system(size: 15, weight: .medium))
            .kerning(0.9)
            .foregroundStyle(Look.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Look.surface, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Look.outline, lineWidth: 1) }
    }
}
