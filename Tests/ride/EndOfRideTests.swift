import Foundation

func endOfRideTests() async {
    check("price minus bonus", RideBill(amount: 25000, fixed: nil, usedBonuses: 2000), RideBill(amount: 23000, fixed: nil, usedBonuses: 0).with(bonus: 2000))
    check("fixed price counts", RideBill(amount: 25000, fixed: 30000, usedBonuses: nil).toPay, 30000)
    check("never below nothing", RideBill(amount: 1000, fixed: nil, usedBonuses: 2000).toPay, 0)
    check("sum in groups", RideBill.text(1234567.6), "1 234 568")
    check("small sum", RideBill.text(500), "500")
    check("no sum", RideBill.text(0), "0")
    check("thousands", RideBill.text(25000), "25 000")

    var answers: [(state: Int, bill: RideBill)?] = [
        nil, (4, RideBill(amount: 1, fixed: nil, usedBonuses: nil)), (5, RideBill(amount: 2, fixed: nil, usedBonuses: nil)),
    ]
    let bill = await RideBill.finished(pause: 0) { answers.removeFirst() }
    check("asked until the ride is over", bill?.toPay, 2)
    var asked = 0
    let never = await RideBill.finished(tries: 3, pause: 0) { asked += 1; return nil }
    check("never told", never, nil)
    check("gives up", asked, 3)

    let name = "geogo-ride-tests"
    let settings = UserDefaults(suiteName: name)!
    settings.removePersistentDomain(forName: name)
    defer { settings.removePersistentDomain(forName: name) }
    let memory = RideMemory(settings: settings)
    let now = Date()
    func rating(_ user: Int, _ order: Int64, _ stars: Int, daysAgo: Double = 0) -> PendingRating {
        PendingRating(userId: user, orderId: order, stars: stars, comment: "", givenAt: now.addingTimeInterval(-daysAgo * 86400))
    }
    memory.keep(rating(1, 10, 5))
    memory.keep(rating(1, 10, 2))
    memory.keep(rating(2, 11, 4))
    memory.keep(rating(1, 12, 3, daysAgo: 8))
    check("second rating replaces the first, old ones go", memory.waiting(userId: 1, now: now).map(\.stars), [2])
    check("another passenger's rating stays", memory.ratings.map(\.orderId), [10, 11])
    memory.forget(memory.waiting(userId: 1, now: now)[0])
    check("sent", memory.waiting(userId: 1, now: now).count, 0)

    memory.rememberOpen(191000232578408)
    memory.rememberOpen(191000232578408)
    memory.rememberOpen(0)
    check("open order once", memory.openOrders, [191000232578408])
    memory.forgetOpen(191000232578408)
    check("ended order forgotten", memory.openOrders, [])

    check("taken", RideMemory.isFinal(204), true)
    check("refused for good", RideMemory.isFinal(404), true)
    check("wrong clock", RideMemory.isFinal(401), false)
    check("server's own failure", RideMemory.isFinal(500), false)
    check("no answer", RideMemory.isFinal(nil), false)
}

private extension RideBill {
    func with(bonus: Double) -> RideBill { RideBill(amount: toPay + bonus, fixed: nil, usedBonuses: bonus) }
}
