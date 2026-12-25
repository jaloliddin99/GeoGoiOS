import Foundation

/// Writes a phone number in groups, as its country does: 998901234567 becomes "+998 90 123 45 67".
enum PhoneFormat {
    /// The country code with the groups after it.
    private static let countries: [(code: String, groups: [Int])] = [
        ("998", [2, 3, 2, 2]), ("995", [3, 2, 2, 2]), ("992", [2, 3, 2, 2]), ("996", [3, 3, 3]),
        ("971", [2, 3, 4]), ("380", [2, 3, 2, 2]), ("90", [3, 3, 2, 2]), ("82", [2, 4, 4]), ("66", [2, 3, 4]),
        ("7", [3, 3, 2, 2]),
    ]

    /// The country code to start with, for the country the server gives for the passenger's place.
    static func code(country: String?) -> String {
        switch country?.lowercased() {
        case "georgia": "995"
        case "tajikistan": "992"
        case "kyrgyzstan": "996"
        case "kazakhstan", "russia": "7"
        default: "998"
        }
    }

    /// The digits of what was typed or pasted. A pasted "+998 90…" replaces a code that was already there.
    static func digits(_ text: String) -> String {
        let number = text.lastIndex(of: "+").map { text[$0...] } ?? text[...]
        let digits = String(number.filter { $0.isASCII && $0.isNumber })
        return String(digits.prefix(country(digits).map { $0.code.count + $0.groups.reduce(0, +) } ?? 15))
    }

    /// "+" and the digits in groups; a country that is not listed stays in one piece.
    static func grouped(_ digits: String) -> String {
        guard let country = country(digits) else { return "+" + digits }
        var rest = digits.dropFirst(country.code.count)
        if rest.isEmpty { return "+\(country.code) " }
        var parts = [country.code]
        for size in country.groups where !rest.isEmpty {
            parts.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return "+" + parts.joined(separator: " ")
    }

    static func isComplete(_ digits: String) -> Bool {
        guard let country = country(digits) else { return digits.count >= 9 }
        return digits.count == country.code.count + country.groups.reduce(0, +)
    }

    private static func country(_ digits: String) -> (code: String, groups: [Int])? {
        countries.first { digits.hasPrefix($0.code) }
    }
}
