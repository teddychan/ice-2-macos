//
//  MacItemSwitch.swift
//  Ice
//

import Foundation

/// The value a switch had, in the only forms macOS uses.
enum SwitchValue: Equatable, Sendable {
    case notSet
    case number(Int)
    case flag(Bool)

    init?(_ value: Any?) {
        guard let value else {
            self = .notSet
            return
        }
        if PlistValue.isBool(value) {
            self = .flag(value as? Bool == true)
        } else if PlistValue.isNumber(value), let number = value as? NSNumber, let whole = Int(exactly: number.doubleValue) {
            self = .number(whole)
        } else {
            return nil
        }
    }

    /// What is written; nil removes the setting.
    var written: Any? {
        switch self {
        case .notSet: nil
        case .number(let number): number
        case .flag(let flag): flag
        }
    }
}

/// One of macOS's own menu bar items, and the setting that shows or hides it.
struct MacItemSwitch: Sendable {
    /// The ``MenuBarItem`` id of its icon.
    let id: String
    let setting: MacSetting
    let off: SwitchValue
    /// The value that shows it when no earlier one is known.
    let shown: SwitchValue

    static let all: [MacItemSwitch] = [
        controlCenter("Battery", "system:0"),
        controlCenter("KeyboardBrightness", "system:4"),
        controlCenter("WiFi", "system:6"),
        controlCenter("Bluetooth", "system:1"),
        controlCenter("Sound", "system:5"),
        controlCenter("Display", "system:3"),
        controlCenter("ScreenMirroring", "system:7"),
        controlCenter("UserSwitcher", "system:9"),
    ]

    /// The items Ice 2 can't hide. Nothing is written for them.
    static let withoutSwitch: Set<String> = [
        // Weather, Input Menu and Spotlight: their icons don't follow their settings (macOS 27.3.1).
        "bundle:com.apple.weather.menu", "bundle:com.apple.TextInputMenuAgent",
        "bundle:com.apple.campo", "bundle:com.apple.Spotlight",
    ]

    static let byItemID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func controlCenter(_ key: String, _ id: String) -> MacItemSwitch {
        MacItemSwitch(
            id: id,
            setting: MacSetting(domain: "com.apple.controlcenter", key: key, thisMacOnly: true),
            off: .number(8),
            shown: .number(2)
        )
    }

    /// The setting's value in a known form; nil for any other, which is never written over.
    func judge(_ value: Any?) -> SwitchValue? {
        switch SwitchValue(value) {
        case .notSet: .notSet
        case .number(let number) where [2, 8, 18].contains(number): .number(number)
        default: nil
        }
    }
}
