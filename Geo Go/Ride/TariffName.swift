import Foundation

enum TariffName {
    /// Some servers write a name for every language into one text ("tariffNameUz:Ekonom@tariffNameRu:..."), others only
    /// a plain Russian name. An unknown plain name is shown as it is.
    static func text(_ name: String, lang: String) -> String {
        func marked(_ language: String) -> String? {
            let parts = name.components(separatedBy: "tariffName\(language):")
            guard parts.count > 1 else { return nil }
            let text = parts[1].components(separatedBy: "@")[0]
                .replacingOccurrences(of: "[", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }

        if name.contains("tariffName") { return marks[lang].flatMap(marked) ?? marked("Ru") ?? "" }
        let plain = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return plainNames[plain.lowercased()]?[lang] ?? plain
    }

    private static let marks = ["uz": "Uz", "ru": "Ru", "ka": "Gr", "kaa": "Kr", "en": "En"]

    private static let plainNames = [
        "эконом": ["uz": "Ekonom", "kaa": "Ekonom", "en": "Economy"],
        "стандарт": ["uz": "Standart", "kaa": "Standart", "en": "Standard"],
        "комфорт": ["uz": "Komfort", "kaa": "Komfort", "en": "Comfort"],
        "бизнес": ["uz": "Biznes", "kaa": "Biznes", "en": "Business"],
        "доставка": ["uz": "Yetkazib berish", "kaa": "Jetkizip beriw", "en": "Delivery"],
    ]
}
