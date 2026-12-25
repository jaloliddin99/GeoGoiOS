import Foundation

enum DriverPhoto {
    /// Where the photo of the driver with this phone may be: the region's own server first, then the common one.
    /// Empty when the driver has no number.
    static func addresses(phone: String?, regionServer: String?) -> [String] {
        let digits = (phone ?? "").filter(\.isNumber)
        guard !digits.isEmpty else { return [] }
        let common = "https://global.geogo.io/api/photo?type=worker&phone=\(digits)"
        guard var server = regionServer, server.hasPrefix("https://") else { return [common] }
        while server.hasSuffix("/") { server.removeLast() }
        return ["\(server)/bosh/get_photo.php?type=worker&phone=\(digits)", common]
    }
}
