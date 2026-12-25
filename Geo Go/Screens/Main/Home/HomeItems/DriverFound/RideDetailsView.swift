import SwiftUI

/// All about the ride that is going on, and what can still be changed.
struct RideDetailsView: View {
    @ObservedObject var viewModel: MainViewModel
    @Binding var nextStep: NextStep?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    enum NextStep { case chat, payment, cancel }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RideHeadline(status: viewModel.status, minutesLeft: viewModel.minutesLeft)
            VStack(spacing: 12) {
                DriverLine(name: viewModel.sOrderInfo?.driverFullName, rating: viewModel.sOrderInfo?.driverRating, photo: viewModel.driverImage)
                Hairline()
                CarLine(car: viewModel.getOrderDetail?.assignee?.car)
            }
            .padding(12)
            .raisedCard()
            HStack(spacing: 8) {
                tile("message", "contact") { leave(for: .chat) }
                tile("square.and.arrow.up", "share") {
                    if let url = URL(string: "https://skt.geogo.io/\(DataHolder.orderId)") { openURL(url) }
                }
            }
            OrderRoute(viewModel: viewModel)
            order
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .fittedSheet()
        // The ride can end while this is open, and then something else is on screen.
        .onChange(of: viewModel.status) { if viewModel.status < 3 { dismiss() } }
    }

    private func leave(for step: NextStep) {
        nextStep = step
        dismiss()
    }

    private var order: some View {
        let cost = viewModel.getOrderDetail?.cost
        let isCard = (viewModel.getOrderDetail?.paymentMethod?.kind ?? getPaymentMethod()) == Constants.PAYMENT_TYPE_CARD
        return VStack(spacing: 0) {
            RideRow(
                icon: isCard ? "creditcard" : "banknote",
                label: (isCard ? "payment_via_card" : "payment_via_cash").localize(),
                value: cost.map { "\(RideBill.text($0.fixed ?? $0.amount)) \(getCurrencySymbol())" } ?? "—"
            ) {
                Button("edit".localize()) { leave(for: .payment) }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Look.onBrandSoft)
            }
            RideRowLine()
            // Once the ride has started, the driver and the passenger are in one car.
            if viewModel.status == 3 || viewModel.status == 4 {
                RideRow(icon: "location", value: "show_driver_where_i_am".localize()) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.isLocationSharingEnabled },
                        set: { viewModel.updateLocationSharing($0) }
                    ))
                    .labelsHidden()
                    .tint(Look.brand)
                }
                RideRowLine()
            }
            Button { leave(for: .cancel) } label: {
                RideRow(icon: "xmark", tint: Look.danger, value: "cancel_order".localize()) {}
            }
            .buttonStyle(PressedStyle())
        }
        .raisedCard()
    }

    private func tile(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(text.localize())
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Look.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .raisedCard()
        }
        .buttonStyle(PressedStyle())
    }
}

/// A row of a card in the ride's details.
struct RideRow<Trailing: View>: View {
    let icon: String
    var tint = Look.textPrimary
    var label: String?
    let value: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            IconTile(icon: icon, fill: Look.surface, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                if let label {
                    Text(label)
                        .font(.system(size: 12))
                        .foregroundStyle(Look.textSecondary)
                }
                Text(value)
                    .font(.system(size: 16))
                    .foregroundStyle(tint)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

/// The line between two of them; it begins where the texts do.
struct RideRowLine: View {
    var body: some View { Hairline().padding(.leading, 64) }
}
