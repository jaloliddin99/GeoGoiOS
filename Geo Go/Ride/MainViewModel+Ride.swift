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
}
