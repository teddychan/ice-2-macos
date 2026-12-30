//
//  OrderTable.swift
//  Ice
//

import Foundation

/// macOS's own order of menu bar icons (`TrailingItemPreferredPositions`): a number for each
/// name, larger ones further left.
///
/// A value without system calls. Whatever isn't understood is kept as it was read and never changed.
struct OrderTable {
    /// A larger file is not taken for the one we know.
    static let largestFile = 4 * 1024 * 1024
    /// No menu bar is this wide; larger numbers are not positions.
    static let largestNumber = 1_000_000_000.0

    /// Everything in the table, as read.
    private(set) var entries: [String: Any]
    /// The entries whose number is one macOS could use.
    private(set) var numbers: [String: Double]

    /// Nil when the value isn't a table of names and numbers.
    init?(_ value: Any?) {
        guard let entries = value as? [String: Any] else {
            return nil
        }
        numbers = entries.compactMapValues(Self.number)
        guard !numbers.isEmpty else {
            return nil
        }
        self.entries = entries
    }

    /// The table in a file's bytes, read as a plain property list only.
    init?(bytes: Data) {
        guard
            bytes.count <= Self.largestFile,
            let file = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        else {
            return nil
        }
        self.init(file[MacFile.order.key])
    }

    /// The number, when it is finite, not negative and not a yes/no value.
    static func number(_ value: Any) -> Double? {
        guard CFGetTypeID(value as CFTypeRef) == CFNumberGetTypeID(), let number = (value as? NSNumber)?.doubleValue else {
            return nil
        }
        return number.isFinite && number >= 0 && number <= largestNumber ? number : nil
    }

    func isSame(as other: OrderTable) -> Bool {
        (entries as NSDictionary).isEqual(other.entries)
    }

    /// The same table with new numbers for names that are in it and may be written; others are left out.
    func setting(_ new: [String: Double]) -> OrderTable {
        var table = self
        for (name, number) in new where numbers[name] != nil && Self.mayWrite(name) && Self.number(number) != nil {
            table.entries[name] = number.rounded() == number ? NSNumber(value: Int(number)) : NSNumber(value: number)
            table.numbers[name] = number
        }
        return table
    }

    /// Whether every name has this number.
    func holds(_ wanted: [String: Double]) -> Bool {
        wanted.allSatisfy { numbers[$0.key] == $0.value }
    }

    // MARK: Names

    /// macOS's items by the number in ``MenuBarItem/id``: only names known to be in macOS's table.
    /// Battery, Keyboard Brightness and Screen Mirroring were not, so they can't be moved;
    /// UserSwitcher was seen on macOS 27.3.1.
    static let moduleNames = [
        1: "module:Bluetooth", 3: "module:Display", 5: "module:Sound", 6: "module:WiFi", 9: "module:UserSwitcher",
    ]

    /// Clock and Control Center, which macOS keeps at the right end.
    private static let fixedModules: Set<String> = ["clock", "controlcenter", "bentobox"]
    private static let fixedBundles: Set<String> = ["com.apple.controlcenter", "com.apple.menubaragent", "com.apple.clock"]

    static func isRightEnd(_ name: String) -> Bool {
        if name.hasPrefix("module:") {
            let module = name.dropFirst("module:".count).lowercased()
            return fixedModules.contains { module == $0 || module.hasPrefix("\($0)-") || module.hasPrefix("\($0)::") }
        }
        return bundle(in: name).map { fixedBundles.contains($0.lowercased()) } ?? false
    }

    /// A name of a known form that isn't the clock's or Control Center's.
    static func mayWrite(_ name: String) -> Bool {
        guard !isRightEnd(name) else {
            return false
        }
        return bundle(in: name) != nil || (name.hasPrefix("module:") && name.count > "module:".count)
    }

    /// The app in `status:<bundle id>::<name>`; nil for every other form.
    static func bundle(in name: String) -> String? {
        guard name.hasPrefix("status:") else {
            return nil
        }
        let parts = name.dropFirst("status:".count).components(separatedBy: "::")
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty ? parts[0] : nil
    }

    /// The names that certainly belong to an item, from left to right; empty when it can't be moved.
    ///
    /// `plainName` is the app's name as people see it. An entry under that, or one under the bundle
    /// identifier in another form, means that nobody can say which entry macOS uses. Without the name
    /// that can't be ruled out, so the app isn't moved.
    func names(of id: String, ownBundle: String, plainName: String? = nil) -> [String] {
        if id.hasPrefix("system:") {
            guard let name = Int(id.dropFirst("system:".count)).flatMap({ Self.moduleNames[$0] }), numbers[name] != nil else {
                return []
            }
            return [name]
        }
        guard id.hasPrefix("bundle:") else {
            return []
        }
        let bundle = String(id.dropFirst("bundle:".count))
        guard !bundle.isEmpty, let plainName, !plainName.isEmpty, bundle == ownBundle || !Constants.isIceBundleID(bundle) else {
            return []
        }
        let known = entries.keys.filter { Self.bundle(in: $0) == bundle }
        let unclear = [bundle, plainName].contains { plain in
            entries.keys.contains { name in
                guard Self.bundle(in: name) != bundle else {
                    return false
                }
                let bare = name.hasPrefix("status:") ? String(name.dropFirst("status:".count)) : name
                return bare == plain || bare.hasPrefix("\(plain)::")
            }
        }
        guard !unclear, known.allSatisfy({ Self.mayWrite($0) && numbers[$0] != nil }) else {
            return []
        }
        return known.sorted { (numbers[$0] ?? 0, $1) > (numbers[$1] ?? 0, $0) }
    }
}
