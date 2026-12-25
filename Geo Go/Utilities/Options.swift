//
//  Options.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 13/07/24.
//

import Foundation

struct OptionsClass: Codable {
    var tariffId: Int64
    var optionName: String
    var optionId: Int64
    var isChecked = false

}

func dataSelect(data: [ServiceTariff]) -> [OptionsClass] {
    var list = [OptionsClass]()
    data.forEach { serviceTariff in
        serviceTariff.options.forEach {
            let optionName = returnTitle(title: $0.name)
            if !optionName.isEmpty {
                list.append(OptionsClass(tariffId: serviceTariff.id, optionName: optionName, optionId: $0.id))
            }
        }
    }
    return list
}

func returnTitle(title: String) -> String {
    guard let lastCharacter = title.last else { return "" }
    switch lastCharacter {
        case "!": return NSLocalizedString("door_to_door", comment: "")
        case "@": return NSLocalizedString("turn_on_air_conditioner", comment: "")
        case "#": return NSLocalizedString("smoking_lounge", comment: "")
        case "$": return NSLocalizedString("battery_charging", comment: "")
        case "%": return NSLocalizedString("gas_should_be_given", comment: "")
        case "^": return NSLocalizedString("with_usb_charger", comment: "")
        case "&": return NSLocalizedString("car_with_luggage_needed", comment: "")
        case "*": return NSLocalizedString("car_with_roof_luggage_needed", comment: "")
        case "-": return NSLocalizedString("must_deliver_alcohol", comment: "")
        case "/": return NSLocalizedString("extra_person", comment: "")
        default: return ""
    }
}

func convertTariff(lang: String, data: ServiceTariff) -> String {
    TariffName.text(data.name, lang: lang)
}
