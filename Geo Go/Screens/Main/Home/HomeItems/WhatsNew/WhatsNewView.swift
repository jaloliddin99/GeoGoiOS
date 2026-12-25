import SwiftUI

/// Six cards about the service. Each opens a story of three pictures from the server.
struct StoryCards: View {
    static let spacing: CGFloat = 8

    let cardHeight: CGFloat
    @State private var shown: Story?

    var body: some View {
        VStack(spacing: Self.spacing) {
            row(share: 1.5 / 3.5) {
                card(.news, fill: Color(hex: "AEC7CC")) {
                    Image("image_1").resizable().scaledToFit().padding(.top, 34).padding(.bottom, 8)
                }
            } second: {
                card(.comfort, fill: Color(hex: "00030E"), text: .white) {
                    Image("image_2").resizable().scaledToFit().padding(.top, 24)
                }
            }
            card(.drivers, fill: LinearGradient(colors: [Color(hex: "59576A"), Color(hex: "6B6987")], startPoint: .leading, endPoint: .trailing), text: .white) {
                Image("image_3").resizable().scaledToFit().padding(12).frame(maxWidth: .infinity, alignment: .trailing)
            }
            row(share: 2 / 3.5) {
                card(.prices, fill: Color.colorWs1) { corner("image_4", size: 104) }
            } second: {
                card(.delivery, fill: Color.colorWs2) { corner("image_5", size: 92) }
            }
            card(.payment, fill: Color.colorWs3) { corner("image_6", size: 136) }
        }
        .padding(.horizontal, 16)
        .fullScreenCover(item: $shown) { StoryView(imageUrls: $0.pictures) }
    }

    private func row(share: CGFloat, @ViewBuilder first: @escaping () -> some View, @ViewBuilder second: @escaping () -> some View) -> some View {
        GeometryReader { row in
            HStack(spacing: Self.spacing) {
                first().frame(width: (row.size.width - Self.spacing) * share)
                second()
            }
        }
        .frame(height: cardHeight)
    }

    private func corner(_ picture: String, size: CGFloat) -> some View {
        Image(picture)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: min(size, cardHeight - 40))
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private func card(_ story: Story, fill: some ShapeStyle, text: Color = Look.textPrimary, @ViewBuilder picture: () -> some View) -> some View {
        Button { if !story.pictures.isEmpty { shown = story } } label: {
            picture()
                .frame(maxWidth: .infinity)
                .frame(height: cardHeight)
                .overlay(alignment: .topLeading) {
                    Text(story.title.localize())
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.leading)
                        .padding(12)
                }
                .background(fill)
                .clipShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(PressedStyle())
    }
}

/// What a card tells about, by the name of its folder on the server.
enum Story: String, Identifiable {
    case news = "cashocard"
    case comfort = "how2selectcomford"
    case drivers = "how2search"
    case prices = "howprice2up"
    case delivery = "delivery"
    case payment = "how2testdriver"

    var id: String { rawValue }

    var title: String {
        switch self {
            case .news: "whats_up"
            case .comfort: "choosing_comfort"
            case .drivers: "how_to_check_d"
            case .prices: "why_prices_increased"
            case .delivery: "parcel_delivery"
            case .payment: "why_card_better"
        }
    }

    /// Empty while the server's address is not known.
    var pictures: [String] {
        guard let server = UserDefaults.standard.string(forKey: Constants.clientBody), !server.isEmpty else { return [] }
        return (1...3).map { "\(server)/\(DataHolder.lang)/\(rawValue)/\($0).jpg" }
    }
}
