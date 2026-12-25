import CoreLocation
import Foundation

func rideActionTests() async {
    check("driver on the way", Coming.hidden.after(state: 2, isComing: nil), .hidden)
    check("driver waits", Coming.hidden.after(state: 3, isComing: false), .ready)
    check("server knows", Coming.ready.after(state: 3, isComing: true), .sent)
    check("sending goes on", Coming.sending.after(state: 3, isComing: false), .sending)
    check("sent stays sent", Coming.sent.after(state: 3, isComing: nil), .sent)
    check("ride has started", Coming.sent.after(state: 4, isComing: true), .hidden)

    let here = CLLocationCoordinate2D(latitude: 41, longitude: 69)
    var sent = 0
    await PositionSending.run(pause: 0, limit: 5, place: { here }) { _ in sent += 1; return sent < 3 }
    check("stops when refused", sent, 3)
    sent = 0
    await PositionSending.run(pause: 0.01, limit: 0.1, place: { here }) { _ in sent += 1; return true }
    check("stops after the limit", sent > 1 && sent < 12, true)
    var places: [CLLocationCoordinate2D?] = [here, nil, nil]
    sent = 0
    await PositionSending.run(pause: 0, lookAgain: 0, limit: 5, place: { places.popLast() ?? nil }) { _ in sent += 1; return false }
    check("waits for the first place", sent, 1)
    let cancelled = Task { @MainActor in
        var count = 0
        await PositionSending.run(pause: 5, limit: 60, place: { here }) { _ in count += 1; return true }
        return count
    }
    try? await Task.sleep(nanoseconds: 50_000_000)
    cancelled.cancel()
    check("switched off", await cancelled.value, 1)
    check("taken", PositionSending.goesOn(after: 204), true)
    check("refused", PositionSending.goesOn(after: 403), false)
    check("server trouble", PositionSending.goesOn(after: 502), true)
    check("no internet", PositionSending.goesOn(after: nil), true)

    check("new destination", RouteChange.destination.stops(of: ["a", "b", "c"], with: "x"), ["b", "x"])
    check("destination after a stop", RouteChange.destination.stops(of: ["a", "c"], with: "x"), ["x"])
    check("first destination", RouteChange.destination.stops(of: ["a"], with: "x"), ["x"])
    check("one more stop", RouteChange.stop.stops(of: ["a", "b", "c"], with: "x"), ["b", "x", "c"])
}

func chatTokenTests() {
    // The expected value was made with Python's own HMAC, from the same key and times.
    let token = OrderChatToken.create(key: "test-key", subject: "998901112233", orderId: "191000232578408", now: Date(timeIntervalSince1970: 1_700_000_000))
    check("chat token", token, "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiI5OTg5MDExMTIyMzMiLCJyb2xlIjoiY2xpZW50Iiwib3JkZXJJZHMiOlsiMTkxMDAwMjMyNTc4NDA4Il0sImlhdCI6MTcwMDAwMDAwMCwiZXhwIjoxNzAwMDIxNjAwfQ.7b2bxvugUy-f97IdFCEw2Onz6V8UG5b6ZqdInaPpF5U")
}
