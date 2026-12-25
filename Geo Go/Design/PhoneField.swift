import SwiftUI
import UIKit

/// A field for a phone number that groups the digits while they are typed and leaves the cursor at the same digit.
struct PhoneField: UIViewRepresentable {
    /// Digits only, with the country code.
    @Binding var digits: String
    @Binding var isFocused: Bool
    /// Whether the keyboard opens with the page. It does not where another field comes first.
    var isFirst = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = isFirst ? FocusingField() : UITextField()
        field.delegate = context.coordinator
        field.keyboardType = .phonePad
        field.textContentType = .telephoneNumber
        field.font = .monospacedDigitSystemFont(ofSize: 18, weight: .medium)
        field.textColor = UIColor(Look.textPrimary)
        field.tintColor = UIColor(Look.brand)
        field.text = PhoneFormat.grouped(digits)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        let text = PhoneFormat.grouped(digits)
        if field.text != text { field.text = text }
    }

    /// Opens the keyboard when its page appears.
    private final class FocusingField: UITextField {
        private var hasAppeared = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !hasAppeared else { return }
            hasAppeared = true
            DispatchQueue.main.async { self.becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PhoneField

        init(_ parent: PhoneField) { self.parent = parent }

        func textFieldDidBeginEditing(_ field: UITextField) { parent.isFocused = true }
        func textFieldDidEndEditing(_ field: UITextField) { parent.isFocused = false }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString typed: String) -> Bool {
            let old = (field.text ?? "") as NSString
            var range = range
            // Deleting a gap deletes the digit before it, or the cursor would never get past.
            if typed.isEmpty, range.length == 1, old.substring(with: range) == " ", range.location > 0 {
                range = NSRange(location: range.location - 1, length: 2)
            }
            let new = PhoneFormat.digits(old.replacingCharacters(in: range, with: typed))
            let text = PhoneFormat.grouped(new)
            let after = old.substring(from: range.location + range.length).filter(\.isNumber).count
            field.text = text
            moveCursor(field, before: after, in: text)
            parent.digits = new
            return false
        }

        /// Puts the cursor in front of the last `count` digits.
        private func moveCursor(_ field: UITextField, before count: Int, in text: String) {
            var place = text.endIndex
            var left = count
            while left > 0, place > text.startIndex {
                place = text.index(before: place)
                if text[place].isNumber { left -= 1 }
            }
            let offset = max(1, text.distance(from: text.startIndex, to: place))
            guard let position = field.position(from: field.beginningOfDocument, offset: min(offset, text.count)) else { return }
            field.selectedTextRange = field.textRange(from: position, to: position)
        }
    }
}
