import SwiftUI

/// One tariff of the order form: its car, its name and what the ride would cost.
struct CarSelectionView: View {
    static let width: CGFloat = 124
    static let height: CGFloat = 118

    let item: ServiceTariff
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(imageNameForType(item.icon))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100, height: 44, alignment: .leading)
                Spacer(minLength: 4)
                Text(convertTariff(lang: DataHolder.lang, data: item))
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                TariffPrice(tariff: item)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: 22)
            }
            .foregroundStyle(isSelected ? Look.onBrandSoft : Look.textPrimary)
            .padding(12)
            .frame(width: Self.width, height: Self.height, alignment: .leading)
            .background(isSelected ? Look.brandSoft : Look.surfaceRaised, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Look.brand, lineWidth: 1.5)
                    .opacity(isSelected ? 1 : 0)
            }
            .overlay(alignment: .topTrailing) {
                if isSelected, let surcharge = item.surcharge {
                    SmallTag(text: "+\(RideBill.text(surcharge))", fill: Look.brand, tint: .white)
                        .padding(6)
                }
            }
        }
        .buttonStyle(PressedStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The price for the chosen way; a spinner until the server has worked it out.
struct TariffPrice: View {
    let tariff: ServiceTariff

    var body: some View {
        if tariff.showEstimation {
            ProgressView().controlSize(.small).tint(Look.brand)
        } else {
            Text("\(RideBill.text(tariff.minCost)) \(getCurrencySymbol())")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

extension ServiceTariff {
    /// What is added to the usual price at the moment.
    var surcharge: Double? {
        guard Type == "add" || Type == "multiply", let costChangeStep2, costChangeStep2 > 0 else { return nil }
        return costChangeStep2
    }
}
