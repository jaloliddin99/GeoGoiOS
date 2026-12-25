import Foundation

/// What a finished ride costs the passenger: `toPay` now, after `bonus` was taken off.
struct RideBill: Equatable {
    let toPay: Double
    let bonus: Double

    init(amount: Double, fixed: Double?, usedBonuses: Double?) {
        bonus = usedBonuses ?? 0
        toPay = max(0, (fixed ?? amount) - bonus)
    }

    /// "25 000": whole sums, in groups of three.
    static func text(_ sum: Double) -> String {
        let digits = String(Int(sum.rounded()))
        return String(digits.enumerated().flatMap { index, digit -> [Character] in
            let left = digits.count - index
            return index > 0 && left % 3 == 0 ? [" ", digit] : [digit]
        })
    }

    /// The bill of a ride that has just ended, from the server's own record. The price can still change until the server
    /// too says the ride is over, so `ask` is repeated until then; nil when it never did.
    static func finished(tries: Int = 20, pause: TimeInterval = 2, ask: () async -> (state: Int, bill: RideBill)?) async -> RideBill? {
        for attempt in 0..<tries {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
            if Task.isCancelled { return nil }
            if let answer = await ask(), answer.state == 5 { return answer.bill }
        }
        return nil
    }
}
