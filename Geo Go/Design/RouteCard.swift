import SwiftUI

/// The way of an order: a green ring for the pickup, and a line down to the arrow of the destination.
struct RouteCard<Pickup: View, Destination: View>: View {
    var rowHeight: CGFloat = 48
    @ViewBuilder var pickup: Pickup
    @ViewBuilder var destination: Destination

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 4) {
                Circle()
                    .strokeBorder(Look.success, lineWidth: 3.5)
                    .frame(width: 13, height: 13)
                Capsule()
                    .fill(Look.textDisabled)
                    .frame(width: 2)
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Look.brand)
            }
            .frame(width: 16, height: rowHeight + 14)
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                pickup.frame(height: rowHeight)
                Hairline()
                destination.frame(height: rowHeight)
            }
        }
        .padding(.horizontal, 16)
        .raisedCard()
    }
}

/// The way as it was ordered, with nothing to change in it.
struct OrderedRoute: View {
    let places: [String]

    var body: some View {
        if places.count > 1 {
            RouteCard(rowHeight: 40) { name(places[0]) } destination: { name(places[places.count - 1]) }
        } else {
            HStack(spacing: 12) {
                Circle()
                    .strokeBorder(Look.success, lineWidth: 3.5)
                    .frame(width: 13, height: 13)
                    .frame(width: 16)
                name(places.first ?? "point_on_map".localize())
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .raisedCard()
        }
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16))
            .foregroundStyle(Look.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
