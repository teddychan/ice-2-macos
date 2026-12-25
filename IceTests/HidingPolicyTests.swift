//
//  HidingPolicyTests.swift
//  IceTests
//

import ApplicationServices
import Foundation
import Testing
@testable import Ice_2

/// The bridge's walk over MenuBarAgent's tree, on a fake tree: any failed read of the tree's
/// shape, or a walk the caps cut short, makes the snapshot incomplete.
struct MenuBarAgentWalkTests {
    private let apps: [NSNumber: [AnyHashable: Any]] = [42: ["bundle": "com.example.app", "name": "App"]]
    private let clock: [String: Any] = ["AXIdentifier": "com.apple.menuextra.clock", "AXTitle": "Clock"]
    private let app: [String: Any] = ["pid": 42]

    private func failure(_ error: AXError) -> NSNumber {
        NSNumber(value: error.rawValue)
    }

    private func walk(_ windows: [[String: Any]]) -> (rows: [[String: String]], complete: Bool) {
        var complete: ObjCBool = false
        let rows = ICEMenuBarAgentSnapshotOfFakeTree(["AXChildren": windows], apps, 1, &complete, nil, nil)
        return (rows, complete.boolValue)
    }

    private func window(_ groups: [[String: Any]]) -> [String: Any] {
        ["AXRole": "AXWindow", "AXChildren": groups]
    }

    @Test func aWholeReadIsComplete() {
        let result = walk([window([["AXChildren": [app, clock]]])])
        #expect(result.complete)
        #expect(result.rows.contains { $0["bundle"] == "com.example.app" && $0["pid"] == "42" })
        #expect(result.rows.contains { $0["identifier"] == "com.apple.menuextra.clock" })
    }

    @Test func aFailedRoleReadIsIncomplete() {
        let unreadable: [String: Any] = ["errors": ["AXRole": failure(.cannotComplete)], "AXChildren": [app]]
        #expect(!walk([unreadable, window([["AXChildren": [clock]]])]).complete)
    }

    @Test func aFailedOwnerReadIsIncomplete() {
        let item: [String: Any] = ["pidError": failure(.cannotComplete)]
        #expect(!walk([window([["AXChildren": [item, clock]]])]).complete)
    }

    @Test func anOwnerThatQuitIsIncomplete() {
        #expect(!walk([window([["AXChildren": [["pid": 77], clock]]])]).complete)
    }

    @Test func aFailedChildrenReadIsIncomplete() {
        let group: [String: Any] = ["errors": ["AXChildren": failure(.invalidUIElement)]]
        #expect(!walk([window([group, ["AXChildren": [clock]]])]).complete)
    }

    @Test func aWalkCutShortByTheDepthCapIsIncomplete() {
        var nested: [String: Any] = app
        for _ in 0..<6 {
            nested = ["AXChildren": [nested]]
        }
        #expect(!walk([window([nested, ["AXChildren": [clock]]])]).complete)
    }

    /// One collect node per group plus one for the clock leaf (see `ICECollect`).
    private func groupsWithClock(_ count: Int) -> [[String: Any]] {
        (0..<count).map { _ in ["AXChildren": [clock]] }
    }

    /// MenuBarAgent repeats one menu bar per display/Space. A shared global budget of 256 would
    /// mark this incomplete (~400 nodes); a per-window budget must not (#262).
    @Test func manyMenuBarWindowsUnderThePerWindowBudgetAreComplete() {
        let windows = (0..<2).map { _ in window(groupsWithClock(100)) }
        let result = walk(windows)
        #expect(result.complete)
        #expect(result.rows.contains { $0["identifier"] == "com.apple.menuextra.clock" })
    }

    /// Matches `ICEMenuBarWalkWindowBudget` in MenuBarAgentBridge.m (not exported to Swift).
    private let windowBudget = 64

