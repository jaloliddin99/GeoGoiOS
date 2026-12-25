import Foundation

func addressTests() async {
    func title(_ json: String) -> String { (decode(json) as FoundPlace).title ?? "nil" }

    check("street and house", title(#"{"name":"","address":{"road":"Navoiy","house_number":"5","country":"x"}}"#), "Navoiy, 5")
    check("empty name falls back to the street", title(#"{"name":"","address":{"road":"Amir Temur"}}"#), "Amir Temur")
    check("named place on a street", title(#"{"name":"GUM","address":{"road":"Navoiy"}}"#), "GUM")
    check("area only", title(#"{"address":{"neighbourhood":"Mirobod"}}"#), "Mirobod")
    check("nothing known", title(#"{"name":null,"address":{"state":"Toshkent"}}"#), "nil")
    check("no address at all", title(#"{"error":"Unable to geocode"}"#), "nil")
    check("second server", (decode(#"{"features":[{"properties":{"street":"Navoiy","housenumber":"7"}}]}"#) as FoundFeatures).title ?? "nil", "Navoiy, 7")
    check("second server, empty", (decode(#"{"features":[]}"#) as FoundFeatures).title ?? "nil", "nil")

    var asked = 0
    let second = await PickupAddress.name(fallback: "point", lookups: [
        { asked += 1; return " " }, { asked += 1; return "Navoiy" }, { asked += 1; return "late" },
    ])
    check("first server that knows", second, "Navoiy")
    check("the rest is not asked", asked, 2)
    let none = await PickupAddress.name(fallback: "point", lookups: [{ nil }, { nil }])
    check("nobody knows", none, "point")

    let tashkent = TestPlace.place("41.3193, 69.2595")
    check("test place", [tashkent?.latitude, tashkent?.longitude], [41.3193, 69.2595])
    check("no test place", ["", "Tashkent", "41.3", "141, 69", "41, 69, 1"].compactMap(TestPlace.place).count, 0)
}
