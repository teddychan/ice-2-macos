//
//  MissionControlCheck.swift
//  Ice
//

import AppKit

/// Tells from the public window list whether Mission Control or App Exposé is up, so the Ice Bar
/// can close. macOS has no documented signal for either, and on macOS 27 the Dock accepts
/// observers for its undocumented accessibility notifications but sends none.
enum MissionControlCheck {
    // Apple documents none of these values. Measured on macOS 27.3.1 on 24 Dec 2026: Mission
    // Control and App Exposé draw a window over the whole display on layer 19, and Show Desktop
    // draws one on layer 18, which must leave the Ice Bar alone. If a later macOS changes them,
    // nothing matches and the Ice Bar stays open.
    static let owner = "WindowManager"
    static let overviewLayer = 19

    /// What the check reads of one window. Never its title.
    struct Window {
        var owner: String?
        var layer: Int?
        var bounds: CGRect?
        var isOnScreen: Bool?
    }

    /// Whether the Ice Bar should close. `windows` is nil when the list couldn't be read, and
    /// `displays` has the frames in the window list's coordinates. Anything unknown leaves the bar open.
    static func closesIceBar(windows: [Window]?, displays: [CGRect]) -> Bool {
        (windows ?? []).contains { window in
            guard
                window.owner == owner, window.layer == overviewLayer, window.isOnScreen == true,
                let bounds = window.bounds
            else {
                return false
            }
            return displays.contains { !$0.isEmpty && bounds.contains($0) }
        }
    }

    /// The windows on screen now, or nil when macOS gives no list.
    static func readWindows() -> [Window]? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        return list?.map { window in
            Window(
                owner: window[kCGWindowOwnerName as String] as? String,
                layer: window[kCGWindowLayer as String] as? Int,
                bounds: (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) },
                isOnScreen: window[kCGWindowIsOnscreen as String] as? Bool
            )
        }
    }

    /// The displays' frames, with the origin at the top left as in the window list.
    static func displayFrames() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            return []
        }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// Runs ``MissionControlCheck`` while the Ice Bar is open, and nothing while it is closed.
@MainActor
final class MissionControlWatch {
    /// Four reads a second at most.
    nonisolated static let interval: TimeInterval = 0.25

    private let interval: TimeInterval
    private let isOverviewUp: () -> Bool
    private var timer: Timer?

    var isRunning: Bool { timer != nil }

    init(
        interval: TimeInterval = MissionControlWatch.interval,
        isOverviewUp: @escaping () -> Bool = {
            MissionControlCheck.closesIceBar(
                windows: MissionControlCheck.readWindows(),
                displays: MissionControlCheck.displayFrames()
            )
        }
    ) {
        self.interval = interval
        self.isOverviewUp = isOverviewUp
    }

    /// Checks until `isOpen` is false or ``stop()``. Calls `close` once, when an overview is up.
    func start(isOpen: @escaping () -> Bool, close: @escaping () -> Void) {
        stop()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.timer === timer else {
                    timer.invalidate()
                    return
                }
                guard isOpen() else {
                    self.stop()
                    return
                }
                if self.isOverviewUp() {
                    self.stop()
                    close()
                }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
