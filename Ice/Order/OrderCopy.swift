//
//  OrderCopy.swift
//  Ice
//

import Foundation

/// The names and numbers macOS had before Ice 2's first change, for "Put Back…".
struct OrderCopy: Equatable {
    static let fileName = "MenuBarOrderCopy.plist"

    var savedAt: Date
    var numbers: [String: Double]

    init(savedAt: Date, numbers: [String: Double]) {
        self.savedAt = savedAt
        self.numbers = numbers
    }

    /// Nil when there is no copy, or one that is damaged. It gets the same checks as macOS's table.
    init?(in folder: URL) {
        let url = folder.appendingPathComponent(Self.fileName)
        guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            (attributes[.size] as? NSNumber)?.intValue ?? .max <= OrderTable.largestFile,
            let data = try? Data(contentsOf: url),
            let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let savedAt = file["savedAt"] as? Date,
            let table = OrderTable(file["numbers"]),
            table.numbers.count == table.entries.count
        else {
            return nil
        }
        self.init(savedAt: savedAt, numbers: table.numbers)
    }

    /// Writes the copy whole or not at all, readable by this user only from its first byte.
    func save(in folder: URL) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["savedAt": savedAt, "numbers": numbers] as [String: Any], format: .binary, options: 0)
        try DurableFile.write(data, to: folder.appendingPathComponent(Self.fileName))
    }

    static func remove(from folder: URL) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
    }
}
