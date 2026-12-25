import SwiftUI

/// How many bonuses the passenger has, over the map.
struct BonusHomeItem: View {
    let balance: Double

    var body: some View {
        HStack(spacing: 8) {
            IconTile(icon: "gift.fill", size: 36, fill: Look.brandSoft, tint: Look.onBrandSoft)
            Text(RideBill.text(balance))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Look.textPrimary)
        }
        .padding(.leading, 4)
        .padding(.trailing, 16)
        .frame(height: 44)
        .floating(in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\("your_bonuses".localize()) \(RideBill.text(balance))")
    }
}
