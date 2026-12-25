import SwiftUI

/// Finds a place for the order: by its name, or among those the passenger has ridden to.
struct SearchScreenDialog: View {
    @ObservedObject var viewModel: MainViewModel
    let choice: PlaceChoice

    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = ElasticSearchViewModel()
    @FocusState private var field: Field?
    @State private var from = ""
    @State private var to = ""

    private enum Field { case from, to }

    var body: some View {
        VStack(spacing: 0) {
            SheetGrip()
            SheetHeader(title: (choice == .stop ? "add_stops" : "txt_where_to_go").localize()) { dismiss() }
            VStack(spacing: 8) {
                input(.from, text: $from, hint: "point_on_map", icon: "circle.circle.fill", tint: Look.success)
                input(.to, text: $to, hint: "enter_address_here", icon: "mappin.circle.fill", tint: Look.brand)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
            PlaceResults(viewModel: viewModel, search: search, isShowingRecent: true, onChoose: choose)
        }
        .presentationDetents([.large])
        .sheetLook()
        .onAppear {
            let places = viewModel.locationHolder
            from = places.first?.addressName ?? ""
            if choice != .stop, places.count == 2 { to = places[1].addressName }
            field = choice == .pickup ? .from : .to
        }
        // What was in the other field is no search.
        .onChange(of: field) { search.search("") }
    }

    private func input(_ which: Field, text: Binding<String>, hint: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(width: 24)
            // Only what is typed is searched for, not the address that was there already.
            TextField(
                "",
                text: Binding(get: { text.wrappedValue }, set: { new in
                    guard new != text.wrappedValue else { return }
                    text.wrappedValue = new
                    search.search(new)
                }),
                prompt: Text(hint.localize()).foregroundStyle(Look.textDisabled)
            )
            .font(.system(size: 16))
            .foregroundStyle(Look.textPrimary)
            .tint(Look.brand)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .focused($field, equals: which)
            if field == which, !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                    search.search("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Look.textDisabled)
                        .frame(width: 32, height: 44)
                }
                .accessibilityLabel("close".localize())
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 52)
        .raisedCard()
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Look.brand, lineWidth: 1.5)
                .opacity(field == which ? 1 : 0)
        }
        .contentShape(.rect)
        .onTapGesture { field = which }
    }

    private func choose(_ place: RecentPlace) {
        guard field == .from else {
            viewModel.choose(place, as: choice == .stop ? .stop : .destination)
            return dismiss()
        }
        viewModel.choose(place, as: .pickup)
        from = place.name
        // Whoever came for the destination goes on to it.
        if choice == .pickup { dismiss() } else { field = .to }
    }
}

/// The list under a search field: what was found, or before that where the passenger has ridden to.
struct PlaceResults: View {
    @ObservedObject var viewModel: MainViewModel
    @ObservedObject var search: ElasticSearchViewModel
    var isShowingRecent = false
    let onChoose: (RecentPlace) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                switch search.results {
                    case .none:
                        if isShowingRecent {
                            ForEach(viewModel.recentPlaces) { row($0, icon: "clock.arrow.circlepath") }
                        }
                    case .loading:
                        ForEach(0..<4, id: \.self) { _ in
                            HStack(spacing: 12) {
                                Skeleton(cornerRadius: 20).frame(width: 40, height: 40)
                                Skeleton().frame(height: 18)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 56)
                        }
                    case .found(let places):
                        if places.isEmpty {
                            Text("no_addresses_found".localize())
                                .font(.system(size: 16))
                                .foregroundStyle(Look.textSecondary)
                                .padding(.top, 48)
                        }
                        ForEach(Array(places.enumerated()), id: \.offset) { _, place in
                            row(RecentPlace(name: place.displayName, latitude: place.lat, longitude: place.lon), icon: "mappin")
                        }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func row(_ place: RecentPlace, icon: String) -> some View {
        Button { onChoose(place) } label: {
            SheetRow(icon: icon, title: place.name) {
                Text("\(String(format: "%.1f", viewModel.metersAway(place) / 1000)) \("km".localize())")
                    .font(.system(size: 12))
                    .foregroundStyle(Look.textSecondary)
            }
        }
        .buttonStyle(PressedStyle())
    }
}
