//
//  DebugLaunchRoute.swift
//  Ice
//

import Foundation
import Observation

#if DEBUG
/// Debug-build-only routes for QA screen tools, which can't click the Ice icon or drive an Open
/// panel. None of this is compiled into a Release build (docs/testing/debug-launch-routes.md
/// shows the `strings` check). Each route runs the same code as the click it stands in for.
///
/// Two ways in, on Ice 2 Debug only:
///   launch argument  open -a "Ice 2 Debug" --args -IceDebugOpenIceBar
///   defaults key     defaults write <debug bundle id> IceDebugOpenIceBar -bool YES
/// A defaults key is read at launch and whenever it changes while Ice runs, then removed, so
/// writing it again runs the route again.
enum DebugLaunchRoute: Equatable {
    /// Opens the Ice Bar, as a click on the Ice icon does.
    case openIceBar
    /// Opens the hidden item whose display name or bundle id is this, as a click on it in the
    /// Ice Bar does (with its reveal hold).
    case reveal(String)
    /// Opens Settings on General, where Menu Bar Items is.
    case openMenuBarItems
    /// Opens the Add App sheet.
    case openAddApp
    /// Adds the app at this path, as if it were picked with Choose from Applications in the Add
    /// App sheet.
    case addApp(path: String, visibility: ItemVisibility)

    static let openIceBarKey = "IceDebugOpenIceBar"
    static let revealKey = "IceDebugReveal"
    static let openMenuBarItemsKey = "IceDebugOpenMenuBarItems"
    static let openAddAppKey = "IceDebugOpenAddApp"
    static let addAppKey = "IceDebugAddApp"

    static let keys = [openIceBarKey, revealKey, openMenuBarItemsKey, openAddAppKey, addAppKey]

    /// The routes on a command line, in order. A switch may be followed by YES or NO, the
    /// argument-domain form (`-IceDebugOpenIceBar YES`); NO turns it off. `-IceDebugReveal` takes
    /// a name, `-IceDebugAddApp` a path and then, optionally, `hide` or `invisible`.
    static func routes(arguments: [String]) -> [DebugLaunchRoute] {
        var routes = [DebugLaunchRoute]()
        var index = arguments.startIndex
        func next() -> String? {
            let following = arguments.index(after: index)
            return following < arguments.endIndex ? arguments[following] : nil
        }
        while index < arguments.endIndex {
            let argument = arguments[index]
            guard argument.hasPrefix("-"), keys.contains(String(argument.dropFirst())) else {
                index += 1
                continue
            }
            let key = String(argument.dropFirst())
            switch key {
            case revealKey, addAppKey:
                guard let value = next(), !value.hasPrefix("-") else {
                    break
                }
                index += 1
                var visibility: ItemVisibility?
                if key == addAppKey, let word = next(), let parsed = Self.visibility(word) {
                    visibility = parsed
                    index += 1
                }
                if let route = route(key: key, value: value, visibility: visibility) {
                    routes.append(route)
                }
            default:
                var isOn = true
                if let value = next(), let flag = Self.flag(value) {
                    isOn = flag
                    index += 1
                }
                if isOn, let route = route(key: key, value: nil, visibility: nil) {
                    routes.append(route)
                }
            }
            index += 1
        }
        return routes
    }

    /// The route a defaults key asks for: a switch is a bool (or YES), Reveal a name, and Add
    /// App a path or an array of a path and `hide` or `invisible`.
    static func route(key: String, defaultsValue value: Any) -> DebugLaunchRoute? {
        switch key {
        case revealKey:
            return (value as? String).flatMap { route(key: key, value: $0, visibility: nil) }
        case addAppKey:
            if let path = value as? String {
                return route(key: key, value: path, visibility: nil)
            }
            guard let parts = value as? [String], let path = parts.first else {
                return nil
            }
            guard parts.count == 1 || (parts.count == 2 && Self.visibility(parts[1]) != nil) else {
                return nil
            }
            return route(key: key, value: path, visibility: parts.count == 2 ? Self.visibility(parts[1]) : nil)
        default:
            let isOn = (value as? Bool) ?? (value as? String).flatMap(flag) ?? false
            return isOn ? route(key: key, value: nil, visibility: nil) : nil
        }
    }

