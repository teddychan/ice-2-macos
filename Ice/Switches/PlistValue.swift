//
//  PlistValue.swift
//  Ice
//

import Foundation

/// Property list values, compared the way macOS's files keep them.
enum PlistValue {
    /// The most a value from one of macOS's files may hold. Anything larger is not trusted.
    static let maximumBytes = 4 * 1024 * 1024

    /// Swift's casts take the number 1 for `true` and the other way round; the files keep them apart.
    static func isBool(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    static func isNumber(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFNumberGetTypeID()
    }

    /// Whether two values are equal, with yes/no values and numbers kept apart.
    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil):
            return true
        case let (a as [Any], b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { same($0, $1) }
        case let (a as [String: Any], b as [String: Any]):
            return a.count == b.count && a.allSatisfy { same($0.value, b[$0.key]) }
        case let (a?, b?):
            return isBool(a) == isBool(b) && (a as AnyObject).isEqual(b)
        default:
            return false
        }
    }
}
