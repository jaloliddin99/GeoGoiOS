import Foundation

/// The texts about a tariff. The server sends all of them, in every language, in one string: "TitleUz:...@TitleRu:...@".
/// What it leaves out is empty here.
struct TariffTexts: Equatable {
    struct Feature: Equatable {
        let title: String
        let text: String
    }

    let title: String
    let bonus: String
    let cashback: String
    let increaseTitle: String
    let increaseReason: String
    let increaseExplanation: String
    let features: [Feature]

    init(_ description: String?, lang: String) {
        let marks = ["uz": "Uz", "ru": "Ru", "ka": "Gr", "kaa": "Kr"]
        let big = marks[lang] ?? "En"
        let small = big.lowercased()

        func part(_ mark: String) -> String {
            guard let start = description?.range(of: mark)?.upperBound else { return "" }
            return (description ?? "")[start...].prefix { $0 != "@" }.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        title = part("Title\(big):")
        bonus = part("Bonus_\(small):")
        cashback = part("BonusReturn_\(small):")
        increaseTitle = part("increaseTitle_\(big):")
        increaseReason = part("increaseDesc_\(big):")
        increaseExplanation = part("increaseDialog_\(big):")
        features = (1...2).compactMap { number in
            let title = part("TariffTitleDetails_\(small):\(number)")
            return title.isEmpty ? nil : Feature(title: title, text: part("TariffDescriptionDetails_\(small):\(number)"))
        }
    }
}
