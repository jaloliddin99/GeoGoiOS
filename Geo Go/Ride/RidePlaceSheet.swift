import SwiftUI

/// Searches for a new destination, or for one more stop, and sends it for the ride going on.
struct RidePlaceSheet: View {
    @ObservedObject var viewModel: MainViewModel
    let change: RouteChange
    /// The order the sheet was opened for; another one may be on screen by the time a place is chosen.
    let orderId: Int64

    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = ElasticSearchViewModel()
    @State private var query = ""
    @State private var isSending = false
    @State private var hasFailed = false

    var body: some View {
        VStack(spacing: 12) {
            DialogToolBar(
                showDialog: Binding(get: { true }, set: { if !$0 { dismiss() } }),
                title: (change == .stop ? "add_stops" : "arrival").localize()
            )

            TextField("enter_address_here".localize(), text: $query)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: 50)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(10)
                .onChange(of: query) {
                    hasFailed = false
                    if query.count > 2 { search.reverseLocation(address: query) }
                }

            if hasFailed {
                Text("ride_route_not_changed".localize())
                    .font(.system(size: 14))
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ZStack {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        // Until the user has typed something there is nothing to show.
                        ForEach(Array((query.count > 2 ? search.reverseLocations ?? [] : []).enumerated()), id: \.offset) { _, place in
                            row(place)
                        }
                    }
                }
                .opacity(isSending ? 0.4 : 1)
                .disabled(isSending)

                if isSending { ProgressView() }
            }
        }
        .padding(.horizontal, 16)
    }

    private func row(_ place: GeocodingResponseModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "location")
                .frame(width: 32, height: 32)
                .background(Color.white)
                .clipShape(Circle())
            Text(place.displayName)
                .font(.system(size: 16))
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(10)
        .contentShape(Rectangle())
        .onTapGesture { choose(place) }
    }

    private func choose(_ place: GeocodingResponseModel) {
        isSending = true
        Task { @MainActor in
            let isChanged = await viewModel.changeRoute(change, orderId: orderId, name: place.displayName, lat: place.lat, lon: place.lon)
            isSending = false
            // After a refusal another place can be chosen.
            if isChanged { dismiss() } else { hasFailed = true }
        }
    }
}
