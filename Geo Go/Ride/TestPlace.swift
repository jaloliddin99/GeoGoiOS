import CoreLocation
import Foundation

/// Lets a developer use the app as if they were somewhere else, for a server that works in one country only.
enum TestPlace {
    /// "TestLocation" ("41.3193, 69.2595") in the git-ignored file Secrets.plist next to this one, on the computer that
    /// builds the app. Debug builds only; without it the phone's own place is used.
    static let current: CLLocationCoordinate2D? = {
#if DEBUG
        guard let file = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let text = NSDictionary(contentsOf: file)?["TestLocation"] as? String else { return nil }
        return place(text)
#else
        return nil
#endif
    }()

    /// Reads "latitude, longitude"; nil when it is not a place on earth.
    static func place(_ text: String) -> CLLocationCoordinate2D? {
        let numbers = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == 2, let latitude = numbers[0], let longitude = numbers[1],
              abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
