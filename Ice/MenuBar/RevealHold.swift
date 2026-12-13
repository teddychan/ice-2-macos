//
//  RevealHold.swift
//  Ice
//

import Foundation

/// How long an item opened from the Ice Bar stays shown.
///
/// The item stays shown while a menu, popover or window that its app opened after the press is on
/// screen, including one drawn by a helper process of the app. A window that was already on screen
/// before the press never counts, so an app's ordinary main window doesn't keep its item shown.
/// After the last one closes the item hides after a short grace, so moving into a submenu or a
/// second click doesn't make it disappear.
///
/// Everything here is pure: the caller reads windows (owner pid, number and layer only, which
/// need no Screen Recording permission) and asks this type what to do.
enum RevealHold {
    /// How long to wait for anything to open before hiding again.
    static let openWait: Duration = .seconds(2)
    /// How long the item stays shown after the last menu, popover or window closes.
    static let grace: Duration = .seconds(1)
    /// The longest the item stays shown while nothing of its app's is open.
    static let cap: Duration = .seconds(120)

    /// One on-screen window: its number, its owner's pid and its layer.
    struct Window: Hashable {
        let number: Int
        let owner: pid_t
        let layer: Int
    }

    /// A process, as far as it can be told without Screen Recording permission.
    struct Process: Equatable {
        /// The path of its bundle or executable, if known.
        let path: String?
        let bundleIdentifier: String?
    }

    /// The layers that never count: the menu bar and its status items, which belong to the
    /// item itself rather than to anything it opened. Layers below normal windows (desktop) don't
    /// count either.
    static func counts(layer: Int, mainMenuLevel: Int, statusLevel: Int) -> Bool {
        layer >= 0 && layer != mainMenuLevel && layer != statusLevel
    }

    /// Whether any window in `now` was opened after the press by the app: it is owned by one of
    /// its processes (`isApp`), was not on screen in `before`, and is at a layer that counts.
    static func isOpen(
        before: Set<Window>,
        now: [Window],
        isApp: (pid_t) -> Bool,
        mainMenuLevel: Int,
        statusLevel: Int
    ) -> Bool {
        let earlier = Set(before.map(\.number))
        return now.contains { window in
            !earlier.contains(window.number)
                && counts(layer: window.layer, mainMenuLevel: mainMenuLevel, statusLevel: statusLevel)
                && isApp(window.owner)
        }
    }

    /// Whether `process` belongs to the app of `owner`, the process that owns the item: it is
    /// inside the same outermost app bundle (a helper, XPC service or login item shipped in the
    /// app), or its bundle identifier extends the owner's or the owner's extends it (a helper
    /// such as `com.example.App.Helper` installed elsewhere).
    static func isPart(_ process: Process, of owner: Process) -> Bool {
        if let root = owner.path.flatMap(appRoot), let path = process.path,
           path == root || path.hasPrefix(root + "/") {
            return true
        }
        if let ownerID = owner.bundleIdentifier, let id = process.bundleIdentifier {
            return id == ownerID || id.hasPrefix(ownerID + ".") || ownerID.hasPrefix(id + ".")
        }
        return false
    }

    /// The outermost `.app` bundle in `path`, so a helper app nested inside another app maps to
    /// the app that ships it. Nil when `path` is not inside an app bundle.
    static func appRoot(of path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return nil
        }
        return components[...index].joined(separator: "/")
    }

    /// Whether to hide the item again.
    /// - Parameters:
    ///   - elapsed: the time since the press.
    ///   - openNow: whether something the press opened is on screen now.
    ///   - lastOpen: when something the press opened was last seen on screen, since the press,
    ///     or nil if nothing has opened.
    static func shouldHide(elapsed: Duration, openNow: Bool, lastOpen: Duration?) -> Bool {
        // Never hide under the person while something from the press is open.
        if openNow {
            return false
        }
        if elapsed >= cap {
            return true
        }
        guard let lastOpen else {
            return elapsed >= openWait
        }
        return elapsed - lastOpen >= grace
    }
}
