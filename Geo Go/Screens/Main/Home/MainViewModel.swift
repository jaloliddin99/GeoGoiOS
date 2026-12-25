//
//  MainScreenViewModel.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 30/06/24.
//

import Foundation
import Combine
import SwiftUI
@_spi(Experimental) import MapboxMaps
import SocketIO
import ActivityKit
import RideTrackingShared

final class MainViewModel: ObservableObject {
    
    @Published var isDrawerOpen = false
    @Published var markerOffset: CGFloat = 0
    /// The place of the order that is being searched for.
    @Published var placeChoice: PlaceChoice?
    @Published var isShowBonusDialog = false
    @Published var isShowingMain = false
    @Published var showCancelOrderAlert = false
    /// The order the passenger has just cancelled although a driver was coming: the reason is asked.
    @Published var cancelledRide: EndedRide?
    @Published var bottomSheetShown = false
    /// The ride that has just ended: its price is shown and its driver rated.
    @Published var finishedRide: EndedRide?
    /// The ratings being sent now.
    var ratingsTask: Task<Void, Never>?
    @Published var showBonusDialog = false
    @Published var showTariffDetailsDialog = false
    @Published var location: CLLocationCoordinate2D = DataHolder.location
    @Published var selectedLocation: CLLocationCoordinate2D = DataHolder.location
    @Published var refocusButtonListener = false
    /// How much of the map the panel at its foot covers, without the strip under the home indicator.
    @Published var panelHeight: CGFloat = 250
    /// Asks the map to show all of the route, or to go to a pickup that was chosen by its name.
    let wholeRouteAsked = PassthroughSubject<Void, Never>()
    let mapMoves = PassthroughSubject<CLLocationCoordinate2D, Never>()
    @Published var discountModel: DiscountModel?
    var isSetLocations = false
    @Published var status: Int = DataHolder.status {
        didSet {
            DataHolder.status = status
            if status == 1 {
                serviceTariffRequest()
                drawPlannedRoute()
            }
            // The next order starts with the first tariff again.
            if status == 0 {
                routeCoordinates = nil
                if let first = tariff?.tariffs?.first { chooseTariff(first) }
            }
        }
    }

    func setStatus(value: Int) {
        DataHolder.status = value
        status = value
    }
    
    init() {
        MapboxOptions.accessToken = "pk.eyJ1IjoiZ2VvZ29hcHAiLCJhIjoiY2xnaHJleWNyMGRvczNkbGY2Ym41eHY3NyJ9.xI3D0Q4YyqNxCl8j1c7kZg"
        
        setupSocket()
        initMain()
        observeLocationUpdates()
        observeScreen()
        startMainLocationTimer()
        serviceTariffRequest()
    }
    
    private(set) var generateResponse: GenerateResponse?
    
    func initMain() {
        let url = UserDefaults.standard.string(forKey: Constants.clientApi) ?? ""
        let userId = UserDefaults.standard.integer(forKey: Constants.userLoginId)
        let userToken = UserDefaults.standard.string(forKey: Constants.userLoginKey) ?? ""

        // Nobody has logged in yet: every request would be refused.
        guard !url.isEmpty, !userToken.isEmpty else {
            generateResponse = nil
            return
        }
        generateResponse = GenerateResponse(userId: userId, userToken: userToken, mainUrl: url)
        getClientOrders()
        sendWaitingRatings()
        
        addressHistory()
        getBonusResponse(lat: DataHolder.location.latitude, lon: DataHolder.location.longitude)
    }
    
    /// Call once the login has been saved. This object lives as long as the app, so it was made without one.
    func signedIn() {
        isProfileDeleted = nil
        initMain()
        attachUser()
        serviceTariffRequest()
    }

