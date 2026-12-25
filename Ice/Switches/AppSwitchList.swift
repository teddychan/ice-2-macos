//
//  AppSwitchList.swift
//  Ice
//

import Foundation

/// How a switch stands.
enum SwitchStatus: Equatable, Sendable {
    case on, off
    /// macOS has no entry for it any more.
    case gone
    /// It can't be read, or not for certain. It is left alone.
    case unclear
}

/// macOS's own list of the "Allow in the Menu Bar" switches: a property list in which a key and
/// its entry take turns. Ice 2 changes nothing but `isAllowed`, and only in entries that exist.
struct AppSwitchList {
    private(set) var list: [Any]
    /// The places of the entries listed under a bundle identifier.
    private let listed: [String: [Int]]
    /// The places of the entries that name a bundle identifier among the programs they switch.
    private let naming: [String: [Int]]

    /// Nil when the data is too large or isn't a list of the known form.
    init?(_ value: Any?) {
        guard
            let data = value as? Data, data.count <= PlistValue.maximumBytes,
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
            list.count.isMultiple(of: 2), list.allSatisfy({ $0 is [String: Any] })
        else { return nil }
        self.list = list
        var listed: [String: [Int]] = [:], naming: [String: [Int]] = [:]
        for index in stride(from: 0, to: list.count, by: 2) {
            if let bundle = Self.bundle(in: list[index]) { listed[bundle, default: []].append(index) }
            for program in Set(Self.programs(of: list[index + 1])) { naming[program, default: []].append(index) }
        }
        self.listed = listed
        self.naming = naming
    }

    /// The app whose entry switches this one's icons, when that is certain (M1, M2).
    func entry(for bundle: String) -> String? {
        if let own = listed[bundle] {
            return own.count == 1 && flag(at: own[0]) != nil ? bundle : nil
        }
        // An entry known only by a file path counts here too, and then nothing is certain.
        guard let places = naming[bundle], places.count == 1, let app = Self.bundle(in: list[places[0]]) else { return nil }
        return entry(for: app)
    }

    /// The switch of the entry listed under this app.
    func status(of app: String) -> SwitchStatus {
        guard let places = listed[app] else { return .gone }
        guard places.count == 1, let isOn = flag(at: places[0]) else { return .unclear }
        return isOn ? .on : .off
    }

    /// The programs whose icons the entry listed under this app switches, the app included.
    func programs(of app: String) -> Set<String> {
        guard let places = listed[app], places.count == 1 else { return [app] }
        return Set(Self.programs(of: list[places[0] + 1])).union([app])
    }

    /// The apps with a certain entry of their own.
    var apps: [String] { listed.keys.filter { entry(for: $0) != nil } }

    /// Each program that has no entry of its own, with the app that switches it (M3).
    var helpers: [String: String] {
        var helpers: [String: String] = [:]
        for program in naming.keys {
            if let app = entry(for: program), app != program { helpers[program] = app }
        }
        return helpers
    }

    /// The same list with these apps' switches turned. An app without a certain entry is left out.
    func setting(_ switches: [String: Bool]) -> AppSwitchList {
        var copy = self
        for (app, isOn) in switches where entry(for: app) == app {
            guard let place = listed[app]?.first, var entry = list[place + 1] as? [String: Any] else { continue }
            entry["isAllowed"] = isOn
            copy.list[place + 1] = entry
        }
        return copy
    }

    /// Whether the entries that were in `old` are as they were there. macOS may have added or
    /// removed others meanwhile.
    func keepsEntries(of old: AppSwitchList) -> Bool {
        var rest = Array(stride(from: 0, to: old.list.count, by: 2))
        for place in stride(from: 0, to: list.count, by: 2) {
            let sameKey = rest.filter { PlistValue.same(old.list[$0], list[place]) }
            guard !sameKey.isEmpty else { continue }
            guard let match = sameKey.first(where: { PlistValue.same(old.list[$0 + 1], list[place + 1]) }) else { return false }
            rest.removeAll { $0 == match }
        }
        return true
    }

    /// The list as macOS keeps it; nil when it doesn't decode to the same value again.
    func encoded() -> Data? {
        guard
            let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0),
            data.count <= PlistValue.maximumBytes,
            let again = try? PropertyListSerialization.propertyList(from: data, format: nil),
            PlistValue.same(again, list)
        else { return nil }
        return data
    }

    private func flag(at place: Int) -> Bool? {
        guard let flag = (list[place + 1] as? [String: Any])?["isAllowed"], PlistValue.isBool(flag) else { return nil }
        return flag as? Bool
    }

    private static func programs(of entry: Any) -> [String] {
        ((entry as? [String: Any])?["menuItemLocations"] as? [Any] ?? []).compactMap(bundle)
    }

    private static func bundle(in key: Any) -> String? {
        ((key as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }
}
