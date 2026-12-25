import CoreLocation
import Foundation

/// The way a car takes through some points.
enum DrivingRoute {
    private struct Answer: Decodable {
        struct Path: Decodable {
            let points: String
        }
        let paths: [Path]
    }

    /// Nil when no route came, or when the caller has been cancelled.
    static func through(_ points: [CLLocationCoordinate2D], lang: String) async -> [CLLocationCoordinate2D]? {
        let stops = points.map { "&point=\($0.latitude),\($0.longitude)" }.joined()
        let address = "\(Constants.NAVI_BASE_URL)&locale=\(lang)&calc_points=true&profile=car\(stops)"
        let answer: Answer? = await NetworkService.shared.read(address, timeout: 15)
        guard let path = answer?.paths.first, !Task.isCancelled else { return nil }
        return decode(encodedPath: path.points, precision: 5).map { $0.toCLL() }
    }
}