    @Test func manyMenuBarWindowsAtTheWindowBudgetAreComplete() {
        let windows = (0..<windowBudget).map { _ in window([["AXChildren": [clock]]]) }
        #expect(walk(windows).complete)
    }

    @Test func aWalkCutShortByTheWindowCapIsIncomplete() {
        let windows = (0..<(windowBudget + 1)).map { _ in window([["AXChildren": [clock]]]) }
        #expect(!walk(windows).complete)
    }

    @Test func aWalkCutShortByTheSizeCapIsIncomplete() {
        #expect(!walk([window(groupsWithClock(130))]).complete)
    }

    @Test func anEmptyReadIsIncomplete() {
        #expect(!walk([window([])]).complete)
        #expect(!walk([]).complete)
    }

    @Test func aMissingAttributeIsNotAFailure() {
        // Groups have no identifier (no value), which is not a failed read.
        let group: [String: Any] = ["AXChildren": [app, clock], "errors": ["AXIdentifier": failure(.attributeUnsupported)]]
        #expect(walk([window([group])]).complete)
    }
}

/// Round 4: the bridge requires the root's window list and each window's role and items.
struct MenuBarAgentRequiredAttributeTests {
    private let apps: [NSNumber: [AnyHashable: Any]] = [42: ["bundle": "com.example.app", "name": "App"]]
    private let clock: [String: Any] = ["AXIdentifier": "com.apple.menuextra.clock", "AXTitle": "Clock"]
    private var good: [String: Any] { ["AXRole": "AXWindow", "AXChildren": [["AXChildren": [["pid": 42], clock]]]] }

    private func isComplete(_ root: [String: Any]) -> Bool {
        var complete: ObjCBool = false
        _ = ICEMenuBarAgentSnapshotOfFakeTree(root, apps, 1, &complete, nil, nil)
        return complete.boolValue
    }

    @Test func aGoodWindowIsComplete() {
        #expect(isComplete(["AXChildren": [good]]))
    }

    @Test func aMissingWindowListIsIncomplete() {
        #expect(!isComplete([:]))
        #expect(!isComplete(["AXChildren": "not a list"]))
    }

    @Test func aWindowWithoutARoleCantHideBehindAGoodOne() {
        let roleless: [String: Any] = ["AXChildren": [["AXChildren": [["pid": 42]]]]]
        #expect(!isComplete(["AXChildren": [roleless, good]]))
        #expect(!isComplete(["AXChildren": [["AXRole": 7], good]]), "a role of the wrong type")
    }

    @Test func aWindowWithoutItsItemListIsIncomplete() {
        #expect(!isComplete(["AXChildren": [["AXRole": "AXWindow"], good]]))
        #expect(!isComplete(["AXChildren": [["AXRole": "AXWindow", "AXChildren": "x"], good]]))
    }
}

/// What an incomplete walk says about itself: which read failed, with which error, and whether
/// another read may do better (#266).
struct MenuBarAgentFailedReadTests {
    private static let clock: [String: Any] = ["AXIdentifier": "com.apple.menuextra.clock", "AXTitle": "Clock"]
    private static let good = window([["AXChildren": [clock]]])
    private static let apps: [NSNumber: [AnyHashable: Any]] = [
        42: ["bundle": "com.example.app", "name": "App"],
        43: ["bundle": "com.apple.systemuiserver", "name": "SystemUIServer"],
    ]

    private static func window(_ groups: [[String: Any]]) -> [String: Any] {
        ["AXRole": "AXWindow", "AXChildren": groups]
    }

    /// `element` with one attribute that fails with `error`.
    private static func failing(
        _ attribute: String,
        _ error: AXError,
        in element: [String: Any] = [:]
    ) -> [String: Any] {
        element.merging(["errors": [attribute: NSNumber(value: error.rawValue)]]) { $1 }
    }

