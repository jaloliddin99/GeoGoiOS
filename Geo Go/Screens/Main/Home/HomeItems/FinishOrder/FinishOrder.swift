import SwiftUI

/// After a ride: what it cost, and how it was.
struct DialogRateDriver: View {
    @ObservedObject var viewModel: MainViewModel
    let ride: EndedRide

    @Environment(\.dismiss) private var dismiss
    @State private var comment = ""
    @State private var rating = 3
    @State private var bill: RideBill?
    /// The final price can come a little after the end of the ride.
    @State private var isBillLoading = true

    var body: some View {
        VStack(spacing: 0) {
            Text("order_completed".localize())
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Look.textPrimary)
                .padding(.top, 12)
            Text("total_fare".localize())
                .font(.system(size: 14))
                .foregroundStyle(Look.textSecondary)
                .padding(.top, 20)
            if isBillLoading {
                Skeleton()
                    .frame(width: 180, height: 36)
                    .padding(.top, 8)
            } else {
                Text(bill.map { "\(RideBill.text($0.toPay)) \(getCurrencySymbol())" } ?? "—")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(Look.textPrimary)
                    .padding(.top, 4)
            }
            if let bill, bill.bonus > 0 {
                HStack(spacing: 8) {
                    Text("payment_with_bonus".localize())
                        .font(.system(size: 14))
                        .foregroundStyle(Look.textSecondary)
                    Text("\(RideBill.text(bill.bonus)) \(getCurrencySymbol())")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Look.warning)
                }
                .padding(.top, 8)
            }
            Text("rate_driver".localize())
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Look.textPrimary)
                .padding(.top, 24)
            StarRating(rating: $rating)
                .padding(.top, 8)
            SheetField(hint: "write_your_feedback".localize(), text: $comment)
                .padding(.top, 16)
            PrimaryButton(title: "send".localize()) {
                viewModel.rateRide(ride.id, stars: rating, comment: comment)
                dismiss()
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .fittedSheet()
        .task {
            bill = await viewModel.rideBill(ride.id)
            isBillLoading = false
            if let bill { await viewModel.showPriceOnLockScreen(bill) }
        }
        .onDisappear {
            Task { await ActivityManager.shared.endFinishOrderActivity() }
        }
    }
}
