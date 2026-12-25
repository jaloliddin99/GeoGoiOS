func panelTests() {
    let all = "TitleRu:Удобный тариф@\nTitleKr:Kúnlik saparlar@\nTitleEn:Daily trips@\nBonus_ru:100 000 сум@\n"
        + "BonusReturn_ru:5% кэшбэка@\nTariffTitleDetails_ru:1По городу@\nTariffDescriptionDetails_ru:1Мин. цена@\n"
        + "TariffTitleDetails_ru:2За городом@\nTariffDescriptionDetails_ru:2Дальше@\nTariffTitleDetails_kr:1Qalada@"
    let russian = TariffTexts(all, lang: "ru")
    check("tariff title", russian.title, "Удобный тариф")
    check("first ride bonus", russian.bonus, "100 000 сум")
    check("cashback", russian.cashback, "5% кэшбэка")
    check("features", russian.features, [.init(title: "По городу", text: "Мин. цена"), .init(title: "За городом", text: "Дальше")])
    let karakalpak = TariffTexts(all, lang: "kaa")
    check("Karakalpak title", karakalpak.title, "Kúnlik saparlar")
    check("a feature without its text", karakalpak.features, [.init(title: "Qalada", text: "")])
    check("what is left out is empty", karakalpak.bonus + karakalpak.cashback + karakalpak.increaseTitle, "")
    check("unknown language is English", TariffTexts(all, lang: "de").title, "Daily trips")
    check("no texts at all", TariffTexts(nil, lang: "uz").features, [])
    check("a text that ends early", TariffTexts("TitleUz:", lang: "uz").title, "")

    func place(_ name: String, _ latitude: Double = 41.3) -> RecentPlace { RecentPlace(name: name, latitude: latitude, longitude: 69.2) }
    check("each place once, in order", RecentPlace.distinct([place("Chorsu"), place("Amir Temur 1"), place("chorsu ")]).map(\.name), ["Chorsu", "Amir Temur 1"])
    check("no place without a name or a point", RecentPlace.distinct([place(" "), RecentPlace(name: "Nowhere", latitude: 0, longitude: 0)]), [])
}