    private static func walk(_ root: [String: Any], timeLimit: TimeInterval = 1) -> MenuBarAgentClient.Snapshot {
        var complete: ObjCBool = false
        var transient: ObjCBool = false
        var reason: NSString?
        let rows = ICEMenuBarAgentSnapshotOfFakeTree(root, apps, timeLimit, &complete, &transient, &reason)
        return MenuBarAgentClient.Snapshot(
            rows: rows, isComplete: complete.boolValue, reason: reason as String?, mayBeTransient: transient.boolValue
        )
    }

    @Test func aFailedReadNamesItselfAndItsErrorAndMayBeTransient() {
        let expected: [(root: [String: Any], reason: String)] = [
            (Self.failing("AXChildren", .cannotComplete), "window list read failed (AX error -25204)"),
            ([:], "window list read failed (AX error -25212)"),
            (["AXChildren": [Self.failing("AXRole", .invalidUIElement), Self.good]],
             "window role read failed (AX error -25202)"),
            (["AXChildren": [Self.failing("AXChildren", .cannotComplete, in: ["AXRole": "AXWindow"]), Self.good]],
             "window items read failed (AX error -25204)"),
            (["AXChildren": [Self.window([Self.failing("AXIdentifier", .cannotComplete), Self.clock])]],
             "item AXIdentifier read failed (AX error -25204)"),
            (["AXChildren": [Self.window([["pidError": NSNumber(value: AXError.invalidUIElement.rawValue)], Self.clock])]],
             "item owner read failed (AX error -25202)"),
            (["AXChildren": [Self.window([["pid": 77], Self.clock])]], "owner quit"),
        ]
        for (root, reason) in expected {
            let snapshot = Self.walk(root)
            #expect(!snapshot.isComplete)
            #expect(snapshot.reason == reason)
            #expect(snapshot.mayBeTransient, "\(reason)")
        }
    }

    /// Trees no second read would do better on.
    private static var lasting: [(root: [String: Any], reason: String)] {
        var deep = clock
        for _ in 0..<6 {
            deep = ["AXChildren": [deep]]
        }
        let wide = window((0..<130).map { _ in ["AXChildren": [clock]] })
        let quit: [String: Any] = ["pid": 77]
        return [
            (["AXChildren": [window([deep])]], "walk too deep"),
            (["AXChildren": [wide]], "walk too large"),
            (["AXChildren": (0..<65).map { _ in good }], "too many menu bar windows"),
            // A locked screen or a display that is off: no window until it comes back.
            (["AXChildren": [[String: Any]]()], "no menu bar window"),
            (["AXChildren": [window([])]], "no items"),
            (["AXChildren": "not a list"], "window list of the wrong type"),
            // Accessibility was turned off mid-walk.
            (failing("AXChildren", .apiDisabled), "window list read failed (AX error -25211)"),
            // Both kinds in one walk: the lasting one decides, and is the one named.
            (["AXChildren": [window([quit]), wide]], "walk too large"),
            (["AXChildren": [wide, window([quit])]], "walk too large"),
        ]
    }

    @Test func aReasonThatLastsIsReportedAsSuch() {
        for (root, reason) in Self.lasting {
            let snapshot = Self.walk(root)
            #expect(!snapshot.isComplete)
            #expect(snapshot.reason == reason)
            #expect(!snapshot.mayBeTransient, "\(reason)")
        }
        #expect(!Self.walk(["AXChildren": [Self.good]]).mayBeTransient, "nor is a complete read transient")
    }

