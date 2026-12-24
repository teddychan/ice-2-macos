//
//  MissionControlCheckTests.swift
//  IceTests
//

import AppKit
import Testing
@testable import Ice_2

/// The windows macOS 27.3.1 listed on a 2560×1440 display on 24 Dec 2026, one view at a time.
struct MissionControlCheckTests {
    private typealias Window = MissionControlCheck.Window

    private let display = CGRect(x: 0, y: 0, width: 2560, height: 1440)

    private func manager(_ layer: Int, _ bounds: CGRect, isOnScreen: Bool = true) -> Window {
        Window(owner: "WindowManager", layer: layer, bounds: bounds, isOnScreen: isOnScreen)
    }

    /// Listed all the time, whatever is up.
    private var always: [Window] {
        [
            Window(owner: "Window Server", layer: 24, bounds: CGRect(x: 0, y: 0, width: 2560, height: 30), isOnScreen: true),
            Window(owner: "Dock", layer: 20, bounds: display, isOnScreen: true),
            manager(-2_147_483_624, display),
        ]
    }

    private func closes(_ windows: [Window], displays: [CGRect]? = nil) -> Bool {
        MissionControlCheck.closesIceBar(windows: always + windows, displays: displays ?? [display])
    }

    @Test func missionControlClosesTheIceBar() {
        #expect(closes([
            manager(19, display),
            manager(14, CGRect(x: 0, y: 0, width: 2560, height: 96)),
            manager(0, CGRect(x: 791, y: 523, width: 959, height: 830)),
        ]))
    }

    @Test func appExposeClosesTheIceBar() {
        #expect(closes([manager(0, CGRect(x: 1253, y: 937, width: 53, height: 32)), manager(19, display)]))
    }

    @Test func showDesktopLeavesTheIceBarOpen() {
        #expect(!closes([manager(18, display)]))
    }

    @Test func noWindowManagerWindowLeavesTheIceBarOpen() {
        #expect(!MissionControlCheck.closesIceBar(windows: Array(always.prefix(2)), displays: [display]))
    }

    @Test func anOverviewThatIsOffScreenLeavesTheIceBarOpen() {
        #expect(!closes([manager(19, display, isOnScreen: false)]))
    }

    @Test func aWindowSmallerThanTheDisplayLeavesTheIceBarOpen() {
        #expect(!closes([manager(19, CGRect(x: 0, y: 0, width: 66, height: 82))]))
        #expect(!closes([manager(19, CGRect(x: 0, y: 30, width: 2560, height: 1410))]))
    }

    @Test func anEmptyOrUnreadableListLeavesTheIceBarOpen() {
        #expect(!MissionControlCheck.closesIceBar(windows: [], displays: [display]))
        #expect(!MissionControlCheck.closesIceBar(windows: nil, displays: [display]))
    }

    @Test func aWindowCoveringOneOfTwoDisplaysClosesTheIceBar() {
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        #expect(closes([manager(19, second)], displays: [display, second]))
    }

    @Test func anythingUnknownLeavesTheIceBarOpen() {
        #expect(!closes([manager(19, display)], displays: []), "no display to compare with")
        #expect(!closes([Window(owner: nil, layer: 19, bounds: display, isOnScreen: true)]))
        #expect(!closes([Window(owner: "WindowManager", layer: nil, bounds: display, isOnScreen: true)]))
        #expect(!closes([Window(owner: "WindowManager", layer: 19, bounds: nil, isOnScreen: true)]))
        #expect(!closes([Window(owner: "WindowManager", layer: 19, bounds: display, isOnScreen: nil)]))
        #expect(!closes([Window(owner: "Another App", layer: 19, bounds: display, isOnScreen: true)]))
    }
}

/// When the window list is read: only while the Ice Bar is open.
@MainActor
struct MissionControlWatchTests {
    private final class Bar {
        var isOpen = true
        var isOverviewUp = false
        var reads = 0
        var closes = 0
    }

    private func watch(_ bar: Bar) -> MissionControlWatch {
        let watch = MissionControlWatch(interval: 0.01) {
            bar.reads += 1
            return bar.isOverviewUp
        }
        watch.start(isOpen: { bar.isOpen }, close: { bar.closes += 1 })
        return watch
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func readsAtMostFourTimesASecond() {
        #expect(MissionControlWatch.interval >= 0.25)
    }

    @Test func closesOnceAndStopsReading() async throws {
        let bar = Bar()
        let watch = watch(bar)
        await waitUntil { bar.reads >= 2 }
        #expect(bar.closes == 0)
        bar.isOverviewUp = true
        await waitUntil { bar.closes > 0 }
        #expect(bar.closes == 1)
        #expect(!watch.isRunning)
        let reads = bar.reads
        try await Task.sleep(for: .milliseconds(60))
        #expect(bar.reads == reads)
        #expect(bar.closes == 1)
    }

    @Test func aBarClosedAnyOtherWayEndsTheReads() async throws {
        let bar = Bar()
        let watch = watch(bar)
        await waitUntil { bar.reads >= 1 }
        bar.isOpen = false
        await waitUntil { !watch.isRunning }
        #expect(!watch.isRunning)
        let reads = bar.reads
        try await Task.sleep(for: .milliseconds(60))
        #expect(bar.reads == reads)
        #expect(bar.closes == 0)
    }

    @Test func closingThePanelEndsTheReadsAtOnce() {
        let (legacy, suite) = ScratchDefaults.make(label: "IceBar")
        defer { ScratchDefaults.destroy(suite) }
        let bar = Bar()
        let watch = watch(bar)
        let panel = IceBarPanel(
            model: SettingsModel(suiteName: suite, legacyDefaults: legacy), missionControl: watch, onPress: { _ in }
        )
        panel.hide()
        #expect(!watch.isRunning)
    }
}
