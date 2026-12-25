import SwiftUI

/// Asks why an order was cancelled although a driver was coming.
struct DialogBottomCancelOrder: View {
    let viewModel: MainViewModel
    let ride: EndedRide
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: String?

    /// In the app rather than from a server, so that the list is there whenever it is needed.
    private static let reasons = [
        "cancel_reason_driver_far",
        "cancel_reason_long_wait",
        "cancel_reason_driver_asked",
        "cancel_reason_plans_changed",
        "cancel_reason_wrong_address",
        "cancel_reason_other",
    ]

    var body: some View {
        VStack(spacing: 8) {
            Text("cancel_order_reason".localize())
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Look.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .padding(.bottom, 8)
            ForEach(Self.reasons, id: \.self) { reason in
                Button { chosen = reason } label: { row(reason) }
                    .buttonStyle(PressedStyle())
            }
            // Until a reason is chosen there is nothing to send, and the button only closes the sheet.
            Group {
                if let chosen {
                    PrimaryButton(title: "send".localize()) {
                        viewModel.sendCancelReason(ride.id, reason: chosen.localize())
                        dismiss()
                    }
                } else {
                    SoftButton(title: "skip".localize()) { dismiss() }
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .fittedSheet()
    }

    private func row(_ reason: String) -> some View {
        let isChosen = chosen == reason
        return HStack(spacing: 12) {
            Circle()
                .strokeBorder(isChosen ? Look.brand : Look.textDisabled, lineWidth: 2)
                .frame(width: 22, height: 22)
                .overlay { Circle().fill(Look.brand).frame(width: 10, height: 10).opacity(isChosen ? 1 : 0) }
            Text(reason.localize())
                .font(.system(size: 16))
                .foregroundStyle(isChosen ? Look.onBrandSoft : Look.textPrimary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(isChosen ? Look.brandSoft : Look.surfaceRaised, in: .rect(cornerRadius: 16))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