    /// Forgets the passenger: what is saved, and what this object still holds.
    func signOut() {
        Task { @MainActor in await Signup.current?.account.logout() }
        generateResponse = nil
        stopSharing()
        OrderChat.shared.disconnect()
        Task { @MainActor in InAppCalls.logout() }
        setDefaults()
        tracking.stop()
        DataHolder.orderId = 0
        locationHolder = []
        addressHistoryResponse = nil
        sOrderInfo = nil
        tariff = nil
        image = nil
        bonusResponse = Self.noBonus
        if let appDomain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: appDomain)
        }
        UserDefaults.standard.set(false, forKey: Constants.isUserLoggedIn)
    }

    /// The app loads much on its own; being offline is then no reason for an alert on every request.
    private func showProblem(_ error: APError) {
        if case .unableToComplete = error { return }
        alertItem = AlertContext.item(for: error)
    }
    
    var FLAG_LOCATION_REQUESTED: Bool = false
    
    private var cancellables = Set<AnyCancellable>()
    
    private func observeLocationUpdates() {
        locationManager.$location
            .compactMap { $0?.coordinate }
            .sink { [weak self] coordinate in
                guard let self = self else { return }
                self.location = coordinate
                checkAndSendLocationUpdate(coordinate)
                if FLAG_LOCATION_REQUESTED {
                    self.selectedLocation = coordinate
                    reverseGeocodeIfNeeded(lat: coordinate.latitude, lon: coordinate.longitude)
                    refocusButtonListener.toggle()
                    FLAG_LOCATION_REQUESTED = false
                }
            }
            .store(in: &cancellables)
    }
    
    func requestUserLocation() {
        locationManager.requestLocation()
    }

    func reverseGeocodeIfNeeded(lat: Double, lon: Double) {
        // With a destination chosen the pin is gone from the map, and the pickup stays where it was put.
        if status == 0 || (status == 1 && locationHolder.count < 2) {
            choosePickup(lat: lat, lon: lon)
            serviceTariffRequest()
        }
    }
    
    
    private var mainLocationTimer: Timer?
    
    private func startMainLocationTimer() {
        stopMainLocationTimer()
        mainLocationTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true, block: { _ in
            self.requestUserLocation()
        })
    }
    
    private func stopMainLocationTimer() {
        mainLocationTimer?.invalidate()
        mainLocationTimer = nil
    }
    
    private var lastSentLocation: CLLocationCoordinate2D?
    private let movementThreshold: CLLocationDistance = 50

    private func checkAndSendLocationUpdate(_ newLocation: CLLocationCoordinate2D) {
        
        guard let lastLocation = lastSentLocation else {
            reverseGeocodeIfNeeded(lat: newLocation.latitude, lon: newLocation.longitude)
            lastSentLocation = newLocation
            return
        }
        
        let distance = lastLocation.distance(to: newLocation)
        
        if distance >= movementThreshold {
            // The passenger walks on; the pickup stays the point under the pin.
            if status == 0 || status == 1 { serviceTariffRequest() }
            lastSentLocation = newLocation
        }
    }
    
    
    @Published var isLoading = false
    @Published var alertItem: AlertItem?

    /// While the pickup point is chosen but its address is still being looked up.
    @Published var isNamingPickup = false
    private var addressTask: Task<Void, Never>?

    /// Makes this point the pickup, whatever becomes of its name. A newer point replaces the one before.
    private func choosePickup(lat: Double, lon: Double) {
        let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        let lang = DataHolder.lang
        let server = UserDefaults.standard.string(forKey: Constants.reverse) ?? ""
        setPickup(point, name: PickupAddress.pointName(lang: lang))
        isNamingPickup = true

        addressTask?.cancel()
        addressTask = Task { @MainActor [weak self] in
            let name = await PickupAddress.name(of: point, server: server, lang: lang)
            guard let self, !Task.isCancelled else { return }
            self.isNamingPickup = false
            // An order made meanwhile keeps the pickup it was made with.
            if self.status == 0 || self.status == 1 { self.setPickup(point, name: name) }
        }
    }

    private func setPickup(_ point: CLLocationCoordinate2D, name: String) {
        let pickup = UserSelectedAddress(addressName: name, addressLocation: point)
        if status == 0 || locationHolder.isEmpty {
            locationHolder = [pickup]
        } else {
            locationHolder[0] = pickup
        }
    }
    
    
    @Published var addressHistoryResponse: [ShortOrderInfo]?
    
    func addressHistory() {
        guard let responseDetails = generateResponse?.generateHmacData(id: Constants.HISTORY) else { return }
        
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            method: "GET",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            completed: handleAddressHistoryResponse as (Result<[ShortOrderInfo], APError>) -> Void)
    }
    
    private func handleAddressHistoryResponse<T: Decodable>(_ result: Result<T, APError>) {
        DispatchQueue.main.async { [self] in
            self.isLoading = false
            
            switch result {
                case .success(let response):
                    if let appetizers = response as? [ShortOrderInfo] {
                        self.addressHistoryResponse = appetizers
                    }
                case .failure(let error):
                    showProblem(error)
            }
        }
    }
    
    
    @Published var dateOrderHistory: DateOrderHistory?
    
    func dateOrderHistory(id: Int64, location: CLLocationCoordinate2D) {
        guard let responseDetails = generateResponse?.generateHmacDataForOrderId(id: Constants.FINISHED, orderId: id) else { return }
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            method: "GET",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
                "X-Hive-GPS-Position": "\(location.latitude) \(location.longitude)",
            ],
            completed: { [weak self] (result: Result<DateOrderHistory, APError>) in
                self?.handleDateOrderHistoryResponse(result, with: id)
            }
        )
    }
        
    private func handleDateOrderHistoryResponse<T: Decodable>(_ result: Result<T, APError>, with body: Int64) {
        DispatchQueue.main.async { [self] in
            switch result {
                case .success(let response):
                    if let response = response as? DateOrderHistory {
                        self.dateOrderHistory = response
                        var shortOrderInfo = self.addressHistoryResponse
                        if shortOrderInfo != nil {
                            setShortOrderInfoProperties(res: dateOrderHistory!, list: &shortOrderInfo!, orderId: body)
                            self.addressHistoryResponse = shortOrderInfo
                        }
                    }
                case .failure(_): break
            }
        }
    }
    
    
    @Published var estimateResponse: EstimateResponse?
    
    func serviceEstimateRide(body: EstimateRideRequest) {
        

        guard let responseDetails = generateResponse?.generateHmacData(id: Constants.ESTIMATE) else { return }
        
        guard let requestBodyData = try? JSONEncoder().encode(body) else {
            print("Failed to encode request body")
            return
        }
        
        print("response.tariffs getEstimateRideRequest")

        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            body: requestBodyData,
            method: "POST",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            isPrintable: true,
            completed: { [weak self] (result: Result<EstimateResponse, APError>) in
                self?.handleserviceEstimateRideRequestResponse(result, with: body)
            }
        )
    }
    
    
    func getNearDrivers(tariffId: Int64){
        guard let responseDetails = generateResponse?.generateHmacData(id: "drivers") else { return }
        
        let paymentMethod: [String: Any] = [
            "kind": "cash"
        ]
        let body: [String: Any] = [
            "paymentMethod": paymentMethod,
            "tariff": tariffId
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: body, options: []) else {
            return
        }
        
        
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            body: jsonData,
            method: "POST",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
                "X-Hive-GPS-Position": "\(location.latitude) \(location.longitude)",
            ],
            completed: { [weak self] (result: Result<[NDriver], APError>) in
                self?.handleNearDriversResponse(result, with: tariffId)
            }
       )
    }
        
    private func handleNearDriversResponse<T:Decodable>(_ result: Result<T,APError>, with tariffId: Int64) {
        DispatchQueue.main.async {
            switch result {
                case .success(let response):
                    if let res = response as? [NDriver] {
                        var tariffs = self.tariff?.tariffs
                        if tariffs != nil {
                            changeDistance(response: res, tariffId: tariffId, list: &tariffs!, clientLocation: self.locationHolder.first?.addressLocation ?? self.location)
                            self.tariff?.tariffs = tariffs
                        }
                    }
                    
                case .failure(_): break
                    
            }
        }
    }
    
    
    private func handleserviceEstimateRideRequestResponse<T: Decodable>(_ result: Result<T, APError>, with body: EstimateRideRequest) {
        DispatchQueue.main.async { [self] in
            self.isLoading = false
            
            switch result {
                case .success(let response):
                    if let response = response as? EstimateResponse {
                        print("response.tariffs getEstimateRideRequest success")

                        self.estimateResponse = response
                        var tariffs = tariff?.tariffs
                        if tariffs != nil {
                            estimateResponse?.cost.type = String(body.tariff)
                            changeCost(res: estimateResponse!, list: &tariffs!)
                            tariff?.tariffs = tariffs
                            print("response.tariffs getEstimateRideRequest success updated")

                        }
                    }
                    
                case .failure(let error):
                    showProblem(error)
            }
        }
    }
    
    
    @Published var tariff: ServiceResponse?
    /// The tariff the car will be ordered with.
    @Published private(set) var chosenTariffId: Int64?

    var chosenTariff: ServiceTariff? { tariff?.tariffs?.first { $0.id == chosenTariffId } }

    /// How soon a car can be at the pickup; nil while that is not known or no car is near.
    var pickupMinutes: Int? {
        (chosenTariff ?? tariff?.tariffs?.first)?.minArriveTime.flatMap { $0 > 0 ? $0 : nil }
    }

    func chooseTariff(_ tariff: ServiceTariff) {
        // The wishes belong to the tariff they were chosen for.
        if chosenTariffId != tariff.id { chosenOptions = [] }
        chosenTariffId = tariff.id
        DataHolder.tariffId = tariff.id
        DataHolder.selectedTariff = tariff
        UserDefaults.standard.set(tariff.minCost, forKey: Constants.MIN_COST)
        UserDefaults.standard.set(convertTariff(lang: DataHolder.lang, data: tariff), forKey: Constants.TARIFF)
        UserDefaults.standard.set(tariff.icon, forKey: Constants.TARIFF_ICON)
    }

    /// What the passenger wishes for this order. The price depends on the options.
    @Published var chosenOptions: Set<Int64> = [] {
        didSet { DataHolder.option = chosenOptions.sorted() }
    }
    @Published var comment = "" {
        didSet { DataHolder.globalComment = comment }
    }
    @Published var otherPassenger: UserNameAndPhone?

    var wishCount: Int { chosenOptions.count + (comment.isEmpty ? 0 : 1) + (otherPassenger == nil ? 0 : 1) }

    private func forgetWishes() {
        chosenOptions = []
        comment = ""
        otherPassenger = nil
    }
    @Published var serviceNotAvailable: Bool = false
    
    func serviceTariffRequest() {
        guard let responseDetails = generateResponse?.generateHmacData(id: "getAvailableService") else { return }
        let body = PaymentMethodParent(prevServiceId: "", paymentMethod: Constants.paymentMethod)
        guard let requestBodyData = try? JSONEncoder().encode(body) else {
            print("Failed to encode request body")
            return
        }
        
        
        let lat = location.latitude
        let lon = location.longitude
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            body: requestBodyData,
            method: "POST",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "X-Hive-GPS-Position": "\(lat) \(lon)",
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            completed: handleServiceTariffRequestResponse as (Result<ServiceResponse, APError>) -> Void)
    }
    
    private func handleServiceTariffRequestResponse<T: Decodable>(_ result: Result<T, APError>) {
        DispatchQueue.main.async { [self] in
            self.isLoading = false
            
            switch result {
                case .success(let response):
                    if let response = response as? ServiceResponse {
                        // How far the cars are is asked again below; until then the last answer stands.
                        let minutes = (self.tariff?.tariffs ?? []).reduce(into: [:]) { $0[$1.id] = $1.minArriveTime }
                        var response = response
                        response.tariffs = response.tariffs?.map { tariff in
                            var tariff = tariff
                            tariff.minArriveTime = tariff.minArriveTime ?? minutes[tariff.id]
                            return tariff
                        }
                        self.tariff = response
                        if let tariffs = response.tariffs, !tariffs.isEmpty {
                            serviceNotAvailable = false
                            self.discountModel = optionBonus(serviceResponse: tariff!, lang: DataHolder.lang)
                            DataHolder.serviceTariffConstant = response.tariffs
                            // The list comes again whenever the passenger walks on; what they chose stays chosen.
                            chooseTariff(tariffs.first { status == 1 && $0.id == chosenTariffId } ?? tariffs[0])
                            DataHolder.listOptions.removeAll()
                            DataHolder.listOptions.append(contentsOf: dataSelect(data: response.tariffs!))
                            response.tariffs?.forEach({ tariff in
                                
                                let estimate = getEstimateRideRequest(
                                    serviceTariff: tariff,
                                    route: mapToRouteCoordinates(addresses: locationHolder))
                                
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    self.serviceEstimateRide(body: estimate)
                                    self.getNearDrivers(tariffId: tariff.id)
                                }
                            })
                        } else {
                            serviceNotAvailable = true
                        }
                        
                    }
                    
                case .failure(let error):
                    showProblem(error)
            }
        }
    }
    
    @Published var routeCoordinates: [MyPoint]?
    
    private var plannedRouteTask: Task<Void, Never>?

    /// Draws the way through the chosen addresses, before the order is made.
    private func drawPlannedRoute() {
        guard status == 1, locationHolder.count > 1 else { return }
        let stops = locationHolder.map(\.addressLocation)
        routeCoordinates = nil
        plannedRouteTask?.cancel()
        plannedRouteTask = Task { @MainActor [weak self] in
            guard let route = await DrivingRoute.through(stops, lang: DataHolder.lang),
                  let self, !Task.isCancelled, self.status == 1 else { return }
            self.routeCoordinates = route.map { MyPoint(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }
    
    
    private static let noBonus = BonusResponse(balance: 0, capabilities: Capabilities(type: "min-max", min: 0, max: 0))
    @Published var bonusResponse: BonusResponse = noBonus
    
    func getBonusResponse(lat: Double, lon: Double) {
        guard let responseDetails = generateResponse?.generateHmacData(id: "bonuses") else { return }
        
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            method: "GET",
            headers: [
                "X-Hive-GPS-Position": "\(lat) \(lon)",
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            completed: handleBonusResponse as (Result<BonusResponse, APError>) -> Void)
    }
    
    private func handleBonusResponse<T: Decodable>(_ result: Result<T, APError>) {
        DispatchQueue.main.async { [self] in
            self.isLoading = false
            
            switch result {
                case .success(let response):
                    if let appetizers = response as? BonusResponse {
                        self.bonusResponse = appetizers
                    }
                    
                case .failure(_): break
            }
        }
    }
    
    @Published var createOrder: CreateOrderResponse?
    
    @Published private(set) var isCreatingOrder = false

    /// Orders a car for the chosen addresses. A second press while the first is on its way does nothing.
    func orderRide(bonus: Double) {
        guard !isCreatingOrder, let pickup = locationHolder.first?.addressLocation else { return }
        DataHolder.option = chosenOptions.sorted()
        // The price came after the tariff was chosen.
        if let chosenTariff { UserDefaults.standard.set(chosenTariff.minCost, forKey: Constants.MIN_COST) }
        createOrder(
            lat: pickup.latitude,
            lon: pickup.longitude,
            createOrderRequest: getCreateOrderRoute(addressList: locationHolder, bonusInt: bonus)
        )
    }

    private func createOrder(lat: Double, lon: Double, createOrderRequest: CreateOrderRequest) {
        guard let responseDetails = generateResponse?.generateHmacData(id: "orders") else { return }
        
        guard let requestBodyData = try? JSONEncoder().encode(createOrderRequest) else {
            return
        }
        self.isLoading = true
        isCreatingOrder = true
        isShowBonusDialog = false
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            body: requestBodyData,
            method: "POST",
            headers: [
                "Accept-Language": DataHolder.lang,
                "X-Hive-GPS-Position": "\(lat) \(lon)",
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            completed: handlecreateOrderResponse as (Result<CreateOrderResponse, APError>) -> Void)
    }
    
    private func handlecreateOrderResponse<T: Decodable>(_ result: Result<T, APError>) {
        DispatchQueue.main.async { [self] in
            self.isLoading = false
            isCreatingOrder = false
            
            switch result {
                case .success(let response):
                    if let appetizers = response as? CreateOrderResponse {
                        status = 2
                        self.createOrder = appetizers
                        DataHolder.orderId = appetizers.id
                        RideMemory().rememberOpen(appetizers.id)
                        forgetWishes()
                        getOrderDetails(orderId: appetizers.id)
                    }
                case .failure(let error):
                    // The passenger pressed the button and is waiting: say so, whatever the reason.
                    alertItem = AlertContext.item(for: error)
            }
        }
    }
    
    
    func getClientOrders() {
        guard let responseDetails = generateResponse?.generateHmacData(id: Constants.ORDERS_GET) else { return }
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            method: "GET",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ],
            completed: handleClientOrdersResponse as (Result<[ShortOrderInfo], APError>) -> Void)
    }
    
    private func handleClientOrdersResponse<T: Decodable>(_ result: Result<T, APError>) {
        DispatchQueue.main.async { [self] in
            switch result {
                case .success(let response):
                    if let res = response as? [ShortOrderInfo] {
                        filterClientOrders(res: res)
                    }
                case .failure(let error):
                    showProblem(error)
            }
        }
    }
    
    
    
        
    private func filterClientOrders(res: [ShortOrderInfo]) {
        let running = res.filter { $0.state < 5 && $0.id != endedOrder }
        running.forEach { RideMemory().rememberOpen($0.id) }
        guard let order = running.max(by: { $0.state < $1.state }) else {
            // One of them may have finished while the app was closed, and waits to be rated.
            checkEndedRides()
            return
        }
        // The one on screen is followed already; only a change nobody told of is news.
        if status > 1, let current = running.first(where: { $0.id == DataHolder.orderId }) {
            if current.state != shownState { getOrderDetails(orderId: current.id) }
            return
        }
        DataHolder.orderId = order.id
        getOrderDetails(orderId: order.id)
    }

    
    @Published var getOrderDetail: OrderInfo?
    var carNumber: String?=nil
    
    /// `stopLoop` is for a status that is being handled already: only the details are missing then.
    func getOrderDetails(orderId: Int64, _ stopLoop: Bool = false) {
        guard let responseDetails = generateResponse?.generateHmacDataForOrderId(id: Constants.GET_ORDER_DETAILS, orderId: orderId) else { return }
        
        NetworkService.shared.sendRequest(
            url: responseDetails.url,
            method: "GET",
            headers: [
                "Accept-Language": DataHolder.lang,
                "Hive-Profile": Constants.HIVE_PROFILE,
                "Date": responseDetails.data,
                "Authentication": responseDetails.hmac,
            ]
        ) { [weak self] (result: Result<OrderInfo, APError>) in
            DispatchQueue.main.async {
                // A slow answer about an order that has ended meanwhile is of no use any more.
                guard let self, case .success(let order) = result, orderId == DataHolder.orderId else { return }
                if stopLoop, self.status < 2 { return }
                self.orderLoaded(order, id: orderId, showStatus: !stopLoop)
            }
        }
    }

    private func orderLoaded(_ order: OrderInfo, id: Int64, showStatus: Bool) {
        let oldStops = getOrderDetail?.route.map { [$0.point.coordinates.lat, $0.point.coordinates.lon] }
        // The ride goes somewhere else now, so the line on the map does too.
        if let oldStops, oldStops != order.route.map({ [$0.point.coordinates.lat, $0.point.coordinates.lon] }) { forgetDriveRoute() }
        getOrderDetail = order
        coming = coming.after(state: order.state, isComing: order.isComing)
        loadDriverPhoto(order)
        if let car = order.assignee?.car {
            carNumber = car.regNum
            UserDefaults.standard.setValue(car.regNum, forKey: Constants.DRIVER_CAR_NUM)
            if order.state == 2, let pickup = order.route.first?.point.coordinates {
                let start = driverPlace ?? location
                Task {
                    await ActivityManager.shared.startActivity(
                        initialLat: start.latitude, initialLon: start.longitude,
                        clientLat: pickup.lat, clientLon: pickup.lon,
                        regNum: car.regNum, brand: car.brand, model: car.model, color: car.color, speed: 12.0
                    )
                }
            }
        }
        if showStatus {
            handleUIByOrderStatus(order.state)
            if order.state < 5 { sendUserOrderIdAndLocs(orderId: id) }
        }
        // The line may have been waiting for the order: its pickup, its destination or its driver's place.
        askForDriveRoute()
    }
    
    
    func deleteProfile() {
        let url = "https://feed.geogo.io/api/v1/delete-account"

        NetworkService.shared.sendRequest(
            url: url,
            method: "POST",
            completed: handleClientDeleteProfileResponse as (Result<DeleteProfile, APError>) -> Void
        )
    }
    
    @Published var isProfileDeleted: Bool?

    private func handleClientDeleteProfileResponse<T: Decodable>( _ result: Result<T, APError>) {
        DispatchQueue.main.async {
            switch result {
                case .success:
                    self.signOut()
                    self.isProfileDeleted = true
                   
                case .failure(let error):
                    self.showProblem(error)
            }
        }
    }
    
    @Published var sOrderInfo: SOrderInfo?

    /// Where the driver is; nil while that is not known.
    @Published private(set) var driverPosition: DriverPosition?
    /// The line on the map from the driver to where the ride goes next.
    @Published private(set) var driveLine: [CLLocationCoordinate2D] = []
    /// How long the driver still needs for it.
    @Published private(set) var minutesLeft: Int?

    /// The whole route that `driveLine` is the rest of.
    private var driveRoute: [CLLocationCoordinate2D] = []
    private var routeAskedAt = -Double.infinity
    private var routeTask: Task<Void, Never>?

    /// The order that has just ended. Its last message may come more than once.
    private var endedOrder: Int64?

    @Published var coming: Coming = .hidden

    /// The state of the order, as the server counts them, that is on screen.
    private var shownState = 0

    private lazy var tracking: OrderTracking = {
        let tracking = OrderTracking(
            address: { TrackingAddress(UserDefaults.standard.string(forKey: Constants.clientApiSocket)) },
            sign: { [weak self] in self?.generateResponse?.signTracking(orderId: $0) }
        )
        tracking.onStatus = { [weak self] orderId, status, driver in
            self?.orderStatusChanged(SOrderInfo(
                orderId: Int(orderId),
                driverId: driver?.id ?? "0",
                driverFullName: driver?.name ?? "",
                driverRating: driver?.rating,
                orderStatus: status,
                carNumber: nil
            ))
        }
        tracking.onPosition = { [weak self] in self?.driverMoved($0) }
        return tracking
    }()

    private func observeScreen() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            // While the passenger's place is shared the app keeps running, and so does the card on the lock screen.
            if !self.isLocationSharingEnabled { self.tracking.pause() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.tracking.resume()
            // What ended meanwhile is no longer listed, and a rating may be waiting for the internet.
            self.getClientOrders()
            self.sendWaitingRatings()
        }
    }
    
    @Published var sDriverLists: [SDriverData] = []
    @Published var isLocationSharingEnabled = false
    private var locationManager = LocationManager()
    private lazy var sharing = PositionSharing()
    
     var initialDriverLocation: CLLocationCoordinate2D?
     var clientLocation: CLLocationCoordinate2D?


    
    private var socketManager: SocketManager!
    var socket: SocketIOClient!
    
    static let shared = MainViewModel()
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private func setupSocket() {
        socketManager = SocketManager(
            socketURL: URL(string: "http://185.224.219.1:3007")!,
            config: [
                .log(false),
                .forceWebsockets(true),
                .reconnectAttempts(-1),
                .reconnectWait(10),
                .version(SocketIOVersion(rawValue: 2)!)
            ]
        )
        socket = socketManager.defaultSocket
        socket.on(clientEvent: .connect) { _, _ in
            self.setupInitialListeners()
        }
        connect()
    }
    
    private func setupInitialListeners() {
        
        socket.off("user")
        socket.off("getCars")
        socket.off("listen-order")
        socket.off("update-driver-location")

        
        attachUser()
        attachGetCars()

        if getOrderDetail != nil {
            sendUserOrderIdAndLocs(orderId: DataHolder.orderId)
        }
    }
    
    /// Shows the driver where the passenger is, until the ride starts.
    func updateLocationSharing(_ isEnabled: Bool) {
        guard isEnabled, status == 3 || status == 4 else {
            stopSharing()
            return
        }
        let orderId = DataHolder.orderId
        isLocationSharingEnabled = true
        sharing.start { [weak self] place in
            await self?.sendPosition(place, orderId: orderId) ?? false
        } ended: { [weak self] in
            self?.stopSharing()
        }
    }

    private func stopSharing() {
        sharing.stop()
        isLocationSharingEnabled = false
        // The app was kept running only for this.
        if UIApplication.shared.applicationState == .background { tracking.pause() }
    }
    
    func connect() {
        socket.connect()
    }
    
    func disconnect() {
        socket.disconnect()
        socket.removeAllHandlers()
    }
    
    deinit {
        disconnect()
        NotificationCenter.default.removeObserver(self)
    }
    
    
    func sendUserOrderIdAndLocs(orderId: Int64){
        let message = ModelSend(
            orderId: orderId,
            departureLocation: [DataHolder.location.latitude, DataHolder.location.longitude]
        )
        if let messageData = message.toDictionary() {
            socket.off("listen-order")
            socket.off("getCars")
            sDriverLists = []
            // Regions without a tracking server still use the old one.
            if tracking.isAvailable {
                tracking.follow(orderId)
                return
            }
            socket.emit("listen-order", messageData)
            
            socket.on("listen-order") { [weak self] data, ack in
                if let orderInfo: SOrderInfo = parseSocketData(data: data, type: SOrderInfo.self) {
                    self?.orderStatusChanged(orderInfo)
                }
            }
        }
    }

    private func orderStatusChanged(_ orderInfo: SOrderInfo) {
        let orderId = Int64(orderInfo.orderId)
        guard orderId == DataHolder.orderId, orderId != endedOrder else { return }
        sOrderInfo = orderInfo
        // The first answer after a start repeats what is on screen already.
        let isNews = orderInfo.orderStatus != shownState
        let car = orderInfo.carNumber ?? carNumber ?? orderInfo.driverFullName

        switch orderInfo.orderStatus {
            case 2:
                if isNews { sendRideStatusNotification(status: .assigned, driverName: car, estimatedTime: 2) }
                if !tracking.isAvailable { listenAttachedDriverLocation() }
            case 3:
                if isNews { sendRideStatusNotification(status: .arrived, driverName: car) }
                Task { await ActivityManager.shared.endActivity() }
            case 4:
                if isNews { sendRideStatusNotification(status: .started, driverName: car) }
                if !tracking.isAvailable { listenAttachedDriverLocation() }
            case 5:
                if isNews { sendRideStatusNotification(status: .completed, driverName: car) }
            default:
                break
        }
        if isNews { handleUIByOrderStatus(orderInfo.orderStatus) }
        // The driver, the price and the route may all have changed with the status.
        if (2...5).contains(orderInfo.orderStatus) { getOrderDetails(orderId: orderId, true) }
    }

    /// The driver's last known place: live, or the one that came with the order.
    private var driverPlace: CLLocationCoordinate2D? {
        if let driverPosition { return driverPosition.coordinate }
        guard let place = getOrderDetail?.assignee?.location else { return nil }
        return CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)
    }

    private func driverMoved(_ position: DriverPosition?) {
        driverPosition = position
        guard let position else {
            minutesLeft = nil
            return
        }
        followRoute(position.coordinate)
        Task {
            await ActivityManager.shared.updateDriverLocation(to: position.latitude, lon: position.longitude, speed: position.speed ?? 12)
        }
    }

    /// Shortens the line behind the car. While the driver waits there is no line.
    private func followRoute(_ car: CLLocationCoordinate2D) {
        guard status == 3 || status == 5 else { return }
        guard let progress = RouteProgress(route: driveRoute, car: car),
              progress.metersOffRoute <= RouteProgress.offRouteMeters else {
            askForDriveRoute(isOnOtherWay: true)
            return
        }
        driveLine = progress.ahead
        minutesLeft = progress.minutesAhead
    }

    private func forgetDriveRoute() {
        routeTask?.cancel()
        driveRoute = []
        driveLine = []
        minutesLeft = nil
        routeAskedAt = -.infinity
    }

    /// Asks for the way from the driver to the pickup, or to the destination once the ride has started.
    private func askForDriveRoute(isOnOtherWay: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard status == 3 || status == 5, driveRoute.isEmpty || isOnOtherWay,
              now - routeAskedAt >= RouteProgress.pause,
              let stops = getOrderDetail?.route.map({ $0.toMyPoint().toCLL() }), !stops.isEmpty else { return }

        let way: [CLLocationCoordinate2D]
        if status == 3 {
            guard let driverPlace else { return }
            way = [driverPlace, stops[0]]
        } else {
            guard stops.count > 1 else { return }
            // Which stops are done is not known once the driver has left the route, so it leads to the end of the ride.
            way = driveRoute.isEmpty ? [driverPosition?.coordinate ?? stops[0]] + stops.dropFirst() : [driverPlace ?? stops[0], stops[stops.count - 1]]
        }
        routeAskedAt = now
        let askedIn = status
        routeTask?.cancel()
        routeTask = Task { @MainActor [weak self] in
            guard let route = await DrivingRoute.through(way, lang: DataHolder.lang), route.count > 1,
                  let self, !Task.isCancelled, self.status == askedIn else { return }
            self.driveRoute = route
            self.driveLine = route
            if let car = self.driverPosition?.coordinate { self.followRoute(car) }
        }
    }
    
 
    func attachUser(){
        let message = Message(
            lat: DataHolder.location.latitude,
            long: DataHolder.location.longitude,
            userId: getUserPhone(),
            type: "all"
        )
        
        if let messageData = message.toDictionary() {
            socket.emit("user", messageData)
        }
    }
    
    private func attachGetCars(){
        socket.off("getCars")
        socket.on("getCars"){ data, ack in
            if let cars: [SDriverData] = parseSocketData(data: data, type: [SDriverData].self) {
                DispatchQueue.main.async {
                    self.sDriverLists = cars
                    print("car list size \(cars.count)")
                }
            }
        }
    }
    
    func listenAttachedDriverLocation(){
        socket.off("update-driver-location")
        socket.on("update-driver-location"){ data, ack in
            if let place: SDriverRealTimeData = parseSocketData(data: data, type: SDriverRealTimeData.self) {
                self.driverMoved(DriverPosition(latitude: place.lat, longitude: place.lon, heading: place.bearing, speed: place.speed))
            }
        }
    }

    
    private func handleUIByOrderStatus(_ orderStatus: Int) {
        shownState = orderStatus
        coming = coming.after(state: orderStatus, isComing: nil)
        if (2...4).contains(orderStatus) { OrderChat.shared.connect(DataHolder.orderId) }
        if !(2...3).contains(orderStatus) { stopSharing() }
        forgetDriveRoute()
        switch orderStatus {
            case 1:
                setStatus(value: 2)
            case 2:
                setStatus(value: 3)
                
            case 3:
                setStatus(value: 4)
                
            case 4:
                setStatus(value: 5)
            case 5:
                askForRating(DataHolder.orderId)
                orderEnded()
                
            case 6, 7:
                RideMemory().forgetOpen(DataHolder.orderId)
                orderEnded()
                
            default:
                break
        }
        askForDriveRoute()
    }
    
    func orderEnded() {
        endedOrder = DataHolder.orderId
        stopSharing()
        OrderChat.shared.disconnect()
        tracking.stop()
        setDefaults()
    }

    func setDefaults(){
        // The pin comes back for the next pickup only when there is no destination any more.
        retainFirstElement()
        setStatus(value: 0)
        getOrderDetail = nil
        shownState = 0
        coming = .hidden
        driverPosition = nil
        forgetDriveRoute()
        sOrderInfo = nil
        driverImage = nil
        driverPhotoPhone = nil
        socket.off("listen-order")
        socket.off("update-driver-location")
        attachGetCars()
        Task { await ActivityManager.shared.endActivity() }
    }

    
    /// The driver's photo; the passenger's own is `image`.
    @Published private(set) var driverImage: Image?
    private var driverPhotoPhone: String?

    /// Each driver's photo is looked for once. The order is read again at every change.
    private func loadDriverPhoto(_ order: OrderInfo) {
        guard let phone = order.assignee?.call.numbers?.first, phone != driverPhotoPhone else { return }
        driverPhotoPhone = phone
        driverImage = nil
        let region = UserDefaults.standard.string(forKey: Constants.baseUrl)
        Task { @MainActor [weak self] in
            for address in DriverPhoto.addresses(phone: phone, regionServer: region) {
                let photo = await withCheckedContinuation { found in
                    NetworkService.shared.downloadImage(fromURLString: address) { found.resume(returning: $0) }
                }
                guard let self, self.driverPhotoPhone == phone else { return }
                if let photo {
                    self.driverImage = Image(uiImage: photo)
                    return
                }
            }
        }
    }

    @Published var image: Image? = nil
    
    func loadImage(fromURLString urlString: String) {
        NetworkService.shared.downloadImage(fromURLString: urlString) { uiImage in
            guard let uiImage else { return }
            DispatchQueue.main.async {
                self.image = Image(uiImage: uiImage)
            }
        }
    }
    
    @Published var locationHolder: [UserSelectedAddress] = []
    /// Makes `place` the pickup, the destination or one more stop of the order.
    func choose(_ place: RecentPlace, as choice: PlaceChoice) {
        let point = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let address = UserSelectedAddress(addressName: place.name, addressLocation: point)
        if choice == .pickup {
            addressTask?.cancel()
            isNamingPickup = false
            setPickup(point, name: place.name)
            guard locationHolder.count > 1 else {
                selectedLocation = point
                mapMoves.send(point)
                serviceTariffRequest()
                return
            }
        } else {
            // Without a known place of the passenger, the point under the pin is the pickup.
            if locationHolder.isEmpty { choosePickup(lat: selectedLocation.latitude, lon: selectedLocation.longitude) }
            if choice == .destination, locationHolder.count > 1 {
                locationHolder[locationHolder.count - 1] = address
            } else {
                locationHolder.append(address)
            }
        }
        setStatus(value: 1)
    }
    
    /// Back from the order form to the map: only the pickup is kept.
    func leaveOrderForm() {
        setStatus(value: 0)
        retainFirstElement()
    }
    
    func retainFirstElement() {
        if locationHolder.count > 1 {
            locationHolder.removeSubrange(1..<locationHolder.count)
        }
    }
    


}
