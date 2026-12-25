import Foundation

func driverTests() {
    let marked = "tariffNameUz:[Ekonom@tariffNameRu:Эконом@tariffNameKr:@tariffNameEn:Econom@"
    check("name in Uzbek", TariffName.text(marked, lang: "uz"), "Ekonom")
    check("empty name falls back to Russian", TariffName.text(marked, lang: "kaa"), "Эконом")
    check("missing name falls back to Russian", TariffName.text(marked, lang: "ka"), "Эконом")
    check("plain Russian name", TariffName.text("Эконом ", lang: "en"), "Economy")
    check("plain name in Russian", TariffName.text("Эконом", lang: "ru"), "Эконом")
    check("unknown plain name", TariffName.text("Люкс", lang: "en"), "Люкс")

    let common = "https://global.geogo.io/api/photo?type=worker&phone=998901112233"
    check("region first", DriverPhoto.addresses(phone: "+998 90 111-22-33", regionServer: "https://uz.geogo.io/"),
          ["https://uz.geogo.io/bosh/get_photo.php?type=worker&phone=998901112233", common])
    check("no region", DriverPhoto.addresses(phone: "998901112233", regionServer: nil), [common])
    check("no number", DriverPhoto.addresses(phone: nil, regionServer: "https://uz.geogo.io"), [])
}
