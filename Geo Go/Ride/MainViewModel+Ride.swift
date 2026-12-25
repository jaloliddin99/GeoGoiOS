import CoreLocation
import SwiftUI

/// A ride the passenger is asked about once it is over.
struct EndedRide: Identifiable, Equatable {
    let id: Int64
}

/// Which place of an order is being chosen.
enum PlaceChoice: String, Identifiable {
    case pickup, destination, stop

    var id: String { rawValue }
}

extension MainViewModel {

    // MARK: - Places

    /// Where the passenger's last rides went.
    var recentPlaces: [RecentPlace] {
        RecentPlace.distinct((addressHistoryResponse ?? []).compactMap { order in
            guard let place = order.route.last, let position = place.position else { return nil }
            return RecentPlace(name: place.name, latitude: position.lat, longitude: position.lon)
        })
    }

    func metersAway(_ place: RecentPlace) -> Double {
        location.distance(to: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
    }

    func minutesAway(_ place: RecentPlace) -> Int { calAvgTime(aDistance: metersAway(place), speed: speed) }

    /// The addresses of the order: as they were chosen, or after a restart as the server has them.
    var routeNames: [String] {
        if status < 2 || !locationHolder.isEmpty { return locationHolder.map(\.addressName) }
        return (getOrderDetail?.route ?? []).map { $0.point.info.alias ?? "" }
    }

    func signedHeaders(_ signature: GenerateReturn) -> [String: String] {
        [
            "Accept-Language": DataHolder.lang,
            "Hive-Profile": Constants.HIVE_PROFILE,
            "Date": signature.data,
            "Authentication": signature.hmac,
        ]
    }

    /// The order as the server has it now, and the status of the answer; without an answer there is neither.
    func readOrder(_ orderId: Int64) async -> (order: OrderInfo?, status: Int?) {
        guard let request = generateResponse?.generateHmacDataForOrderId(id: Constants.GET_ORDER_DETAILS, orderId: orderId) else {
            return (nil, nil)
        }
        let answer = await NetworkService.shared.answer("GET", request.url, headers: signedHeaders(request))
        let order = answer.isSuccess ? try? JSONDecoder().decode(OrderInfo.self, from: answer.data) : nil
        return (order, answer.status)
    }

    // MARK: - Before the ride

    /// Tells the waiting driver that the passenger is coming out.
    func sayComing() {
        let orderId = DataHolder.orderId
        guard coming == .ready, let request = generateResponse?.generateHmacDataForOrderId(id: "coming", orderId: orderId) else { return }
        coming = .sending
        Task { @MainActor [weak self] in
            guard let headers = self?.signedHeaders(request) else { return }
            let answer = await NetworkService.shared.answer("GET", request.url, headers: headers)
            guard let self else { return }
            // The ride may have started meanwhile, and then there is no button any more.
            if self.coming == .sending, orderId == DataHolder.orderId { self.coming = answer.isSuccess ? .sent : .ready }
            if !answer.isSuccess { self.alertItem = AlertContext.unableToComplete }
        }
    }

    /// False when the server takes no more positions of this order.
    func sendPosition(_ place: CLLocationCoordinate2D, orderId: Int64) async -> Bool {
        guard let request = generateResponse?.generateHmacDataForOrderId(id: "position", orderId: orderId) else { return false }
        var headers = signedHeaders(request)
        headers["X-Hive-GPS-Position"] = "\(place.latitude) \(place.longitude)"
        let answer = await NetworkService.shared.answer("PUT", request.url, headers: headers)
        return PositionSending.goesOn(after: answer.status)
    }

    // MARK: - During the ride

    /// Changes where the ride goes and reads the order again: its price follows the route. False when it did not work.
    @MainActor
    func changeRoute(_ change: RouteChange, orderId: Int64, name: String, lat: Double, lon: Double) async -> Bool {
        guard orderId == DataHolder.orderId, let reading = generateResponse?.signTracking(orderId: orderId) else { return false }
        // This version of the order has its places the way the server takes them back, with everything it knows of them.
        let order: OrderPlaces? = await NetworkService.shared.read(reading.url, headers: signedHeaders(reading))
        guard let route = order?.route, !route.isEmpty,
              let request = generateResponse?.generateHmacDataForOrderId(id: "editOrderRoute", orderId: orderId) else { return false }

        let place = ClientAddress(
            address: SearchedAddress(name: name, components: nil, types: nil, position: SearchPosition(lat: lat, lon: lon)),
            entrance: nil, flat: nil, comment: nil, pickupPointId: nil
        )
        var headers = signedHeaders(request)
        headers["X-Hive-GPS-Position"] = "\(DataHolder.location.latitude) \(DataHolder.location.longitude)"
        let body = try? JSONEncoder().encode(OrderPlaces(route: change.stops(of: route, with: place)))
        let answer = await NetworkService.shared.answer("PUT", request.url, headers: headers, body: body)
        if answer.isSuccess, orderId == DataHolder.orderId { getOrderDetails(orderId: orderId, true) }
        return answer.isSuccess
    }

    // MARK: - Cancelling

    /// Cancels the order first and asks for the reason afterwards. Until the server agrees, the order stays on screen.
    func cancelMyOrder() {
        let orderId = DataHolder.orderId
        guard !isLoading, let request = generateResponse?.generateHmacDataForOrderId(id: "cancelOrder", orderId: orderId) else { return }
        let hadDriver = status > 2
        isLoading = true
        Task { @MainActor [weak self] in
            guard let headers = self?.signedHeaders(request) else { return }
            let answer = await NetworkService.shared.answer("DELETE", request.url, headers: headers)
            guard let self else { return }
            self.isLoading = false
            guard answer.isSuccess else {
                self.alertItem = AlertItem(title: Text("order_not_cancel".localize()), message: Text(""), dismissButton: .default(Text("OK")))
                return
            }
            RideMemory().forgetOpen(orderId)
            if orderId == DataHolder.orderId { self.orderEnded() }
            if hadDriver { self.cancelledRide = EndedRide(id: orderId) }
        }
    }

    /// Tells the feedback server why. The order is cancelled already, so nothing depends on this arriving.
    func sendCancelReason(_ orderId: Int64, reason: String) {
        guard let server = UserDefaults.standard.string(forKey: Constants.chatUrl), !server.isEmpty else { return }
        let body = FeedBackPostModel(complainent: getUserPhone(), message: reason, orderId: orderId, type: "toOrder")
        Task {
            _ = await NetworkService.shared.answer("POST", server + "/api/v1/complains", body: try? JSONEncoder().encode(body))
        }
    }

    // MARK: - The price

    /// What the ride cost. The order itself is asked: what the app remembers is gone after a restart, or of another ride.
    func rideBill(_ orderId: Int64) async -> RideBill? {
        await RideBill.finished { [weak self] in
            guard let order = await self?.readOrder(orderId).order else { return nil }
            return (order.state, RideBill(amount: order.cost.amount, fixed: order.cost.fixed, usedBonuses: order.usedBonuses))
        }
    }

    func showPriceOnLockScreen(_ bill: RideBill) async {
        await ActivityManager.shared.startFinishOrderActivity(
            orderAmount: "\(RideBill.text(bill.toPay)) \(getCurrencySymbol())",
            bonusAmount: bill.bonus > 0 ? "\(RideBill.text(bill.bonus)) \(getCurrencySymbol())" : nil,
            regNum: carNumber ?? ""
        )
    }

    // MARK: - The rating

    /// Kept until the server has it: the ride may end where there is no internet.
    func rateRide(_ orderId: Int64, stars: Int, comment: String) {
        RideMemory().keep(PendingRating(
            userId: UserDefaults.standard.integer(forKey: Constants.userLoginId),
            orderId: orderId,
            stars: stars,
            comment: comment.trimmingCharacters(in: .whitespacesAndNewlines),
            givenAt: Date()
        ))
        sendWaitingRatings()
    }

    /// Sends the ratings that could not be sent before, one after another.
    func sendWaitingRatings() {
        let before = ratingsTask
        ratingsTask = Task { @MainActor [weak self] in
            await before?.value
            let memory = RideMemory()
            for rating in memory.waiting(userId: UserDefaults.standard.integer(forKey: Constants.userLoginId)) {
                guard let request = self?.generateResponse?.signFeedback(orderId: rating.orderId),
                      let headers = self?.signedHeaders(request) else { return }
                let answer = await NetworkService.shared.answer(
                    "POST", request.url, headers: headers,
                    body: try? JSONEncoder().encode(RatingBody(rate: rating.stars, comment: rating.comment.isEmpty ? nil : rating.comment))
                )
                if RideMemory.isFinal(answer.status) { memory.forget(rating) }
            }
        }
    }

    // MARK: - Rides that ended while nobody was looking

    /// Finds out how the remembered orders ended, now that the server lists none as running. One whose answer does not
    /// come stays remembered for the next time.
    func checkEndedRides() {
        for orderId in RideMemory().openOrders.sorted() {
            Task { @MainActor [weak self] in
                guard let (order, status) = await self?.readOrder(orderId), let self else { return }
                let isOnScreen = self.status > 1 && orderId == DataHolder.orderId
                switch order?.state {
                    case 5:
                        // Anything else on screen comes first; the ride stays remembered until then.
                        guard isOnScreen || self.status == 0, self.finishedRide == nil else { return }
                        self.askForRating(orderId)
                    case 6, 7:
                        RideMemory().forgetOpen(orderId)
                    default:
                        guard order == nil, status.map({ !(200..<300).contains($0) }) ?? false, RideMemory.isFinal(status) else { return }
                        RideMemory().forgetOpen(orderId)
                }
                if isOnScreen { self.orderEnded() }
            }
        }
    }

    /// Asked once for each ride, whether the passenger answers or not.
    func askForRating(_ orderId: Int64) {
        RideMemory().forgetOpen(orderId)
        finishedRide = EndedRide(id: orderId)
    }
}

private struct OrderPlaces: Codable {
    let route: [ClientAddress]
}

private struct RatingBody: Encodable {
    let rate: Int
    let comment: String?
}
