import SwiftUI

/// Where an order begins: a tap on the field asks for the destination, the button orders a car without one.
struct SearchTextView: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        HStack(spacing: 8) {
            Button { viewModel.placeChoice = .destination } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Look.textPrimary)
                    Text("txt_where_to_go".localize())
                        .font(.system(size: 16))
                        .foregroundStyle(Look.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
            Button { viewModel.setStatus(value: 1) } label: {
                Text("txt_order_with_arrow".localize())
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Look.onBrandSoft)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Look.surface, in: .rect(cornerRadius: 12))
            }
        }
        .buttonStyle(PressedStyle())
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 56)
        .raisedCard()
        .padding(.horizontal, 16)
    }
}

/// The places the passenger has ridden to; a tap orders a car there.
struct PlaceChips: View {
    @ObservedObject var viewModel: MainViewModel
    let places: [RecentPlace]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(places) { place in
                    Button { viewModel.choose(place, as: .destination) } label: {
                        HStack(spacing: 10) {
                            IconTile(icon: "clock.arrow.circlepath", fill: Look.surface, tint: Look.onBrandSoft)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Look.textPrimary)
                                    .frame(maxWidth: 160, alignment: .leading)
                                    .fixedSize(horizontal: true, vertical: false)
                                Text("\(viewModel.minutesAway(place)) \("min".localize())")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Look.textSecondary)
                            }
                            .lineLimit(1)
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 16)
                        .frame(height: 56)
                        .raisedCard()
                    }
                    .buttonStyle(PressedStyle())
                }
            }
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .frame(height: 56)
    }
}