    /// Past the time limit no read starts, wherever the walk is; the walk's clock is the tree's.
    @Test func aWalkPastItsTimeLimitStopsReadingAndIsIncomplete() {
        let slow: [String: Any] = ["seconds": 0.4]
        func check(_ name: Comment, _ tree: (NSMutableArray) -> [String: Any]) {
            let later = NSMutableArray()
            let root = tree(later)
            let whole = Self.walk(root, timeLimit: 100)
            #expect(whole.isComplete, name)
            #expect(later.count > 0, name)
            later.removeAllObjects()
            let cut = Self.walk(root, timeLimit: 1)
            #expect(!cut.isComplete, name)
            #expect(cut.reason == "walk out of time", name)
            #expect(cut.mayBeTransient, name)
            #expect(later.count == 0, name)
        }
        // Each slow item takes two reads (identifier, children): 1.6 s for two.
        let slowGroups = [slow, slow]
        check("between items") { later in
            ["AXChildren": [Self.window(slowGroups + [Self.clock.merging(["reads": later]) { $1 }])]]
        }
        check("between windows") { later in
            ["AXChildren": [Self.window(slowGroups + [Self.clock]), Self.good.merging(["reads": later]) { $1 }]]
        }
        // SystemUIServer's extras are searched by description, deeper than other items.
        check("among SystemUIServer's extras") { later in
            let extras: [[String: Any]] = [
                ["AXDescription": "VPN", "seconds": 0.6], ["AXDescription": "Eject", "seconds": 0.6],
                ["AXDescription": "Clock", "reads": later],
            ]
            return ["AXChildren": [Self.window([["pid": 43, "AXChildren": extras]])]]
        }
    }

    /// The last read has no later one to notice that time ran out during it.
    @Test func aWalkWhoseLastReadEndsLateIsIncomplete() {
        // Two reads, the identifier and the title: 1.2 s.
        let tree: [String: Any] = ["AXChildren": [Self.window([Self.clock.merging(["seconds": 0.6]) { $1 }])]]
        #expect(Self.walk(tree, timeLimit: 2).isComplete)
        let late = Self.walk(tree, timeLimit: 1)
        #expect(!late.isComplete)
        #expect(late.reason == "walk out of time")
        #expect(late.mayBeTransient)
    }

    @Test func theLookupOfMenuBarAgentCountsTowardTheWalksTimeLimit() {
        let tree = ["AXChildren": [Self.good], "lookupSeconds": 1.1] as [String: Any]
        #expect(Self.walk(tree, timeLimit: 2).isComplete)
        let late = Self.walk(tree, timeLimit: 1)
        #expect(!late.isComplete)
        #expect(late.reason == "walk out of time")
        #expect(late.mayBeTransient)
    }
}

/// The search behind an Ice Bar click: once the click is out of date (too late, or canceled by
/// sleep or another click) it presses nothing.
struct MenuBarAgentPressTests {
    private let apps: [NSNumber: [AnyHashable: Any]] = [42: ["bundle": "com.example.app", "name": "App"]]

    /// Presses the clock in a bar whose clock takes `seconds` to read, after `padding`.
    private func press(
        seconds: Double = 0,
        padding: [[String: Any]] = [],
        lookupSeconds: Double = 0,
        isCancelled: (NSMutableArray) -> Bool = { _ in false }
    ) -> (pid: pid_t, reads: [String]) {
        let reads = NSMutableArray()
        let clock: [String: Any] = ["AXIdentifier": "com.apple.menuextra.clock", "seconds": seconds, "reads": reads]
        let root: [String: Any] = [
            "AXChildren": [["AXRole": "AXWindow", "AXChildren": padding + [clock]]], "lookupSeconds": lookupSeconds,
        ]
        let pid = ICEMenuBarAgentPressInFakeTree(root, apps, nil, ["com.apple.menuextra.clock"], 1) {
            isCancelled(reads)
        }
        return (pid, reads.compactMap { $0 as? String })
    }

    @Test func theItemIsPressedOnce() {
        let result = press()
        #expect(result.pid == ICEFakeAgentPID)
        #expect(result.reads == ["AXIdentifier", "AXPosition", "press"], "found, seen to be in the bar, pressed")
    }

    @Test func anAppsItemIsPressedByItsBundle() {
        let reads = NSMutableArray()
        let root: [String: Any] = ["AXChildren": [["AXChildren": [["pid": 42, "reads": reads]]]]]
        let pid = ICEMenuBarAgentPressInFakeTree(root, apps, "com.example.app", [], 1) { false }
        #expect(pid == 42)
        #expect(reads == ["AXPosition", "press"])
    }

