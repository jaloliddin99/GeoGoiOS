import SwiftUI

/// Number keys on the page itself, for an amount.
struct CustomKeyboardView: View {
    @Binding var inputText: String

    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: {
                            Group {
                                if key == "⌫" {
                                    Image(systemName: "delete.left").font(.system(size: 20, weight: .medium))
                                } else {
                                    Text(key).font(.system(size: 24, weight: .medium))
                                }
                            }
                            .foregroundStyle(Look.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                        }
                        .buttonStyle(PressedStyle())
                        .disabled(key.isEmpty)
                        .accessibilityHidden(key.isEmpty)
                    }
                }
            }
        }
    }

    private func press(_ key: String) {
        if key == "⌫" {
            inputText = String(inputText.dropLast())
        } else if inputText.count < 7, !(inputText.isEmpty && key == "0") {
            inputText.append(key)
        }
    }
}
