import SwiftUI

/// The order before it is made: the way, the tariff, how it is paid and what else the passenger wishes.
struct OrderGoView: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var isShowingWishes = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            HStack {
                CircleButton(icon: "chevron.left", label: "back".localize(), action: viewModel.leaveOrderForm)
                Spacer()
                if viewModel.locationHolder.count > 1 {
                    CircleButton(icon: "point.topleft.down.to.point.bottomright.curvepath", label: "show_route".localize()) {
                        viewModel.wholeRouteAsked.send()
                    }
                } else {
                    LocationButton(viewModel: viewModel)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            panel
        }
        .sheet(isPresented: $isShowingWishes) { DialogWish(viewModel: viewModel) }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            OrderAddresses(viewModel: viewModel)
                .padding(.horizontal, 16)
            tariffs
            HStack(spacing: 8) {
                PaymentTile()
                Button { isShowingWishes = true } label: {
                    OptionTile(icon: "slider.horizontal.3", title: "wishes".localize(), count: viewModel.wishCount)
                }
                .buttonStyle(PressedStyle())
            }
            .padding(.horizontal, 16)
            PrimaryButton(title: "order".localize(), isLoading: viewModel.isCreatingOrder) {
                if viewModel.bonusResponse.balance <= 0 {
                    viewModel.orderRide(bonus: 0)
                } else {
                    viewModel.isShowBonusDialog = true
                }
            }
            .disabled(viewModel.chosenTariff == nil)
            .padding(.horizontal, 16)
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
        .mapPanel(height: $viewModel.panelHeight)
    }

    @ViewBuilder private var tariffs: some View {
        if let list = viewModel.tariff?.tariffs {
            if list.isEmpty {
                Text("no_tariffs_found".localize())
                    .font(.system(size: 16))
                    .foregroundStyle(Look.textSecondary)
                    .frame(height: CarSelectionView.height)
            } else {
                ScrollViewReader { strip in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(list) { tariff in
                                CarSelectionView(item: tariff, isSelected: tariff.id == viewModel.chosenTariffId) {
                                    choose(tariff, strip)
                                }
                                .id(tariff.id)
                            }
                        }
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .onChange(of: viewModel.chosenTariffId) { _, id in
                        withAnimation(.snappy) { strip.scrollTo(id, anchor: .center) }
                    }
                }
                .frame(height: CarSelectionView.height)
            }
        } else {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in Skeleton(cornerRadius: 16).frame(width: CarSelectionView.width) }
            }
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: CarSelectionView.height)
            .clipped()
        }
    }

    /// A tap on the tariff that is chosen already tells more about it.
    private func choose(_ tariff: ServiceTariff, _ strip: ScrollViewProxy) {
        if tariff.id == viewModel.chosenTariffId {
            viewModel.showTariffDetailsDialog = true
        } else {
            withAnimation(.easeOut(duration: 0.15)) { viewModel.chooseTariff(tariff) }
        }
    }
}

/// The pickup and the destination, each of which can be tapped to choose another place.
private struct OrderAddresses: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        let places = viewModel.locationHolder
        let isNaming = viewModel.isNamingPickup || (places.count < 2 && viewModel.markerOffset != 0)
        RouteCard(rowHeight: 48) {
            Button { viewModel.placeChoice = .pickup } label: {
                line(isNaming ? "searching_with_dot".localize() : places.first?.addressName ?? "point_on_map".localize(), isHint: isNaming || places.isEmpty)
            }
        } destination: {
            HStack(spacing: 4) {
                Button { viewModel.placeChoice = .destination } label: {
                    switch places.count {
                        case ...1: line("txt_where_to_go".localize(), isHint: true)
                        case 2: line(places[1].addressName)
                        default: line(String(format: "picked_locations".localize(), places.count - 1))
                    }
                }
                // With more stops than one this row names none of them, so there is nothing to change by a tap.
                .disabled(places.count > 2)
                if (2...3).contains(places.count) {
                    Button { viewModel.placeChoice = .stop } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Look.onBrandSoft)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("add_stops".localize())
                    .padding(.trailing, -12)
                }
            }
        }
        .buttonStyle(PressedStyle())
    }

    private func line(_ text: String, isHint: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 16))
            .foregroundStyle(isHint ? Look.textSecondary : Look.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct PaymentTile: View {
    @State private var paymentMethod = getPaymentMethod()

    var body: some View {
        let isCard = paymentMethod == Constants.PAYMENT_TYPE_CARD
        let number = UserDefaults.standard.string(forKey: Constants.SELECTED_CARD)?.suffix(4) ?? ""
        NavigationLink(destination: PaymentScreen(paymentMethod: $paymentMethod)) {
            OptionTile(
                icon: isCard ? "creditcard" : "banknote",
                title: isCard ? "\("card".localize()) \(number)" : "cash".localize()
            )
        }
        .buttonStyle(PressedStyle())
    }
}

private struct OptionTile: View {
    let icon: String
    let title: String
    var count = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Look.onBrandSoft)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Look.textPrimary)
                .lineLimit(1)
            if count > 0 { SmallTag(text: String(count)) }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .background(Look.surfaceRaised, in: .rect(cornerRadius: 12))
    }
}
