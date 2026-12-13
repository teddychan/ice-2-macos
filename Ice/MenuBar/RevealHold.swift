//
//  RevealHold.swift
//  Ice
//

import Foundation

/// How long an item opened from the Ice Bar stays shown.
///
/// The item stays shown while a menu, popover or window that its app opened after the press is on
/// screen, including one drawn by a helper process of the app. A window that was already on screen
/// before the press never counts, so an app's ordinary main window doesn't keep its item shown,
/// and neither does one that comes into view with a Space change.
/// After the last one closes the item hides after a short grace, so moving into a submenu or a
/// second click doesn't make it disappear.
///
/// There is no time limit: the item stays shown for as long as anything the press opened is
/// open, even a main or settings window left open for hours. An item that hides while the
/// person still uses the window it opened looks broken. Ice's check for newly opened apps waits
/// until the hold ends, since it would show every hidden item under that window.
///
/// Everything here is pure: the caller reads windows (number, owner pid, layer and whether on
/// screen only, which need no Screen Recording permission) and asks this type what to do.
enum RevealHold {
    /// How long to wait for anything to open before hiding again.
    static let openWait: Duration = .seconds(2)
    /// How long the item stays shown after the last menu, popover or window closes.
    static let grace: Duration = .seconds(1)

    /// One window: its number, its owner's pid, its layer and whether it is on screen.
    struct Window: Hashable {
        let number: Int
        let owner: pid_t
        let layer: Int
        var isOnScreen = true
    }

    /// Every window just before the press, on any Space, by number: whether it was on screen.
    /// Built once per press, then asked on every poll.
    struct Baseline {
        private let onScreen: [Int: Bool]

        init(_ windows: [Window]) {
            onScreen = Dictionary(windows.map { ($0.number, $0.isOnScreen) }, uniquingKeysWith: { $0 || $1 })
        }

        /// Whether window `number` was there at the press: nil if not, else whether on screen.
        subscript(number: Int) -> Bool? {
            onScreen[number]
        }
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

    /// Whether any window on screen `now` was opened after the press by the app: it is owned by
    /// one of its processes (`isApp`), is at a layer that counts, and was either not there at
    /// all just before the press or was there off screen, as a popover or menu the app reuses.
    ///
    /// - Parameters:
    ///   - before: every window just before the press, on screen or not, on any Space.
    ///   - now: the windows on screen now.
    ///   - spaceChanged: whether the active Space has changed since the press. A window that
    ///     existed off screen at the press may then just be on the Space that came up, such as
    ///     the app's main window, so from then on only windows new since the press count.
    static func isOpen(
        before: Baseline,
        now: [Window],
        spaceChanged: Bool,
        isApp: (pid_t) -> Bool,
        mainMenuLevel: Int,
        statusLevel: Int
    ) -> Bool {
        now.contains { window in
            let isNew = switch before[window.number] {
            case nil: true
            case false?: !spaceChanged
            case true?: false
            }
            return isNew
                && counts(layer: window.layer, mainMenuLevel: mainMenuLevel, statusLevel: statusLevel)
                && isApp(window.owner)
        }
    }

    /// Whether `process` belongs to the app of `owner`, the process that owns the item: another
    /// process of the same app (the same bundle identifier), or a process inside the same
    /// outermost app bundle (a helper, XPC service or login item shipped in the app). A shared
    /// bundle identifier prefix says nothing: `com.google.drivefs` and `com.google.Chrome` are
    /// different apps. An app nested inside another app's bundle matches that outer app too, as
    /// it ships with it.
    ///
    /// Both paths must have their symbolic links resolved, so a helper reached through a link
    /// still matches the app it lives in (the caller resolves them).
    static func isPart(_ process: Process, of owner: Process) -> Bool {
        if let root = owner.path.flatMap(appRoot), let path = process.path,
           path == root || path.hasPrefix(root + "/") {
            return true
        }
        if let ownerID = owner.bundleIdentifier, let id = process.bundleIdentifier {
            return id == ownerID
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
        guard let lastOpen else {
            return elapsed >= openWait
        }
        return elapsed - lastOpen >= grace
    }
}
