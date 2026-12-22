//
//  MenuBarItemMover.swift
//  Ice
//
//  Menu bar item dragging adapted from Dimble (formerly Pelmet),
//  https://github.com/fif7y/dimble, © 2026 Gabriel Faucon, GPL-3.0.
//

import AppKit
import CoreGraphics

enum SyntheticInput {
    static let tag: Int64 = 0x4943_4532
}

enum MenuBarItemMover {
    @discardableResult
    static func commandDrag(from: CGPoint, to: CGPoint, jump: Bool = false) async -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            return false
        }
        source.userData = SyntheticInput.tag
        let originalPosition = CGEvent(source: nil)?.location
        guard await waitForPointerQuiet() else {
            return false
        }
        let shield = DragShield()
        shield.activate()
        defer { shield.deactivate() }

        func post(_ type: CGEventType, at point: CGPoint) {
            guard let event = CGEvent(
                mouseEventSource: source,
                mouseType: type,
                mouseCursorPosition: point,
                mouseButton: .left
            ) else {
                return
            }
            event.flags = type == .leftMouseUp ? [] : .maskCommand
            event.post(tap: .cghidEventTap)
        }

        func releaseCommand() {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: false) else {
                return
            }
            event.flags = []
            event.post(tap: .cghidEventTap)
        }

        post(.leftMouseDown, at: from)
        for _ in 0..<2 {
            shield.reassert()
            try? await Task.sleep(for: .milliseconds(40))
        }

        let path: [CGPoint]
        if jump {
            path = [to] + (1...5).map { CGPoint(x: to.x + ($0.isMultiple(of: 2) ? 1 : -1), y: to.y) } + [to]
        } else {
            let distance = abs(to.x - from.x) + abs(to.y - from.y)
            let steps = min(24, max(8, Int(distance / 20)))
            path = (1...steps).map { step in
                let fraction = CGFloat(step) / CGFloat(steps)
                return CGPoint(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction)
            }
        }
        for point in path {
            post(.leftMouseDragged, at: point)
            shield.reassert()
            try? await Task.sleep(for: .milliseconds(15))
        }
        try? await Task.sleep(for: .milliseconds(60))
        post(.leftMouseUp, at: to)
        releaseCommand()
        try? await Task.sleep(for: .milliseconds(40))
        if let originalPosition {
            CGWarpMouseCursorPosition(originalPosition)
        }
        return true
    }

    private static func waitForPointerQuiet() async -> Bool {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .scrollWheel,
        ]
        let deadline = Date.now.addingTimeInterval(1.5)
        while Date.now < deadline {
            let quiet = types.map {
                CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0)
            }.min() ?? .infinity
            if quiet >= 0.25 {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}

private final class DragShield {
    private var tap: CFMachPort?
    private var tapRunLoop: CFRunLoop?
    private var tapSource: CFRunLoopSource?
    private var active = false
    private let armed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var hideCount = 0

    private static let backgroundCursorOptIn: Bool = {
        typealias MainCID = @convention(c) () -> UInt32
        typealias SetProp = @convention(c) (UInt32, UInt32, CFString, CFTypeRef) -> Int32
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard
            let cidSymbol = dlsym(rtldDefault, "CGSMainConnectionID"),
            let setSymbol = dlsym(rtldDefault, "CGSSetConnectionProperty")
        else {
            return false
        }
        let cid = unsafeBitCast(cidSymbol, to: MainCID.self)()
        let error = unsafeBitCast(setSymbol, to: SetProp.self)(
            cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue
        )
        return error == 0
    }()

    func activate() {
        guard !active else {
            return
        }
        active = true
        _ = Self.backgroundCursorOptIn
        reassert()
        startTap()
    }

    func reassert() {
        guard active else {
            return
        }
        CGAssociateMouseAndMouseCursorPosition(0)
        CGDisplayHideCursor(CGMainDisplayID())
        hideCount += 1
    }

    func deactivate() {
        guard active else {
            return
        }
        lock.lock()
        active = false
        let tap = self.tap
        self.tap = nil
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapRunLoop, let tapSource {
            CFRunLoopRemoveSource(tapRunLoop, tapSource, .commonModes)
            CFRunLoopStop(tapRunLoop)
        }
        tapSource = nil
        tapRunLoop = nil
        while hideCount > 0 {
            CGDisplayShowCursor(CGMainDisplayID())
            hideCount -= 1
        }
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func startTap() {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let userInfo {
                    Unmanaged<DragShield>.fromOpaque(userInfo).takeUnretainedValue().reenableTap()
                }
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == SyntheticInput.tag {
                return Unmanaged.passUnretained(event)
            }
            return nil
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return
        }
        self.tap = tap
        let thread = Thread { [weak self] in
            guard let self, let tap = self.tap else {
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            self.tapSource = source
            self.tapRunLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.armed.signal()
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "ice.drag-shield"
        thread.start()
        _ = armed.wait(timeout: .now() + 1)
    }

    func reenableTap() {
        lock.lock()
        defer { lock.unlock() }
        guard active, let tap else {
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}
