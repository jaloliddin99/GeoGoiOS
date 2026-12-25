import SwiftUI

/// Before an order of a passenger who has bonuses: how much of the ride to pay with them.
struct DialogSelectBonus: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var amount = ""

    private var limits: Capabilities { viewModel.bonusResponse.capabilities }
    private var most: Double { min(viewModel.bonusResponse.balance, limits.max) }
    private var isAllowed: Bool { (Double(amount) ?? 0).isAllowed(from: limits.min, to: most) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("your_bonuses".localize())
                .font(.system(size: 14))
                .foregroundStyle(Look.textSecondary)
                .padding(.top, 8)
            Text("\(RideBill.text(viewModel.bonusResponse.balance)) \(getCurrencySymbol())")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Look.textPrimary)
            Text("bonus_desc".localize())
                .font(.system(size: 14))
                .foregroundStyle(Look.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("bonus_short_desc".localize())
                        .font(.system(size: 14))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("enter_amount".localize())
                            .font(.system(size: 14))
                            .opacity(0.8)
                        Text(RideBill.text(Double(amount) ?? 0))
                            .font(.system(size: 22, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { amount = String(Int(most)) } label: {
                    Text("max".localize())
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Look.onBrandSoft)
                        .frame(width: 56, height: 48)
                        .background(.white, in: .rect(cornerRadius: 14))
                }
                .buttonStyle(PressedStyle())
                .disabled(most < limits.min)
            }
            .padding(16)
            .background(Look.brand, in: .rect(cornerRadius: 20))
            .padding(.top, 16)
            Text("\("min".localize()) \(RideBill.text(limits.min)) · \("max".localize()) \(RideBill.text(limits.max)) \(getCurrencySymbol())")
                .font(.system(size: 12))
                .foregroundStyle(Look.textSecondary)
                .padding(.top, 8)
            CustomKeyboardView(inputText: $amount)
                .padding(.vertical, 8)
            HStack(spacing: 8) {
                SoftButton(title: "no_bonus_order".localize()) { viewModel.orderRide(bonus: 0) }
                PrimaryButton(title: "order_with_bonus".localize(), isLoading: viewModel.isCreatingOrder) {
                    viewModel.orderRide(bonus: Double(amount) ?? 0)
                }
                .disabled(!isAllowed)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .fittedSheet()
    }
}

private extension Double {
    func isAllowed(from least: Double, to most: Double) -> Bool { self > 0 && self >= least && self <= most }
}
