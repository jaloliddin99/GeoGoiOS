//
//  HomeScreen.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 27/06/24.
//

import SwiftUI
@_spi(Experimental) import MapboxMaps

struct HomeScreen: View {
    
    @ObservedObject private var viewModel = MainViewModel.shared

    @State private var selectedScreen: DestinationScreen? = nil
    /// The tariff's details were closed with the button for promo codes.
    @State private var isAskingForDiscount = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                mapLayer
                if viewModel.status < 2, viewModel.locationHolder.count < 2 {
                    MarkerView(viewModel: viewModel)
                }
                contentViews
                drawerLayer
            }
            // Sheets bring their own keyboard; what is behind them stays where it is.
            .ignoresSafeArea(.keyboard)
            .toolbar(.hidden, for: .navigationBar)
            .alert(item: $viewModel.alertItem, content: createAlert)
            .alert("cancel_order".localize(), isPresented: $viewModel.showCancelOrderAlert) {
                Button("cancel_order".localize(), role: .destructive, action: viewModel.cancelMyOrder)
                Button("continue".localize(), role: .cancel) {}
            } message: {
                Text("cancel_order_question".localize())
            }
            .sheet(item: $viewModel.placeChoice) { SearchScreenDialog(viewModel: viewModel, choice: $0) }
            .sheet(isPresented: $viewModel.isShowBonusDialog) { DialogSelectBonus(viewModel: viewModel) }
            .sheet(item: $viewModel.cancelledRide) { DialogBottomCancelOrder(viewModel: viewModel, ride: $0) }
            .sheet(item: $viewModel.finishedRide, onDismiss: viewModel.checkEndedRides) {
                DialogRateDriver(viewModel: viewModel, ride: $0)
            }
            .sheet(isPresented: $viewModel.showBonusDialog) { DialogBonus(viewModel: viewModel) }
            .sheet(isPresented: $viewModel.showTariffDetailsDialog) {
                if isAskingForDiscount { selectedScreen = .discount }
                isAskingForDiscount = false
            } content: {
                TariffDetailsView(viewModel: viewModel) {
                    isAskingForDiscount = true
                    viewModel.showTariffDetailsDialog = false
                }
            }
            .onAppear {
                DataHolder.inHome = true
                InAppCalls.standBy(viewModel)
                if viewModel.status == 0 {
                    viewModel.FLAG_LOCATION_REQUESTED = true
                    viewModel.requestUserLocation()
                }
            }
        }
        .navigationBarBackButtonHidden(true)
    }
    
    private func createAlert(alertItem: AlertItem) -> Alert {
        Alert(title: alertItem.title,
              message: alertItem.message,
              dismissButton: alertItem.dismissButton)
    }

    private var mapLayer: some View {
        let uri = StyleURI(rawValue: "mapbox://styles/geogoapp/clghsbol4005301r7dqsxfu1n")!
        let cameraOptions = CameraOptions(center: viewModel.location, zoom: 17, pitch: 0)
        
        return CustomMapView(markerOffset: $viewModel.markerOffset,
                             currentCenterCoordinate: $viewModel.selectedLocation,
                             viewModel: viewModel,
                             vp: cameraOptions,
                             mapStyle: uri)
        .ignoresSafeArea()
        .onChange(of: viewModel.markerOffset) {
            // The pin is lifted while the map moves; the point counts once it is down again.
            guard viewModel.markerOffset == 0 else { return }
            viewModel.reverseGeocodeIfNeeded(lat: viewModel.selectedLocation.latitude, lon: viewModel.selectedLocation.longitude)
        }
    }

    private var contentViews: some View {
        StatusDependentView(viewModel: viewModel)
    }
    
    
    private var drawerLayer: some View {
        ZStack {
            if viewModel.isDrawerOpen {
                Color.black.opacity(0.5)
                    .edgesIgnoringSafeArea(.all)
                    .onTapGesture {
                        withAnimation {
                            viewModel.isDrawerOpen.toggle()
                        }
                    }
            }
            
            HomeScreenDrawer(isOpen: $viewModel.isDrawerOpen, selectedScreen: $selectedScreen,
                             viewModel: viewModel)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .ignoresSafeArea()
            .navigationDestination(isPresented: Binding(
                get: { selectedScreen != nil },
                set: { isActive in
                    if !isActive {
                        selectedScreen = nil
                    }
                }
            )){
                getDestinationView(for: selectedScreen ?? .myTrips)
            }
        }
    }

    
    
    private func getDestinationView(for destination: DestinationScreen) -> some View {
        @State var paymentMethod: String = getPaymentMethod()

        switch destination {
            case .myTrips:
                if viewModel.addressHistoryResponse != nil {
                    return AnyView(MyTripsScreen(viewModel: viewModel))
                }else {
                    return AnyView(PaymentScreen(paymentMethod: $paymentMethod))
                }
                
            case .paymentMethod:
                return AnyView(PaymentScreen(paymentMethod: $paymentMethod))
            case .discount:
                return AnyView(DiscountScreen(vm: viewModel))
            case .profile:
                return AnyView(ProfileScreen(viewModel: viewModel))
            case .news:
                return AnyView(NewsScreen(vm: viewModel))
            case .aboutApp:
                return AnyView(AboutAppScreen())
        }
    }

}
