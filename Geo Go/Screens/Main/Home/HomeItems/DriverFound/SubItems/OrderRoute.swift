//
//  OrderRoute.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 26/03/25.
//

import SwiftUI

/// The places of the ride. Once it has started, its destination can be changed and stops added.
struct OrderRoute: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var change: RouteChange?
    @State private var isTooEarly = false
    
    var body: some View {
        let places = (viewModel.getOrderDetail?.route ?? []).map { $0.point.info.alias ?? "" }
        VStack(spacing: 0) {
            RouteRowView(iconName: "people_rise_hand", title: pickupTime, subtitle: places.first, showChevron: false)
            Divider().padding(.horizontal, 56)
            
            ForEach(Array(places.dropFirst().dropLast().enumerated()), id: \.offset) { _, stop in
                RouteRowView(iconName: "location_pin", title: nil, subtitle: stop, showChevron: false)
                Divider().padding(.horizontal, 56)
            }
            
            // The first place added to a pickup is the destination, which has its own row.
            if (2...RouteChange.mostPlaces).contains(places.count) {
                RouteRowView(iconName: "plus", title: nil, subtitle: "add_stops".localize())
                    .onTapGesture { ask(for: .stop) }
                Divider().padding(.horizontal, 56)
            }
            
            RouteRowView(
                iconName: "sports_flag",
                title: "arrival".localize(),
                subtitle: places.count > 1 ? places.last : "enter_address_here".localize()
            )
            .onTapGesture { ask(for: .destination) }
        }
        .background(Color.white)
        .cornerRadius(16)
        .sheet(item: $change) { change in
            BottomSheet {
                RidePlaceSheet(viewModel: viewModel, change: change, orderId: DataHolder.orderId)
            }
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


struct RouteRowView: View {
    var iconName: String
    var title: String?
    var subtitle: String?
    var showChevron: Bool = true
    
    var body: some View {
        HStack {
            Image(iconName)
                .resizable()
                .frame(width: 30, height: 30)
            
            VStack(alignment: .leading, spacing: 4) {
                if let title = title {
                    Text(title)
                        .font(.footnote)
                        .foregroundColor(.gray)
                }
                
                if let subtitle = subtitle {
                    Text(subtitle)
                        .lineLimit(1)
                        .font(.body)
                }
            }
            Spacer()
            
            if showChevron {
                Image(systemName: "chevron.right")
                    .foregroundColor(.txt)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .contentShape(Rectangle())
    }
}

