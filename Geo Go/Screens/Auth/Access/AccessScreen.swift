//
//  AccessScreen.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 21/06/24.
//

import CoreLocation
import SwiftUI

/// Asks for the passenger's place, which decides which region's server the app uses.
struct AccessScreen: View {
    @StateObject private var locationManager = LocationManager()
    @StateObject private var viewModel = AccessViewModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            AuthPage(step: nil) {
                Image("gps_map")
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(1.5)
                    .frame(width: 200, height: 200)
                    .background(Look.brandSoft)
                    .clipShape(.circle)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .accessibilityHidden(true)
            } content: {
                AuthHeading(
                    title: "gps_access".localize(),
                    text: "txt_using_navigation_service".localize(),
                    isCentered: true
                )
            } bottom: {
                PrimaryButton(title: "continue".localize(), isLoading: viewModel.isLoading) {
                    // Once refused, iOS does not ask again: only its settings can change it.
                    if locationManager.isRefused, let settings = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settings)
                    } else {
                        locationManager.requestLocation()
                    }
                }
            }
            .onReceive(locationManager.$location) { location in
                guard let coordinate = location?.coordinate else { return }
                viewModel.getAppetizer(lat: coordinate.latitude, lon: coordinate.longitude)
            }
            .alert(item: $viewModel.alertItem) { alertItem in
                Alert(title: alertItem.title, message: alertItem.message, dismissButton: alertItem.dismissButton)
            }
            .navigationDestination(item: $viewModel.postData) { _ in
                AddNameScreen()
            }
        }
        .tint(.white)
        .navigationBarBackButtonHidden(true)
    }
}
