import CoreLocation
import Foundation

func trackingTests() {
    func address(_ text: String?) -> String { TrackingAddress(text).map { "\($0.server.absoluteString) \($0.path)" } ?? "none" }
    check("Tashkent has tracking", address("https://uz.geogo.io"), "https://uz.geogo.io /tracking")
    check("slash at the end", address(" https://uz.geogo.io/ "), "https://uz.geogo.io /tracking")
    check("own path", address("https://x.example/live/"), "https://x.example /live")
    check("old region", address("https://central.uz.taxi"), "none")
    check("not secure", address("http://x.example/live"), "none")
    check("nothing saved", address(nil), "none")
    check("empty", address(""), "none")

    func message(_ json: String) -> TrackingMessage {
        TrackingMessage([try! JSONSerialization.jsonObject(with: Data(json.utf8))])!
    }
    let snapshot = message(#"{"orderId":191000232578408,"status":2,"driver":{"id":7,"name":"Ali","rating":null},"location":{"lat":41.5,"lon":69,"heading":90,"measuredAt":5}}"#)
    check("order id", snapshot.orderId, 191000232578408)
    check("status", snapshot.status, 2)
    check("driver without a rating", snapshot.driver, TrackedDriver(id: "7", name: "Ali", rating: nil))
    check("position inside a snapshot", snapshot.position, DriverPosition(latitude: 41.5, longitude: 69, heading: 90, measuredAt: 5))
    let stale = message(#"{"orderId":1,"lat":41,"lon":69,"heading":null,"stale":true,"measuredAt":6}"#).position
    check("driver who stopped sending", stale?.isLive, false)
    check("heading not known", stale?.heading, nil)
    let empty = message(#"{"orderId":1,"status":1,"driver":null,"location":null}"#)
    check("no driver yet", empty.driver, nil)
    check("no place yet", empty.position, nil)

    // About 1112 m north, then 835 m east.
    let route = [(41.30, 69.20), (41.31, 69.20), (41.31, 69.21)].map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
    func at(_ lat: Double, _ lon: Double) -> RouteProgress { RouteProgress(route: route, car: .init(latitude: lat, longitude: lon))! }
    let half = at(41.305, 69.2001)
    check("line is cut at the car", half.ahead.count, 3)
    check("car is on the route", half.metersOffRoute < 10, true)
    check("metres ahead", Int(half.metersAhead / 10), 139)
    check("minutes ahead", half.minutesAhead, 3)
    check("arrived", at(41.31, 69.21).minutesAhead, 1)
    check("another way", at(41.305, 69.21).metersOffRoute > RouteProgress.offRouteMeters, true)
    check("no route", RouteProgress(route: [], car: route[0]) == nil, true)
    check("one point", RouteProgress(route: [route[0]], car: route[0]) == nil, true)

    check("short way over north", CarGlide.shortTurn(from: 350, to: 10), 20)
    check("short way back", CarGlide.shortTurn(from: 10, to: 350), -20)
    check("after many turns", CarGlide.shortTurn(from: 730, to: 0), -10)
    func glide(_ to: (Double, Double), _ time: Double, heading: Double? = 90) -> CarGlide {
        CarGlide(from: .init(latitude: 41, longitude: 69), to: .init(latitude: to.0, longitude: to.1), startHeading: 0, newHeading: heading, sinceLast: time)
    }
    check("first glide is not endless", glide((41.001, 69), 9999).duration, 3)
    check("nor too quick", glide((41.001, 69), 0.01).duration, 0.5)
    check("far away: at once", glide((41.02, 69), 2).duration, 0)
    check("half way", abs(glide((41.002, 69), 2).place(at: 0.5).latitude - 41.001) < 1e-9, true)
    check("turn is done early", glide((41.002, 69), 2).heading(at: 0.4), 90)
    check("no heading, no turn", glide((41.002, 69), 2, heading: nil).heading(at: 1), 0)
}
