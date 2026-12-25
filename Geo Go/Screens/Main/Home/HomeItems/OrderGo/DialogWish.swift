import SwiftUI

/// What the passenger wishes besides the ride: a word to the driver, another passenger, and what the tariff offers.
struct DialogWish: View {
    @ObservedObject var viewModel: MainViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isWritingComment = false
    @State private var isNamingPassenger = false
    /// What was chosen when the sheet opened: a change means other prices.
    @State private var before: Set<Int64>?

    private var options: [OptionsClass] { DataHolder.listOptions.filter { $0.tariffId == viewModel.chosenTariffId } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle("wishes".localize())
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            wish("comment", value: viewModel.comment.isEmpty ? nil : viewModel.comment) {
                isWritingComment = true
            } clear: {
                viewModel.comment = ""
            }
            wish("order_another_person", value: viewModel.otherPassenger.map { "\($0.name) · \($0.phone)" }) {
                isNamingPassenger = true
            } clear: {
                viewModel.otherPassenger = nil
            }
            if !options.isEmpty { Hairline().padding(.horizontal, 16).padding(.vertical, 8) }
            ForEach(options, id: \.optionId) { option in
                Toggle(option.optionName, isOn: Binding(
                    get: { viewModel.chosenOptions.contains(option.optionId) },
                    set: { isOn in
                        if isOn { viewModel.chosenOptions.insert(option.optionId) } else { viewModel.chosenOptions.remove(option.optionId) }
                    }
                ))
                .font(.system(size: 16))
                .foregroundStyle(Look.textPrimary)
                .tint(Look.brand)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
            }
            Group {
                if viewModel.wishCount > 0 {
                    PrimaryButton(title: "done".localize()) { dismiss() }
                } else {
                    SoftButton(title: "close".localize()) { dismiss() }
                }
            }
            .padding(16)
        }
        .fittedSheet()
        .onAppear { if before == nil { before = viewModel.chosenOptions } }
        .onDisappear { if let before, before != viewModel.chosenOptions { viewModel.serviceTariffRequest() } }
        .sheet(isPresented: $isWritingComment) { DialogComment(viewModel: viewModel) }
        .sheet(isPresented: $isNamingPassenger) { DialogAnotherPerson(viewModel: viewModel) }
    }

    private func wish(_ title: String, value: String?, open: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: open) {
                SheetRow(title: title.localize(), subtitle: value) {
                    if value == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Look.textSecondary)
                    }
                }
            }
            if value != nil {
                Button(action: clear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Look.textSecondary)
                        .frame(width: 48, height: 48)
                }
                .accessibilityLabel("close".localize())
            }
        }
        .buttonStyle(PressedStyle())
    }
}
