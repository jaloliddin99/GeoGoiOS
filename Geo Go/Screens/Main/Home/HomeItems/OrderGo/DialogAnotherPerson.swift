import SwiftUI

struct UserNameAndPhone: Equatable {
    let name: String
    let phone: String
}

/// Who rides, when the passenger orders for somebody else.
struct DialogAnotherPerson: View {
    @ObservedObject var viewModel: MainViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var phone = PhoneFormat.code(country: nil)
    @State private var isPhoneFocused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTitle("order_another_person".localize())
                .padding(.top, 8)
            SheetField(hint: "enter_your_name".localize(), text: $name)
            AuthFieldFrame(icon: "phone", isFocused: isPhoneFocused) {
                PhoneField(digits: $phone, isFocused: $isPhoneFocused, isFirst: false)
            }
            PrimaryButton(title: "save".localize()) {
                viewModel.otherPassenger = UserNameAndPhone(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    phone: PhoneFormat.grouped(phone)
                )
                dismiss()
            }
            .disabled(name.trimmingCharacters(in: .whitespaces).count < 2 || !PhoneFormat.isComplete(phone))
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .fittedSheet()
        .onAppear {
            guard let person = viewModel.otherPassenger else { return }
            name = person.name
            phone = PhoneFormat.digits(person.phone)
        }
    }
}