    @Test func aSearchPastItsTimeLimitStopsAndPressesNothing() {
        let result = press(padding: [["seconds": 0.6], ["seconds": 0.6]])
        #expect(result.pid == 0)
        #expect(result.reads.isEmpty, "it didn't even reach the item")
    }

    /// Finding MenuBarAgent takes time too, and the caller's deadline doesn't move for it.
    @Test func theLookupOfMenuBarAgentCountsTowardTheTimeLimit() {
        // Two reads: which item it is, and whether it is in the bar.
        #expect(press(seconds: 0.3, lookupSeconds: 0.3).pid == ICEFakeAgentPID)
        let late = press(seconds: 0.3, lookupSeconds: 0.6)
        #expect(late.pid == 0)
        #expect(late.reads == ["AXIdentifier", "AXPosition"])
        #expect(press(lookupSeconds: 1.1).reads.isEmpty)
    }

    @Test func aDeadlineReachesTheBridgeUnmoved() {
        let deadline = ContinuousClock.now + .seconds(1.5)
        let given = MenuBarAgentClient.bridgeTime(deadline)
        usleep(200_000)
        let later = MenuBarAgentClient.bridgeTime(deadline)
        let now = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        #expect(given <= now + 1.5)
        #expect(given > now, "still ahead on the bridge's clock")
        #expect(abs(later - given) < 0.1, "whenever it is converted, it is the same moment")
    }

    /// The app's own two calls, on a tree whose clock runs like the bridge's: each read takes
    /// `seconds`, and so does finding MenuBarAgent.
    private func liveCalls(seconds: Double) -> (snapshot: MenuBarAgentClient.Snapshot, pid: pid_t, reads: [String]) {
        let reads = NSMutableArray()
        let clock: [String: Any] = [
            "AXIdentifier": "com.apple.menuextra.clock", "AXTitle": "Clock", "seconds": seconds, "reads": reads,
        ]
        let root: [String: Any] = [
            "AXChildren": [["AXRole": "AXWindow", "AXChildren": [clock]]], "lookupSeconds": seconds,
        ]
        let client = MenuBarAgentClient.live
        var snapshot = MenuBarAgentClient.Snapshot(rows: [], isComplete: false)
        var pid: pid_t = -1
        func onFakeTree(_ body: (ContinuousClock.Instant) -> Void) {
            let deadline = ContinuousClock.now + .seconds(10)
            let start = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
            ICEMenuBarAgentWithFakeTree(root, apps, start) { body(deadline) }
        }
        onFakeTree { snapshot = client.snapshot($0) }
        reads.removeAllObjects()
        onFakeTree { pid = client.press(nil, ["com.apple.menuextra.clock"], $0) { false } }
        return (snapshot, pid, reads.compactMap { $0 as? String })
    }

    @Test func bothLiveCallsPassTheirDeadlineOn() {
        // Of 10 s, a read takes four steps (the lookup, three attributes) and a press three.
        let inTime = liveCalls(seconds: 2)
        #expect(inTime.snapshot.isComplete)
        #expect(inTime.pid == ICEFakeAgentPID)
        #expect(inTime.reads == ["AXIdentifier", "AXPosition", "press"])
        let late = liveCalls(seconds: 5.5)
        #expect(!late.snapshot.isComplete)
        #expect(late.snapshot.reason == "walk out of time")
        #expect(late.pid == 0)
        #expect(late.reads == ["AXIdentifier"])
    }

    @Test func aCanceledSearchStopsAndPressesNothing() {
        let result = press { _ in true }
        #expect(result.pid == 0)
        #expect(result.reads.isEmpty)
    }

