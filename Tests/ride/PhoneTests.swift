func phoneTests() {
    func shown(_ typed: String) -> String { PhoneFormat.grouped(PhoneFormat.digits(typed)) }

    check("country code first", PhoneFormat.grouped(PhoneFormat.code(country: "Uzbekistan")), "+998 ")
    check("unknown country", PhoneFormat.code(country: nil), "998")
    check("Georgia", PhoneFormat.code(country: "Georgia"), "995")
    check("grouped", shown("998901234567"), "+998 90 123 45 67")
    check("half typed", shown("99890123"), "+998 90 123")
    check("no more than the number has", shown("9989012345678"), "+998 90 123 45 67")
    check("pasted after the code", shown("+998 +998 90 123-45-67"), "+998 90 123 45 67")
    check("Russia", shown("+7 (999) 123 45 67"), "+7 999 123 45 67")
    check("Germany stays in one piece", shown("4915112345678"), "+4915112345678")
    check("nothing left", shown("+"), "+")
    check("complete", ["998901234567", "79991234567", "4915112345678"].map(PhoneFormat.isComplete), [true, true, true])
    check("not complete", ["", "998", "99890123456", "4915"].map(PhoneFormat.isComplete), [false, false, false, false])
}
