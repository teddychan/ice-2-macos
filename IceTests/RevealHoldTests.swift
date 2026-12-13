//
//  RevealHoldTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// An item opened from the Ice Bar stays shown while what its press opened is on screen, and
/// hides a moment after the last of it closes (#217).
struct RevealHoldTests {
    private let app: pid_t = 500
    private let helper: pid_t = 501
    private let other: pid_t = 900
    private let menuLevel = 101
    private let mainMenuLevel = 24
    private let statusLevel = 25

    private func isApp(_ pid: pid_t) -> Bool {
        pid == app || pid == helper
    }

    private func isOpen(before: Set<RevealHold.Window> = [], now: [RevealHold.Window]) -> Bool {
        RevealHold.isOpen(
            before: before, now: now, isApp: isApp, mainMenuLevel: mainMenuLevel, statusLevel: statusLevel
        )
    }

    /// Replays a run of polls, each `(time since the press in ms, whether something is open)`,
    /// and returns the first time the item hides, or nil.
    private func hidesAt(_ polls: [(Int, Bool)]) -> Int? {
        var lastOpen: Duration?
        for (ms, open) in polls {
            let elapsed = Duration.milliseconds(ms)
            if open {
                lastOpen = elapsed
            }
            if RevealHold.shouldHide(elapsed: elapsed, openNow: open, lastOpen: lastOpen) {
                return ms
            }
        }
        return nil
    }

    private func polls(from start: Int, to end: Int, open: Bool) -> [(Int, Bool)] {
        stride(from: start, to: end, by: 150).map { ($0, open) }
    }

    // MARK: What counts as open

    @Test func aMenuTheAppOpensCounts() {
        #expect(isOpen(now: [.init(number: 7, owner: app, layer: menuLevel)]))
    }

    @Test func aPopoverBelowMenuLevelCounts() {
        #expect(isOpen(now: [.init(number: 7, owner: app, layer: 0)]))
        #expect(isOpen(now: [.init(number: 7, owner: app, layer: 3)]))
    }

    @Test func aPopoverFromAHelperProcessCounts() {
        #expect(isOpen(now: [.init(number: 7, owner: helper, layer: 3)]))
    }

    @Test func aWindowOfAnotherAppDoesNotCount() {
        #expect(!isOpen(now: [.init(number: 7, owner: other, layer: menuLevel)]))
    }

    @Test func aMainWindowAlreadyOnScreenDoesNotCount() {
        let main = RevealHold.Window(number: 3, owner: app, layer: 0)
        #expect(!isOpen(before: [main], now: [main]))
        // Its menu still counts.
        #expect(isOpen(before: [main], now: [main, .init(number: 8, owner: app, layer: menuLevel)]))
    }

    @Test func theItemsOwnStatusWindowDoesNotCount() {
        #expect(!isOpen(now: [.init(number: 7, owner: app, layer: statusLevel)]))
        #expect(!isOpen(now: [.init(number: 7, owner: app, layer: mainMenuLevel)]))
        #expect(!isOpen(now: [.init(number: 7, owner: app, layer: -2_147_483_623)]))
    }

    // MARK: Which processes are the app's

    @Test func aHelperInsideTheAppBundleIsTheApps() {
        let owner = RevealHold.Process(path: "/Applications/Foo.app", bundleIdentifier: "com.foo.Foo")
        let xpc = RevealHold.Process(
            path: "/Applications/Foo.app/Contents/XPCServices/Render.xpc/Contents/MacOS/Render",
            bundleIdentifier: nil
        )
        let loginItem = RevealHold.Process(
            path: "/Applications/Foo.app/Contents/Library/LoginItems/Foo Helper.app",
            bundleIdentifier: "com.bar.unrelated"
        )
        #expect(RevealHold.isPart(xpc, of: owner))
        #expect(RevealHold.isPart(loginItem, of: owner))
    }

    @Test func theMainAppOfAHelperOwnerIsTheApps() {
        let owner = RevealHold.Process(
            path: "/Applications/Foo.app/Contents/Library/LoginItems/Foo Helper.app", bundleIdentifier: nil
        )
        let main = RevealHold.Process(path: "/Applications/Foo.app", bundleIdentifier: nil)
        #expect(RevealHold.isPart(main, of: owner))
    }

    @Test func aHelperWithTheAppsBundleIdentifierIsTheApps() {
        let owner = RevealHold.Process(path: "/Applications/Foo.app", bundleIdentifier: "com.foo.Foo")
        let helper = RevealHold.Process(
            path: "/Library/Application Support/Foo/Agent.app", bundleIdentifier: "com.foo.Foo.Agent"
        )
        #expect(RevealHold.isPart(helper, of: owner))
    }

    @Test func anotherAppIsNotTheApps() {
        let owner = RevealHold.Process(path: "/Applications/Foo.app", bundleIdentifier: "com.foo.Foo")
        #expect(!RevealHold.isPart(.init(path: "/Applications/Foo Pro.app", bundleIdentifier: "com.foo.FooPro"), of: owner))
        #expect(!RevealHold.isPart(.init(path: "/Applications/Bar.app", bundleIdentifier: "com.bar.Bar"), of: owner))
        #expect(!RevealHold.isPart(.init(path: nil, bundleIdentifier: nil), of: owner))
    }

    // MARK: When to hide

    @Test func aMenuKeepsTheItemUntilItClosesThenTheGrace() {
        let run = polls(from: 0, to: 300, open: false)
            + polls(from: 300, to: 5_000, open: true)
            + polls(from: 5_000, to: 8_000, open: false)
        // Last seen open at 4950 ms; hidden at the first poll a second or more later.
        #expect(hidesAt(run) == 6_050)
    }

    @Test func movingIntoASubmenuDoesNotHide() {
        // The menu closes and the submenu opens 300 ms later.
        let run = polls(from: 0, to: 3_000, open: true)
            + polls(from: 3_000, to: 3_300, open: false)
            + polls(from: 3_300, to: 6_000, open: true)
            + polls(from: 6_000, to: 9_000, open: false)
        #expect(hidesAt(run) == 6_900)
    }

    @Test func nothingOpensHidesAfterTwoSeconds() {
        #expect(hidesAt(polls(from: 0, to: 5_000, open: false)) == 2_100)
    }

    @Test func aMenuOpeningLateStillCounts() {
        #expect(!RevealHold.shouldHide(elapsed: .milliseconds(1_950), openNow: false, lastOpen: nil))
        #expect(!RevealHold.shouldHide(elapsed: .milliseconds(2_500), openNow: true, lastOpen: .milliseconds(2_500)))
    }

    @Test func somethingOpenNeverHidesEvenPastTheCap() {
        #expect(!RevealHold.shouldHide(elapsed: .seconds(600), openNow: true, lastOpen: .seconds(600)))
        #expect(hidesAt(polls(from: 0, to: 300_000, open: true)) == nil)
    }

    @Test func theCapHidesOnceNothingIsOpen() {
        // A window open for over two minutes closes: the cap ends the grace at once.
        #expect(RevealHold.shouldHide(elapsed: .milliseconds(130_100), openNow: false, lastOpen: .seconds(130)))
        // Before the cap the grace still applies.
        #expect(!RevealHold.shouldHide(elapsed: .milliseconds(60_100), openNow: false, lastOpen: .seconds(60)))
    }
}
