import SwiftUI

/// The way of the ride. During the ride a stop can be added and the destination changed.
struct OrderRoute: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var change: RouteChange?
    @State private var isTooEarly = false

    var body: some View {
        let places = (viewModel.getOrderDetail?.route ?? []).map { $0.point.info.alias ?? "" }
        VStack(spacing: 0) {
            RideRow(icon: "figure.wave", label: pickupTime, value: places.first ?? "—") {}
            RideRowLine()
            ForEach(Array(places.dropFirst().dropLast().enumerated()), id: \.offset) { _, stop in
                RideRow(icon: "mappin", value: stop) {}
                RideRowLine()
            }
            // The first place added to a pickup is the destination, which has its own row.
            if (2...RouteChange.mostPlaces).contains(places.count) {
                Button { ask(for: .stop) } label: {
                    RideRow(icon: "plus", value: "add_stops".localize()) {}
                }
                RideRowLine()
            }
            Button { ask(for: .destination) } label: {
                RideRow(
                    icon: "flag.checkered",
                    label: "arrival".localize(),
                    value: places.count > 1 ? places[places.count - 1] : "enter_address_here".localize()
                ) {
                    Text("edit".localize())
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Look.onBrandSoft)
                }
            }
        }
        .buttonStyle(PressedStyle())
        .raisedCard()
        .sheet(item: $change) { change in
            RidePlaceSheet(viewModel: viewModel, change: change, orderId: DataHolder.orderId)
        }
        .alert("ride_route_later".localize(), isPresented: $isTooEarly) {
            Button("OK") {}
        }
    }

    /// When the driver will be at the pickup, while they are on the way there and it is known.
    private var pickupTime: String? {
        guard viewModel.status == 3, let minutes = viewModel.minutesLeft else { return nil }
        let time = Date().addingTimeInterval(TimeInterval(minutes * 60))
        return String(format: "arrival_time".localize(), time.formatted(date: .omitted, time: .shortened))
    }

    /// The server takes a new route only while the ride is going on.
    private func ask(for change: RouteChange) {
        if viewModel.status == 5 { self.change = change } else { isTooEarly = true }
    }
}