    /// The read that finds the item is the slow one, or the cancellation comes during it.
    @Test func anItemFoundTooLateIsNotPressed() {
        let late = press(seconds: 2)
        #expect(late.pid == 0)
        #expect(late.reads == ["AXIdentifier"])
        let canceled = press { $0.count > 0 }
        #expect(canceled.pid == 0)
        #expect(canceled.reads == ["AXIdentifier"])
    }
}

/// Where the icons are. macOS keeps an icon that is switched off in the tree, outside the bar.
struct MenuBarAgentPlaceTests {
    private let apps: [NSNumber: [AnyHashable: Any]] = [
        42: ["bundle": "com.example.app", "name": "App"], 43: ["bundle": "com.example.other", "name": "Other"],
        44: ["bundle": Constants.bundleIdentifier, "name": "Ice 2"],
    ]

    private func place(_ x: Double, y: Double = 0, width: Double = 20, _ element: [String: Any] = [:]) -> [String: Any] {
        var origin = CGPoint(x: x, y: y)
        var size = CGSize(width: width, height: 24)
        return element.merging([
            "AXPosition": AXValueCreate(.cgPoint, &origin)!, "AXSize": AXValueCreate(.cgSize, &size)!,
        ]) { $1 }
    }

    private func bar(_ x: Double, _ slots: [[String: Any]]) -> [String: Any] {
        place(x, width: 1000, ["AXRole": "AXWindow", "AXChildren": slots])
    }

    private func read(_ bars: [[String: Any]]) -> MenuBarAgentClient.Snapshot {
        var complete: ObjCBool = false
        let rows = ICEMenuBarAgentSnapshotOfFakeTree(["AXChildren": bars], apps, 1, &complete, nil, nil)
        return MenuBarAgentClient.Snapshot(rows: rows, isComplete: complete.boolValue)
    }

    private let bluetooth: [String: Any] = ["AXIdentifier": "com.apple.menuextra.bluetooth", "AXTitle": "Bluetooth"]
    private let clock: [String: Any] = ["AXIdentifier": "com.apple.menuextra.clock", "AXTitle": "Clock"]

