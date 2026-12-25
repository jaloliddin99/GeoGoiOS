import Foundation

/// A ride the passenger is asked about once it is over.
struct EndedRide: Identifiable, Equatable {
    let id: Int64
}

extension MainViewModel {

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

private struct RatingBody: Encodable {
    let rate: Int
    let comment: String?
}
