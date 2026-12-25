import SwiftUI

/// The passenger's bonuses, and how they are earned.
struct DialogBonus: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var chosen = 0

    var body: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("your_bonuses".localize())
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.8))
                Text("\(RideBill.text(viewModel.bonusResponse.balance)) \(getCurrencySymbol())")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                if let label = viewModel.discountModel?.label, !label.isEmpty {
                    Text(label)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(alignment: .trailing) {
                Image(systemName: "gift.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(.white.opacity(0.14))
                    .rotationEffect(.degrees(-12))
                    .padding(.trailing, 12)
            }
            .background(Look.brand, in: .rect(cornerRadius: 20))
            .clipShape(.rect(cornerRadius: 20))

            if let options = viewModel.discountModel?.list, !options.isEmpty {
                let option = options[min(chosen, options.count - 1)]
                if options.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            Button { chosen = index } label: {
                                Text(option.count)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(index == chosen ? Look.onBrandSoft : Look.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .background(index == chosen ? Look.brandSoft : Look.surfaceRaised, in: .rect(cornerRadius: 12))
                            }
                            .buttonStyle(PressedStyle())
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.title)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Look.textPrimary)
                    Text(option.description)
                        .font(.system(size: 14))
                        .foregroundStyle(Look.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .fittedSheet()
    }
}