    @Test func iconsAreReadFromLeftToRightWithTheIceIconAndWithoutTheClock() {
        let snapshot = read([bar(0, [
            place(900, clock), place(300, ["pid": 43]), place(500, bluetooth), place(100, ["pid": 42]), place(400, ["pid": 44]),
        ])])
        #expect(snapshot.isComplete)
        #expect(snapshot.icons?.visible == [
            "bundle:com.example.app", "bundle:com.example.other", MenuBarAgentClient.iceIconID, "system:1",
        ])
        #expect(!snapshot.items.contains { $0.id == MenuBarAgentClient.iceIconID }, "Ice never lists itself")
    }

    /// A second display repeats the icons, and one that isn't drawn is none.
    @Test func theIconsOfAnAppAreCountedInOneMenuBar() {
        let app = ["pid": 42] as [String: Any]
        let one = read([bar(0, [place(100, app), place(300, ["pid": 43])]), bar(2000, [place(2100, app)])])
        let two = read([bar(0, [place(100, app), place(200, app), place(300, y: -500, app), place(400, ["pid": 43])])])
        #expect(one.signatures["bundle:com.example.app"] == "com.example.app 42 1")
        #expect(two.signatures["bundle:com.example.app"] == "com.example.app 42 2")
        #expect(one.signatures["bundle:com.example.other"] == two.signatures["bundle:com.example.other"])
    }

    @Test func anIconOutsideTheBarIsInTheTreeButNotDrawn() {
        let snapshot = read([bar(0, [place(100, ["pid": 42]), place(300, y: -500, bluetooth), place(0, width: 0, ["pid": 43])])])
        #expect(snapshot.drawnIDs == ["bundle:com.example.app"])
        #expect(snapshot.icons?.visible == ["bundle:com.example.app"])
        #expect(Set(snapshot.items.map(\.id)) == ["bundle:com.example.app", "system:1", "bundle:com.example.other"])
    }

    @Test func theLeftmostIconOfAnAppIsItsPlace() {
        let snapshot = read([bar(0, [place(600, ["pid": 42]), place(300, ["pid": 43]), place(100, ["pid": 42])])])
        #expect(snapshot.icons?.visible == ["bundle:com.example.app", "bundle:com.example.other"])
    }

    @Test func placesInTwoBarsAreNeverCompared() {
        let left = bar(-1000, [place(-200, ["pid": 42]), place(-300, ["pid": 43])])
        let right = bar(0, [place(100, ["pid": 42]), place(300, ["pid": 43]), place(200, bluetooth)])
        let snapshot = read([right, left])
        #expect(snapshot.icons?.visible == ["bundle:com.example.app", "system:1", "bundle:com.example.other"])
        #expect(read([left, right]).icons?.visible == ["bundle:com.example.other", "bundle:com.example.app"])
    }

    @Test func withoutPlacesThereIsNoOrder() {
        let snapshot = read([["AXRole": "AXWindow", "AXChildren": [["pid": 42], bluetooth]]])
        #expect(snapshot.isComplete)
        #expect(snapshot.icons == nil)
        #expect(snapshot.drawnIDs == ["bundle:com.example.app", "system:1"], "a place that can't be read says nothing")
    }

    /// As a full menu bar was read on macOS 27.3.1: the folded icons are stacked at the button, with
    /// one right edge, and their left edges say nothing.
    @Test func foldedIconsAreInTheBarButHaveNoOrder() {
        let button = place(390, width: 18, ["AXRole": "AXButton", "AXIdentifier": "menu-bar-overflow-indicator"])
        let full = read([bar(0, [
            button, place(377, width: 30, ["pid": 42]), place(383, width: 24, ["pid": 44]),
            place(420, bluetooth), place(450, ["pid": 43]), place(900, clock),
        ])])
        #expect(full.isComplete && full.isFull)
        #expect(full.icons?.visible == ["system:1", "bundle:com.example.other"])
        #expect(Set(full.icons?.folded ?? []) == ["bundle:com.example.app", MenuBarAgentClient.iceIconID])
        #expect(full.drawnIDs == ["bundle:com.example.app", "system:1", "bundle:com.example.other"], "folded isn't hidden")
        #expect(full.items.count == 3, "the button is no item")

        let roomy = read([bar(0, [place(377, ["pid": 42]), place(420, bluetooth)])])
        #expect(!roomy.isFull && roomy.icons?.folded == [])
        // The button of another display's bar says nothing about this one.
        let other = read([bar(0, [place(377, ["pid": 42]), place(420, bluetooth)]), bar(-1000, [place(-500, button)])])
        #expect(!other.isFull && other.icons?.folded == [])
    }

    @Test func aLiveActivityIsNoIcon() {
        let pill = place(200, ["AXIdentifier": "live-activity-pill-1", "AXChildren": [["pid": 42]]])
        let snapshot = read([bar(0, [pill, place(300, ["pid": 43])])])
        #expect(snapshot.isComplete)
        #expect(snapshot.icons?.visible == ["bundle:com.example.other"])
        #expect(ICEMenuBarAgentPressInFakeTree(["AXChildren": [bar(0, [pill])]], apps, "com.example.app", [], 1) { false } == 0)
    }

    @Test func anIconOutsideTheBarIsNotPressed() {
        let off = NSMutableArray(), on = NSMutableArray()
        let hidden = place(100, y: -500, ["pid": 42, "reads": off])
        let press = { (bars: [[String: Any]]) in
            ICEMenuBarAgentPressInFakeTree(["AXChildren": bars], apps, "com.example.app", [], 1) { false }
        }
        #expect(press([bar(0, [hidden])]) == 0)
        #expect(!off.contains("press"))
        // The one that is drawn is pressed, wherever it comes.
        #expect(press([bar(0, [hidden, place(100, ["pid": 42, "reads": on])])]) == 42)
        #expect(on.contains("press") && !off.contains("press"))
    }
}
