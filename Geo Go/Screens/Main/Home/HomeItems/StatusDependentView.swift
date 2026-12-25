import SwiftUI

/// The panel that belongs to where the passenger is on the way from choosing a place to the end of the ride.
struct StatusDependentView: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        Group {
            switch viewModel.status {
                case 0, 1:
                    if viewModel.serviceNotAvailable {
                        AppNotWorkScreen(viewModel: viewModel)
                    } else if viewModel.status == 1 {
                        OrderGoView(viewModel: viewModel)
                    } else {
                        DefaultContentView(viewModel: viewModel)
                    }
                case 2:
                    SearchDriver(viewModel: viewModel)
                case 3, 4, 5:
                    DriverFoundView(viewModel: viewModel)
                default:
                    DefaultContentView(viewModel: viewModel)
            }
        }
        .transition(.opacity)
        .animation(.easeOut(duration: 0.2), value: viewModel.status)
    }
}
