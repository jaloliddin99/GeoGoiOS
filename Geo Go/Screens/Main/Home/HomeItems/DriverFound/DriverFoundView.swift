import SwiftUI

/// From the moment a driver takes the order to the end of the ride: who comes, in what car and when.
struct DriverFoundView: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var isShowingDetails = false
    /// What was asked for in the details. It opens once they are gone.
    @State private var nextStep: RideDetailsView.NextStep?
    @State private var isShowingChat = false
    @State private var isShowingPayment = false
    @State private var paymentMethod = getPaymentMethod()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            CircleButton(icon: "point.topleft.down.to.point.bottomright.curvepath", label: "show_route".localize()) {
                viewModel.wholeRouteAsked.send()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            panel
        }
        .sheet(isPresented: $isShowingDetails) {
            switch nextStep {
                case .chat: isShowingChat = true
                case .payment: isShowingPayment = true
                case .cancel: viewModel.showCancelOrderAlert = true
                case nil: break
            }
            nextStep = nil
        } content: {
            RideDetailsView(viewModel: viewModel, nextStep: $nextStep)
        }
        .navigationDestination(isPresented: $isShowingChat) { ChatView(viewModel: viewModel) }
        .navigationDestination(isPresented: $isShowingPayment) { PaymentScreen(paymentMethod: $paymentMethod) }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            RideHeadline(status: viewModel.status, minutesLeft: viewModel.minutesLeft)
            VStack(spacing: 12) {
                CarLine(car: viewModel.getOrderDetail?.assignee?.car)
                Hairline()
                DriverLine(name: viewModel.sOrderInfo?.driverFullName, rating: viewModel.sOrderInfo?.driverRating, photo: viewModel.driverImage)
            }
            .padding(12)
            .raisedCard()
            if viewModel.coming != .hidden {
                PrimaryButton(
                    title: (viewModel.coming == .sent ? "driver_knows_coming" : "on_the_way").localize(),
                    isLoading: viewModel.coming == .sending,
                    action: viewModel.sayComing
                )
                .disabled(viewModel.coming == .sent)
            }
            HStack(spacing: 8) {
                tile("message", "contact") { isShowingChat = true }
                tile("list.bullet", "details") { isShowingDetails = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .mapPanel(height: $viewModel.panelHeight)
    }

    private func tile(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(text.localize())
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Look.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .raisedCard()
        }
        .buttonStyle(PressedStyle())
    }
}

/// What is happening now, in one sentence. A dot beats beside it while the driver waits.
struct RideHeadline: View {
    let status: Int
    /// Nil until the way that is left is known.
    let minutesLeft: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if status == 4 {
                Circle()
                    .fill(Look.success)
                    .frame(width: 10, height: 10)
                    .phaseAnimator([1, 0.3]) { dot, opacity in dot.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.8) }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            }
            Text(text)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Look.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }

    private var text: String {
        switch (status, minutesLeft) {
            case (3, let minutes?):
                String(format: (minutes == 1 ? "status_arrival_time" : "status_arrival_time_plural").localize(), minutes)
            case (4, _): "status_driver_waiting".localize()
            case (5, let minutes?): String(format: "status_on_the_way".localize(), minutes)
            case (5, nil): "status_travel_started".localize()
            default: "status_driver_coming".localize()
        }
    }
}

struct CarLine: View {
    let car: Car?

    var body: some View {
        HStack(spacing: 12) {
            Image(imageNameForType(UserDefaults.standard.string(forKey: Constants.TARIFF_ICON) ?? ""))
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 32)
            if let car {
                Text("\(car.color) \(car.brand) \(car.model)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Look.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                NumberPlate(number: car.regNum)
            } else {
                Skeleton().frame(height: 20)
            }
        }
        .frame(minHeight: 32)
    }
}

struct DriverLine: View {
    let name: String?
    let rating: Double?
    let photo: Image?

    var body: some View {
        HStack(spacing: 12) {
            (photo ?? Image("profile-image"))
                .resizable()
                .scaledToFill()
                .frame(width: 48, height: 48)
                .background(Look.surface)
                .clipShape(.circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let name {
                    Text(name)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Look.textPrimary)
                        .lineLimit(1)
                } else {
                    Skeleton().frame(width: 140, height: 18)
                }
                if let rating {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Look.star)
                        Text(String(format: "%.2f", rating))
                            .font(.system(size: 14))
                            .foregroundStyle(Look.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
