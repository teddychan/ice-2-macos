//
//  MacFile.swift
//  Ice
//

import Foundation

/// The two files of macOS that Ice 2 may change after the user picked their folders, and the one value it
/// uses in each.
enum MacFile: String, CaseIterable, Sendable {
    /// Control Center's file, with a switch for every app that has a menu bar icon.
    case switches
    /// The menu bar's file, with the place of every icon.
    case order

    /// The value inside the file.
    var key: String {
        switch self {
        case .switches: "trackedApplications"
        case .order: "TrailingItemPreferredPositions"
        }
    }

    /// The file's name without ".plist".
    private var domain: String {
        switch self {
        case .switches: "group.com.apple.controlcenter"
        case .order: "com.apple.MenuBar"
        }
    }

    /// The folder the user picks. With only the file picked, macOS refuses the preference service
    /// every write. Built from text: nothing here looks at the disk.
    func folder(home: String) -> URL {
        URL(fileURLWithPath: "\(home)/Library/Group Containers/\(domain)/Library/Preferences", isDirectory: true)
    }

    /// The only place this file is used at.
    func url(home: String) -> URL {
        folder(home: home).appendingPathComponent("\(domain).plist", isDirectory: false)
    }
}

/// A setting that shows or hides one of macOS's own menu bar items.
struct MacSetting: Hashable, Sendable {
    let domain: String
    let key: String
    /// Whether macOS keeps it for this Mac only.
    let thisMacOnly: Bool
}

/// Whether Ice 2 can use one of the two files.
enum FileAccess: Equatable, Sendable {
    /// The user never picked its folder.
    case notChosen
    case allowed
    /// It was picked, but can't be opened any more.
    case lost
    /// It can be opened, but doesn't hold what Ice 2 knows. Nothing is written to it.
    case unknownContents
}
