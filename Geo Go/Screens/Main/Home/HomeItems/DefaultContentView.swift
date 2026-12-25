import SwiftUI

/// The map before anything is ordered: the menu and the bonuses above, and the sheet with the search below.
struct DefaultContentView: View {
    @ObservedObject var viewModel: MainViewModel
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var pull: CGFloat = 0

    private let gap: CGFloat = 12

    var body: some View {
        GeometryReader { screen in
            let bottom = screen.safeAreaInsets.bottom
            let places = nearPlaces
            // The search, the places if there are any, and the cards under them.
            let head = SheetGrip.height + 56 + gap + (places.isEmpty ? 0 : 56 + gap)
            let cardHeight = min(150, max(84, (screen.size.height - head - 2 * gap - 3 * StoryCards.spacing) / 4))
            let closed = head + max(56, 84 - bottom)
            let open = head + 4 * cardHeight + 3 * StoryCards.spacing + gap
            let way = open - closed
            let openness = min(1, max(0, (viewModel.bottomSheetShown ? 1 : 0) - pull / way))

            ZStack(alignment: .bottom) {
                Look.scrim
                    .opacity(openness)
                    .ignoresSafeArea()
                    .allowsHitTesting(openness > 0)
                    .onTapGesture { setOpen(false) }

                VStack(spacing: 0) {
                    MapTopBar(viewModel: viewModel)
                        .opacity(openness > 0.5 ? 0 : 1)
                        .offset(y: openness > 0.5 ? -80 : 0)
                        .animation(.easeOut(duration: 0.2), value: openness > 0.5)
                    Spacer()
                    LocationButton(viewModel: viewModel)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 16)
                        .padding(.bottom, closed + gap)
                        .opacity(1 - openness * 2)
                }

                VStack(spacing: gap) {
                    VStack(spacing: 0) {
                        SheetGrip()
                        SearchTextView(viewModel: viewModel)
                    }
                    .highPriorityGesture(dragging(way))
                    if !places.isEmpty {
                        PlaceChips(viewModel: viewModel, places: places)
                    }
                    StoryCards(cardHeight: cardHeight)
                        .highPriorityGesture(dragging(way))
                        .padding(.bottom, gap)
                }
                .background { Color.clear.floating(in: .panel).padding(.bottom, -bottom - 40) }
                .offset(y: way * (1 - openness))
            }
        }
        .onDisappear { viewModel.bottomSheetShown = false }
    }

    /// Places close enough to ride to, but not the one the passenger is at.
    private var nearPlaces: [RecentPlace] {
        viewModel.recentPlaces.filter { (3...60).contains(viewModel.minutesAway($0)) }
    }

    private func setOpen(_ isOpen: Bool) {
        withAnimation(.snappy) { viewModel.bottomSheetShown = isOpen }
    }

    private func dragging(_ way: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($pull) { value, pull, _ in pull = value.translation.height }
            .onEnded { value in
                let end = (viewModel.bottomSheetShown ? 1 : 0) - value.predictedEndTranslation.height / way
                setOpen(end > 0.5)
            }
    }
}

/// Goes back to where the passenger is. It steps aside while the map is being moved.
struct LocationButton: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        CircleButton(icon: "location", label: "my_location".localize()) {
            viewModel.FLAG_LOCATION_REQUESTED = true
            viewModel.requestUserLocation()
        }
        .offset(x: viewModel.markerOffset != 0 ? 90 : 0)
        .animation(.easeInOut(duration: 0.2), value: viewModel.markerOffset)
    }
}

struct MapTopBar: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        HStack {
            CircleButton(icon: "line.3.horizontal", label: "menu".localize()) {
                withAnimation { viewModel.isDrawerOpen.toggle() }
            }
            Spacer()
            Button {
                viewModel.serviceTariffRequest()
                viewModel.showBonusDialog = true
            } label: {
                BonusHomeItem(balance: viewModel.bonusResponse.balance)
            }
            .buttonStyle(PressedStyle())
        }
        .padding(.top, 8)
        .padding(.horizontal, 16)
    }
}