    private static func route(key: String, value: String?, visibility: ItemVisibility?) -> DebugLaunchRoute? {
        let value = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case openIceBarKey:
            return .openIceBar
        case openMenuBarItemsKey:
            return .openMenuBarItems
        case openAddAppKey:
            return .openAddApp
        case revealKey:
            guard let value, !value.isEmpty else {
                return nil
            }
            return .reveal(value)
        case addAppKey:
            guard let value, !value.isEmpty else {
                return nil
            }
            // Hide, as the sheet's own default.
            return .addApp(path: value, visibility: visibility ?? .hide)
        default:
            return nil
        }
    }

    private static func flag(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "yes", "true", "1": true
        case "no", "false", "0": false
        default: nil
        }
    }

    private static func visibility(_ value: String) -> ItemVisibility? {
        switch value.lowercased() {
        case "hide": .hide
        case "invisible": .invisible
        default: nil
        }
    }

    /// Whether `query` names an item: its display name or bundle id, ignoring case.
    static func matches(_ query: String, name: String, bundleIdentifier: String?) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.caseInsensitiveCompare(query) == .orderedSame
            || bundleIdentifier?.caseInsensitiveCompare(query) == .orderedSame
    }
}

/// What a debug route asks of the Add App sheet, which only SwiftUI can open. General opens the
/// sheet while `opensAddApp` is set; the sheet takes `pick` and runs it as a Finder pick.
@MainActor
@Observable
final class DebugAddAppRequests {
    struct Pick: Equatable {
        let url: URL
        let visibility: ItemVisibility
        /// Tells two picks of the same app apart.
        let id = UUID()
    }

    static let shared = DebugAddAppRequests()

    var opensAddApp = false
    var pick: Pick?
    /// The picks a route is waiting on.
    @ObservationIgnored private var awaited = Set<UUID>()
    /// The awaited picks whose Add request ended: added, refused with a message, no app found,
    /// or cancelled (Cancel, or the sheet closing, ends it at once).
    @ObservationIgnored private var ended = Set<UUID>()

    /// The sheet's Add request for `pick` ended. A pick no route waits on any more is ignored.
    func end(_ pick: Pick) {
        if awaited.contains(pick.id) {
            ended.insert(pick.id)
        }
    }

    /// Hands `pick` to the sheet and waits until the sheet took it and its Add request ended,
    /// however long resolving the app takes, so the next route never starts while this pick can
    /// still commit and the next pick never cancels it. False, with the pick dropped so it can't
    /// fire later, when the sheet didn't take it within `timeout`.
    func submit(_ pick: Pick, timeout: Duration = .seconds(10)) async -> Bool {
        awaited.insert(pick.id)
        defer {
            awaited.remove(pick.id)
            ended.remove(pick.id)
        }
        self.pick = pick
        opensAddApp = true
        guard await DebugLaunchRoute.wait(timeout: timeout, until: { self.pick != pick }) else {
            if self.pick == pick {
                self.pick = nil
            }
            return false
        }
        // No deadline once taken: the request ends when it commits or finds no app, and Cancel
        // or closing the sheet ends it at once, even while resolving the app is stalled.
        _ = await DebugLaunchRoute.wait(timeout: nil) { self.ended.contains(pick.id) }
        return true
    }
}

/// Runs debug routes one at a time, in the order they arrive, each to its end (``perform``
/// returns) before the next starts. A route that arrives meanwhile, from a `defaults write`,
/// waits its turn.
@MainActor
final class DebugRouteQueue {
    private let perform: @MainActor (DebugLaunchRoute) async -> Void
    private var pending = [DebugLaunchRoute]()
    private(set) var isRunning = false

    init(perform: @escaping @MainActor (DebugLaunchRoute) async -> Void) {
        self.perform = perform
    }

    func enqueue(_ route: DebugLaunchRoute) {
        pending.append(route)
        guard !isRunning else {
            return
        }
        isRunning = true
        Task { await drain() }
    }

    private func drain() async {
        while !pending.isEmpty {
            await perform(pending.removeFirst())
        }
        isRunning = false
    }
}

extension DebugLaunchRoute {
    /// Waits until `condition` holds, up to `timeout` (nil: no limit), checking every 50 ms.
    /// True when it held.
    @MainActor
    static func wait(timeout: Duration?, until condition: () -> Bool) async -> Bool {
        let deadline = timeout.map { ContinuousClock.now + $0 }
        while !condition() {
            if let deadline, ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }
}

/// Calls `onChange` with a key of ``DebugLaunchRoute/keys`` when it changes in the standard
/// defaults. KVO on UserDefaults also reports a `defaults write` from another process.
final class DebugDefaultsWatch: NSObject {
    private let onChange: @MainActor (String) -> Void

    init(onChange: @escaping @MainActor (String) -> Void) {
        self.onChange = onChange
        super.init()
        for key in DebugLaunchRoute.keys {
            UserDefaults.standard.addObserver(self, forKeyPath: key, options: [.new], context: nil)
        }
    }

    deinit {
        for key in DebugLaunchRoute.keys {
            UserDefaults.standard.removeObserver(self, forKeyPath: key)
        }
    }

    // swiftlint:disable:next block_based_kvo
    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard let keyPath else {
            return
        }
        let onChange = onChange
        Task { @MainActor in onChange(keyPath) }
    }
}
#endif
