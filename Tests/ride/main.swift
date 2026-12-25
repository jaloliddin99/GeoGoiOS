import CoreLocation
import Foundation

var failed = 0
var passed = 0

func check<T: Equatable>(_ what: String, _ got: T, _ expected: T) {
    if got == expected { passed += 1 } else { failed += 1; print("FAILED \(what): got \(got), expected \(expected)") }
}

func decode<T: Decodable>(_ json: String) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }

await addressTests()
trackingTests()
driverTests()
await endOfRideTests()
await rideActionTests()
chatTokenTests()
phoneTests()
panelTests()

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
