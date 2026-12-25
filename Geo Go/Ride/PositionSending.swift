import CoreLocation
import Foundation

enum PositionSending {
    /// Sends the newest place every `pause` seconds until `send` answers false or `limit` seconds are over, so that a
    /// forgotten switch does not show the passenger for ever. While there is no place yet, it looks again each second.
    @MainActor
    static func run(
        pause: TimeInterval = 10,
        lookAgain: TimeInterval = 1,
        limit: TimeInterval = 15 * 60,
        place: () -> CLLocationCoordinate2D?,
        send: (CLLocationCoordinate2D) async -> Bool
    ) async {
        let start = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime - start < limit {
            var wait = lookAgain
            if let place = place() {
                guard await send(place) else { return }
                wait = pause
            }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    /// A refusal is final; a lost connection or trouble at the server may pass.
    static func goesOn(after status: Int?) -> Bool {
        guard let status else { return true }
        return (200..<300).contains(status) || status >= 500
    }
}
