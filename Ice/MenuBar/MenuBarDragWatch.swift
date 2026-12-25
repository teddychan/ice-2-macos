//
//  MenuBarDragWatch.swift
//  Ice
//

import AppKit

/// Notices a Command-drag in the menu bar.
///
/// Only a press is watched, because macOS may keep the rest of a drag to itself. After a press with
/// Command in the menu bar the button is looked at until it is let go, and at no other time. Neither
/// needs a permission.
@MainActor
enum MenuBarDragWatch {
    static func start(_ notice: @escaping @MainActor (MenuBarAgentClient.Hint) -> Void) -> () -> Void {
        var drag: Task<Void, Never>?
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { event in
            let start = NSEvent.mouseLocation
            guard event.modifierFlags.contains(.command), isInMenuBar(start, screens: screens) else {
                return
            }
            drag?.cancel()
            notice(.dragBegan)
            drag = Task { @MainActor in
                while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard !Task.isCancelled else {
                    return
                }
                notice(.dragEnded(movedInMenuBar: isDrag(from: start, to: NSEvent.mouseLocation, screens: screens)))
            }
        }
        let activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { notice(.cameToFront) } }
        return {
            drag?.cancel()
            monitor.map(NSEvent.removeMonitor)
            NotificationCenter.default.removeObserver(activation)
        }
    }

    /// A screen and the height of its menu bar.
    struct Screen {
        let frame: CGRect
        let menuBar: CGFloat
    }

    private static var screens: [Screen] {
        NSScreen.screens.map {
            Screen(frame: $0.frame, menuBar: max(NSStatusBar.system.thickness, $0.safeAreaInsets.top) + 2)
        }
    }

    /// `slack`: how far below the menu bar still counts.
    static func isInMenuBar(_ point: CGPoint, screens: [Screen], slack: CGFloat = 0) -> Bool {
        screens.contains { screen in
            screen.frame.insetBy(dx: -1, dy: -1).contains(point) && point.y >= screen.frame.maxY - screen.menuBar - slack
        }
    }

    /// Whether a press at `start` let go at `end` can have moved an icon. The pointer may stray a
    /// little below the menu bar, and a click isn't a drag.
    static func isDrag(from start: CGPoint, to end: CGPoint, screens: [Screen]) -> Bool {
        abs(end.x - start.x) > 3 && isInMenuBar(end, screens: screens, slack: 24)
    }
}
