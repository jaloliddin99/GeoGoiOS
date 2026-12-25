import SwiftUI

/// Searches the place that a ride going on is changed to: one more stop, or another destination.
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
        VStack(spacing: 0) {
            SheetGrip()
            SheetHeader(title: (change == .stop ? "add_stops" : "arrival").localize()) { dismiss() }
            VStack(alignment: .leading, spacing: 8) {
                SheetField(hint: "enter_address_here".localize(), text: $query)
                if hasFailed {
                    Text("ride_route_not_changed".localize())
                        .font(.system(size: 14))
                        .foregroundStyle(Look.danger)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            PlaceResults(viewModel: viewModel, search: search, onChoose: choose)
                .opacity(isSending ? 0.4 : 1)
                .disabled(isSending)
                .overlay { if isSending { ProgressView().tint(Look.brand) } }
        }
        .presentationDetents([.large])
        .sheetLook()
        .onChange(of: query) {
            hasFailed = false
            search.search(query)
        }
    }

    private func choose(_ place: RecentPlace) {
        isSending = true
        Task { @MainActor in
            let isChanged = await viewModel.changeRoute(change, orderId: orderId, name: place.name, lat: place.latitude, lon: place.longitude)
            isSending = false
            // After a refusal another place can be chosen.
            if isChanged { dismiss() } else { hasFailed = true }
        }
    }
}
