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
}

private extension RideBill {
    func with(bonus: Double) -> RideBill { RideBill(amount: toPay + bonus, fixed: nil, usedBonuses: bonus) }
}
