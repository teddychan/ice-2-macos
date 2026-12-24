//
//  HidingPolicyTests.swift
//  IceTests
//

import AppKit
import ApplicationServices
import CoreMediaIO
import DragonKit
import Foundation
import OSLog
import Testing
@testable import Ice_2

/// The assessment-mode assertion shows only what it allows, so the allowed set is everything
/// except the hidden items. No assertion is taken when nothing needs hiding, because assessment
/// mode has side effects (it can also hide Focus).
struct HidingPolicyTests {
    private let running: Set<String> = ["com.getdropbox.dropbox", "eu.exelban.Stats", "com.dragonapp.ice"]

    @Test func nothingHiddenTakesNoAssertion() {
        #expect(HidingPolicy.configuration(hidden: [], runningBundles: running) == nil)
    }

    @Test func aHiddenRunningAppIsLeftOutOfTheAllowedApps() throws {
        let configuration = try #require(HidingPolicy.configuration(
            hidden: ["bundle:com.getdropbox.dropbox"], runningBundles: running
        ))
        #expect(!configuration.bundles.contains("com.getdropbox.dropbox"))
        #expect(configuration.bundles.contains("eu.exelban.Stats"))
        #expect(configuration.systemItems == [0, 1, 2, 3, 4, 5, 6, 7, 8])
    }

    @Test func iceItselfIsAlwaysAllowed() throws {
        let configuration = try #require(HidingPolicy.configuration(
            hidden: ["bundle:com.getdropbox.dropbox"], runningBundles: running
        ))
        #expect(configuration.bundles.contains("com.dragonapp.ice"))
        #expect(configuration.bundles.contains("com.dragonapp.ice.debug"))
    }

    @Test func aHiddenAppThatIsNotRunningNeedsNoAssertion() {
        #expect(HidingPolicy.configuration(hidden: ["bundle:com.example.gone"], runningBundles: running) == nil)
    }

    @Test func aHiddenSystemItemIsLeftOutOfTheAllowedSystemItems() throws {
        let configuration = try #require(HidingPolicy.configuration(hidden: ["system:1"], runningBundles: running))
        #expect(configuration.systemItems == [0, 2, 3, 4, 5, 6, 7, 8])
        #expect(configuration.bundles.contains("com.getdropbox.dropbox"))
    }

    @Test func revealingAHiddenAppAllowsJustThatApp() throws {
        let configuration = try #require(HidingPolicy.configuration(
            hidden: ["bundle:com.getdropbox.dropbox", "bundle:eu.exelban.Stats"],
            runningBundles: running,
            revealing: "bundle:com.getdropbox.dropbox"
        ))
        #expect(configuration.bundles.contains("com.getdropbox.dropbox"))
        #expect(!configuration.bundles.contains("eu.exelban.Stats"))
    }

    @Test func revealingAHiddenSystemItemAllowsIt() throws {
        let configuration = try #require(HidingPolicy.configuration(
            hidden: ["system:1", "system:6"], runningBundles: running, revealing: "system:1"
        ))
        #expect(configuration.systemItems == [0, 1, 2, 3, 4, 5, 7, 8])
    }

    @Test func aCameraInUseTakesNoAssertion() {
        #expect(HidingPolicy.configuration(
            hidden: ["bundle:com.getdropbox.dropbox", "system:1"], runningBundles: running, cameraInUse: true
        ) == nil)
    }
}

/// macOS hides some apps' items whenever any assertion is active (see ``MacOSHiddenApps``).
/// Settings keeps listing such an app with a note, but only when its item was on screen without
/// an assertion and goes missing only while Ice hides, so an app with no icon gets no note.
struct MacOSHiddenAppsTests {
    private let probe = "com.example.probe"
    private let dropbox = "com.getdropbox.dropbox"
    private let stats = "eu.exelban.Stats"

    @Test func anItemSeenWithoutAnAssertionAndMissingUnderOneIsHiddenByMacOS() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [probe, dropbox, stats], concealing: false, running: [probe, dropbox, stats], hidden: [])
        apps.record(onScreen: [stats], concealing: true, running: [probe, dropbox, stats], hidden: ["bundle:\(dropbox)"])
        #expect(apps.bundles == [probe])
        #expect(apps.itemIDs == ["bundle:\(probe)"])
    }

    @Test func anAppNeverSeenWithoutAnAssertionGetsNoNote() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [stats], concealing: false, running: [stats], hidden: [])
        apps.record(onScreen: [stats], concealing: true, running: [probe, stats], hidden: ["system:1"])
        #expect(apps.bundles.isEmpty)
    }

    @Test func anAppThatQuitGetsNoNote() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [probe, stats], concealing: false, running: [probe, stats], hidden: [])
        apps.record(onScreen: [stats], concealing: true, running: [stats], hidden: ["system:1"])
        #expect(apps.bundles.isEmpty)
    }

    @Test func anItemStillOnScreenUnderAnAssertionGetsNoNote() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [probe, stats], concealing: false, running: [probe, stats], hidden: [])
        apps.record(onScreen: [probe, stats], concealing: true, running: [probe, stats], hidden: ["system:1"])
        #expect(apps.bundles.isEmpty)
    }

    @Test func aSnapshotWithoutAnAssertionClearsTheNotes() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [probe], concealing: false, running: [probe], hidden: [])
        apps.record(onScreen: [], concealing: true, running: [probe], hidden: ["system:1"])
        apps.record(onScreen: [probe], concealing: false, running: [probe], hidden: [])
        #expect(apps.bundles.isEmpty)
    }

    @Test func settingsListsAShownAppThatMacOSHides() {
        var settings = IceSettings()
        settings.order = ["bundle:\(stats)", "bundle:\(probe)"]
        settings.names = ["bundle:\(probe)": "Probe"]
        let onScreen = MenuBarItem(id: "bundle:\(stats)", name: "Stats")!

        #expect(settings.listedItems(discovered: [onScreen]).map(\.id) == ["bundle:\(stats)"])
        let listed = settings.listedItems(discovered: [onScreen], hiddenByMacOS: ["bundle:\(probe)"])
        #expect(listed.map(\.id) == ["bundle:\(stats)", "bundle:\(probe)"])
        #expect(listed.last?.name == "Probe")
    }

    @Test func aFocusIconSeenWithoutAnAssertionGetsTheControlCenterNote() {
        var apps = MacOSHiddenApps()
        apps.record(
            onScreen: [stats],
            identifiers: ["com.apple.menuextra.wifi", "com.apple.menuextra.clock", "com.apple.menuextra.focusmode"],
            concealing: false, running: [stats], hidden: []
        )
        #expect(apps.hasControlCenterIconsMacOSHides)
        // Under an assertion the icon is gone, but the note stays.
        apps.record(onScreen: [stats], concealing: true, running: [stats], hidden: ["system:1"])
        #expect(apps.hasControlCenterIconsMacOSHides)
    }

    @Test func onlyTheNineSystemItemsGetNoControlCenterNote() {
        var apps = MacOSHiddenApps()
        apps.record(
            onScreen: [stats],
            identifiers: ["com.apple.menuextra.wifi", "com.apple.menuextra.bluetooth",
                          "com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"],
            concealing: false, running: [stats], hidden: []
        )
        #expect(!apps.hasControlCenterIconsMacOSHides)
    }
}


/// The notes above only need bundles: every app runs as one fixed process, each read is
/// complete and settled, and an assertion allows every running app.
private extension MacOSHiddenApps {
    mutating func record(
        onScreen: Set<String>,
        identifiers: Set<String> = [],
        concealing: Bool,
        running: Set<String>,
        hidden: Set<String>
    ) {
        // One stable pid per bundle for the whole test run.
        let pids = Dictionary(uniqueKeysWithValues: running.union(onScreen).map { ($0, Int32(truncatingIfNeeded: $0.hashValue & 0x7FFF_FFFF)) })
        _ = record(Observation(
            onScreen: pids.filter { onScreen.contains($0.key) },
            identifiers: identifiers,
            isComplete: true,
            hiding: concealing ? .confirmed(allowed: running) : .nothing,
            runningBefore: pids.filter { running.contains($0.key) }.mapValues { Process(pid: $0) },
            runningAfter: pids.filter { running.contains($0.key) }.mapValues { Process(pid: $0) },
            hidden: hidden
        ))
    }
}

/// macOS drops an unverified app's icon under any assertion, also one created while Ice already
/// held it, so the only way to keep that icon is to hold none while the app runs. Ice learns such
/// an app only from three settled, complete reads of one process: on screen with no assertion,
/// missing under an assertion that allows it, and back once hiding paused for it (issue 572).
struct PauseForAppsMacOSHidesTests {
    private let unverified = "com.example.unverified"
    private let dropbox = "com.getdropbox.dropbox"
    private let stats = "eu.exelban.Stats"
    private let pid: Int32 = 501
    private let build = "1.0 (1) abcd"

    private var running: [String: Int32] { [unverified: pid, dropbox: 600, stats: 700] }

    private func observation(
        onScreen: [String: Int32],
        hiding: MacOSHiddenApps.Hiding,
        isComplete: Bool = true,
        runningAfter: [String: Int32]? = nil,
        hidden: Set<String> = ["bundle:com.getdropbox.dropbox"],
        learned: Set<String> = []
    ) -> MacOSHiddenApps.Observation {
        MacOSHiddenApps.Observation(
            onScreen: onScreen,
            isComplete: isComplete,
            hiding: hiding,
            runningBefore: running.mapValues(proc),
            runningAfter: (runningAfter ?? running).mapValues(proc),
            hidden: hidden,
            learned: learned,
            settled: Set(running.values.map(proc))
        )
    }

    /// The test's processes all have no launch time unless a test says otherwise.
    private func proc(_ pid: Int32) -> MacOSHiddenApps.Process {
        MacOSHiddenApps.Process(pid: pid)
    }

    private var allowed: MacOSHiddenApps.Hiding { .confirmed(allowed: [unverified, stats]) }

    /// Before, under and after for the same process.
    private func learnUnverified(_ apps: inout MacOSHiddenApps) -> MacOSHiddenApps.Verdict {
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700, dropbox: 600], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        return apps.record(observation(onScreen: [unverified: pid, stats: 700, dropbox: 600], hiding: .nothing))
    }

    @Test func theDefaultPausesHidingForAppsMacOSHides() {
        #expect(IceSettings().pausesHidingForAppsMacOSHides)
    }

    @Test func aStoredValueFromBeforeThePauseTurnsItOn() {
        let (defaults, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        // What 3.1.x saved: no pause and no learned apps.
        defaults.set(Data(#"{"launchAtLogin":false,"hidden":["system:6"],"order":["system:6"]}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.pausesHidingForAppsMacOSHides)
        #expect(loaded.appsMacOSHides.isEmpty)
        #expect(loaded.hidden == ["system:6"])
    }

    @Test func learnedAppsSurviveTheStore() {
        let (_, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified: build, stats: "2.0 (5) ef01"]
        settings.pausesHidingForAppsMacOSHides = false

        store.save(settings)

        #expect(store.load() == settings)
    }

    @Test func aRunningAppThatPausesHidingTakesNoAssertion() {
        #expect(HidingPolicy.configuration(
            hidden: ["bundle:\(dropbox)"],
            runningBundles: [dropbox, stats, unverified],
            pausingFor: [unverified]
        ) == nil)
    }

    @Test func anAppThatPausesHidingButIsNotRunningLeavesHidingOn() throws {
        let configuration = try #require(HidingPolicy.configuration(
            hidden: ["bundle:\(dropbox)"],
            runningBundles: [dropbox, stats],
            pausingFor: [unverified]
        ))
        #expect(!configuration.bundles.contains(dropbox))
    }

    @Test func beforeUnderAndAfterForOneProcessLearnsTheApp() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700, dropbox: 600], hiding: .nothing))
        let under = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(under.learn.isEmpty, "one missing row only makes a suspect")
        #expect(apps.suspects == [unverified: proc(pid)])

        let after = apps.record(observation(onScreen: [unverified: pid, stats: 700, dropbox: 600], hiding: .nothing))

        #expect(after.learn == [unverified: proc(pid)])
        #expect(apps.suspects.isEmpty)
    }

    @Test func aSuspectWhoseIconStaysAwayIsClearedNotLearned() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))

        // It turned its own icon off: the pause brought nothing back.
        let after = apps.record(observation(onScreen: [stats: 700], hiding: .nothing))

        #expect(after.learn.isEmpty)
        #expect(apps.cleared.contains(proc(pid)))
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects.isEmpty, "a cleared process is never suspected again")
    }

    /// Set to Hide while its check waits, the app can't be checked: that says nothing about it, so
    /// the next Show starts over (issue 276).
    @Test func aSuspectSetToHideBeforeItsCheckIsLearnedAtTheNextShow() {
        var apps = MacOSHiddenApps()
        let everything = [unverified: pid, stats: 700, dropbox: 600]
        _ = apps.record(observation(onScreen: everything, hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects == [unverified: proc(pid)])

        // Hide: Ice hides again, so no recheck sees the app without an assertion.
        _ = apps.record(observation(
            onScreen: [stats: 700],
            hiding: .confirmed(allowed: [stats]),
            hidden: ["bundle:\(dropbox)", "bundle:\(unverified)"]
        ))
        apps.dropSuspects()

        // Show.
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects == [unverified: proc(pid)], "so hiding pauses for it")
        let after = apps.record(observation(onScreen: everything, hiding: .nothing))
        #expect(after.learn == [unverified: proc(pid)])
    }

    /// With the pause off no check can run either, so turning it on later still learns the app.
    @Test func anAppMissingWhileThePauseIsOffIsLearnedOnceItIsOn() {
        var apps = MacOSHiddenApps()
        let everything = [unverified: pid, stats: 700, dropbox: 600]
        _ = apps.record(observation(onScreen: everything, hiding: .nothing))
        var off = observation(onScreen: [stats: 700], hiding: allowed)
        off.pausesForSuspects = false
        _ = apps.record(off)
        #expect(apps.suspects.isEmpty, "nothing to recheck")
        #expect(apps.bundles == [unverified], "its row stays listed")
        apps.dropSuspects()

        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects == [unverified: proc(pid)])
        #expect(apps.record(observation(onScreen: everything, hiding: .nothing)).learn == [unverified: proc(pid)])
    }

    @Test func incompleteOrUnsettledReadsAreNoEvidence() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        // An empty or partial read under an assertion: everything looks missing.
        _ = apps.record(observation(onScreen: [:], hiding: allowed, isComplete: false))
        #expect(apps.suspects.isEmpty)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .unsettled))
        #expect(apps.suspects.isEmpty)
        #expect(apps.bundles.isEmpty)

        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        // The after read fails: no verdict, the suspect waits for a good one.
        let failed = apps.record(observation(onScreen: [:], hiding: .nothing, isComplete: false))
        #expect(failed.learn.isEmpty)
        #expect(apps.suspects == [unverified: proc(pid)])
    }

    @Test func aRelaunchedProcessIsNotTheSameEvidence() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        // Under the assertion the app quit and came back as a new process during the read.
        var relaunched = running
        relaunched[unverified] = pid + 1
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed, runningAfter: relaunched))
        #expect(apps.suspects.isEmpty)

        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects == [unverified: proc(pid)])
        // Relaunched before the after read: the suspect is dropped, nothing is learned.
        let after = apps.record(observation(onScreen: [unverified: pid + 1, stats: 700], hiding: .nothing, runningAfter: relaunched))
        #expect(after.learn.isEmpty)
        #expect(apps.suspects.isEmpty)
    }

    @Test func anAppTheAssertionDoesNotAllowIsNoEvidence() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .confirmed(allowed: [stats])))
        #expect(apps.suspects.isEmpty)
    }

    @Test func aLearnedAppShownUnderAnAssertionIsForgotten() {
        var apps = MacOSHiddenApps()
        let verdict = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: allowed, learned: [unverified]))
        #expect(verdict.forget == [unverified])
    }

    @Test func aLearnedAppWithNoIconWhilePausedIsForgottenAfterTwoReads() {
        var apps = MacOSHiddenApps()
        let first = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, learned: [unverified]))
        #expect(first.forget.isEmpty)
        let second = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, learned: [unverified]))
        #expect(second.forget == [unverified])
    }

    @Test func forgettingAProcessStopsItBeingSuspected() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        apps.clear(proc(pid))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects.isEmpty)
    }

    @Test func onlyTheBuildThatShowedTheBugPausesHiding() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified: build]
        #expect(settings.appsThatPauseHiding(runningBuilds: [unverified: build]) == [unverified])
        #expect(settings.appsThatPauseHiding(runningBuilds: [unverified: "1.1 (2) ffff"]).isEmpty)
        #expect(settings.staleAppsMacOSHides(runningBuilds: [unverified: "1.1 (2) ffff"]) == [unverified])
        #expect(settings.staleAppsMacOSHides(runningBuilds: [unverified: build]).isEmpty)
        #expect(settings.appsThatPauseHiding(runningBuilds: [:]).isEmpty, "not running")
    }

    @Test func aSuspectPausesHidingUntilChecked() {
        let settings = IceSettings()
        #expect(settings.appsThatPauseHiding(runningBuilds: [unverified: build], suspects: [unverified]) == [unverified])
    }

    @Test func turningThePauseOffKeepsHiding() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified: build]
        settings.pausesHidingForAppsMacOSHides = false
        #expect(settings.appsThatPauseHiding(runningBuilds: [unverified: build], suspects: [unverified]).isEmpty)
    }

    @Test func anAppSetToHideNeverPausesHiding() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified: build]
        settings.hidden = ["bundle:\(unverified)"]
        #expect(settings.appsThatPauseHiding(runningBuilds: [unverified: build]).isEmpty)
    }

    @Test func learningAndForgettingUpdateTheSettings() {
        var settings = IceSettings()
        var apps = MacOSHiddenApps()
        let verdict = learnUnverified(&apps)
        settings.recordAppsMacOSHides(learned: verdict.learn.mapValues { _ in build }, forgotten: verdict.forget)
        #expect(settings.appsMacOSHides == [unverified: build])
        #expect(settings.order.contains("bundle:\(unverified)"), "so Settings can list it with Forget")

        settings.recordAppsMacOSHides(learned: [:], forgotten: [unverified])
        #expect(settings.appsMacOSHides.isEmpty)
    }
}

/// An app whose icon macOS removes, through the controller and the settings (issue 276). The Dock
/// stands in for it: a real running app, which macOS 27's rules for the icon don't touch.
@MainActor
struct MenuBarControllerAppMacOSHidesTests {
    private let bundle = "com.apple.dock"

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Bluetooth is set to Hide. The app's icon is on screen only while Ice holds no assertion.
    private func make(
        _ suite: String,
        settle: Duration = .zero,
        otherIcons: @escaping @Sendable (_ hasHidden: Bool) -> [[String: String]] = { _ in [] },
        adjust: (inout MenuBarAgentClient) -> Void = { _ in }
    ) throws -> (MenuBarController, FakeMenuBarAgent, SettingsModel, MenuBarItem) {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        var client = agent.client(settle: settle, recheck: .milliseconds(150))
        let app = try #require(client.runningApps().first { $0.bundleIdentifier == bundle })
        let clock = FakeMenuBarAgent.complete.rows
        let icon = ["bundle": bundle, "pid": String(app.processIdentifier), "name": "Unverified"]
        client.snapshot = { _ in
            let shown = agent.isShowingEverything ? [icon] : []
            return MenuBarAgentClient.Snapshot(
                rows: clock + shown + otherIcons(agent.count("activate") > 0), isComplete: true
            )
        }
        adjust(&client)
        return (
            MenuBarController(model: model, client: client), agent, model,
            try #require(MenuBarItem(id: "bundle:\(bundle)", name: "Unverified"))
        )
    }

    @Test func showBringsBackAnAppThatWasHiddenDuringItsCheck() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, item) = try make(suite)
        model.setVisibility(.hide, for: item)
        controller.start()
        defer { controller.quit() }
        await waitUntil { agent.isHiding }

        // Show, and Hide again while hiding is paused to check the app.
        model.setVisibility(.show, for: item)
        await waitUntil { model.pausedFor == [bundle] }
        #expect(model.pausedFor == [bundle])
        model.setVisibility(.hide, for: item)
        await waitUntil { agent.isHiding }
        // Past every recheck of the check that Hide cut short.
        try await Task.sleep(for: .milliseconds(150) * (MenuBarController.maxRechecks + 3))
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)

        model.setVisibility(.show, for: item)
        await waitUntil { model.settings.appsMacOSHides[bundle] != nil }

        #expect(model.settings.appsMacOSHides[bundle] != nil)
        #expect(agent.isShowingEverything, "its icon is back")
        #expect(model.isHiddenByMacOS(item))
    }

    /// After a launch, Ice reads once the first assertion has settled: the app is missing only for
    /// that long, not until the 15 s timer's read.
    @Test func anAppMissingOnceHidingStartsIsLearnedWithoutWaitingForTheTimer() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, item) = try make(suite, settle: .milliseconds(500))
        controller.start()
        defer { controller.quit() }

        await waitUntil { model.settings.appsMacOSHides[bundle] != nil }

        #expect(model.settings.appsMacOSHides[bundle] != nil)
        #expect(agent.isShowingEverything)
        #expect(model.listedItems.contains { $0.id == item.id })
    }

    /// Hide and Show again (or the pause off and on) before every recheck: each read is unsettled,
    /// and none sees the app hidden. That must not use up the check's tries.
    @Test(arguments: [true, false])
    func clickingFasterThanTheRechecksDoesNotRuleTheAppOut(hides: Bool) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, item) = try make(suite, settle: .milliseconds(400))
        model.setVisibility(.hide, for: item)
        controller.start()
        defer { controller.quit() }
        await waitUntil { agent.isHiding }
        model.setVisibility(.show, for: item)
        await waitUntil { model.pausedFor == [bundle] }
        #expect(model.pausedFor == [bundle])

        // One click per try, each well inside the settle time, and more of them than tries.
        for _ in 0..<(MenuBarController.maxRechecks + 3) {
            if hides {
                model.setVisibility(.hide, for: item)
                model.setVisibility(.show, for: item)
            } else {
                model.pausesHidingForAppsMacOSHides = false
                model.pausesHidingForAppsMacOSHides = true
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        await waitUntil { model.settings.appsMacOSHides[bundle] != nil }
        #expect(model.settings.appsMacOSHides[bundle] != nil)
        #expect(agent.isShowingEverything, "its icon is back")
    }

    /// The order most people meet: Ice hides, then the app starts, so macOS never shows its icon
    /// until the newcomer check looks without hiding. `refresh()` stands in for the 15 s timer.
    @Test(arguments: [true, false])
    func anAppStartedWhileHidingIsLearnedAfterHideAndShow(isSeenFirst: Bool) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let started = OSAllocatedUnfairLock(initialState: false)
        let app = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first)
        let newcomer = MenuBarAgentClient.BackgroundApp(
            bundle: bundle, process: .init(pid: app.processIdentifier, launched: app.launchDate)
        )
        let (controller, agent, model, item) = try make(suite, adjust: { [bundle] client in
            let icons = client.snapshot
            let running = client.runningApps
            client.snapshot = { deadline in
                var snapshot = icons(deadline)
                if !started.withLock({ $0 }) {
                    snapshot.rows.removeAll { $0["bundle"] == bundle }
                }
                return snapshot
            }
            client.runningApps = {
                running().filter { $0.bundleIdentifier != bundle || started.withLock { $0 } }
            }
            client.appsWithoutDockIcon = { started.withLock { $0 } ? [newcomer] : [] }
        })
        controller.start()
        defer { controller.quit() }
        await waitUntil { agent.isHiding }
        // Past the reads after a launch.
        try await Task.sleep(for: .milliseconds(600))
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)

        started.withLock { $0 = true }
        controller.synchronize()
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        if isSeenFirst {
            await controller.refresh()
            await waitUntil { model.settings.order.contains(item.id) && agent.isHiding }
            #expect(model.settings.order.contains(item.id))
        }
        model.setVisibility(.hide, for: item)
        await waitUntil { agent.isHiding }
        model.setVisibility(.show, for: item)
        await waitUntil { model.settings.appsMacOSHides[bundle] != nil }

        #expect(model.settings.appsMacOSHides[bundle] != nil)
        #expect(agent.isShowingEverything, "its icon is back")
    }

    /// Two apps under check at once: hiding one must not end the check of the other, or hiding
    /// would stay paused for it with nothing left to end the pause.
    @Test func hidingOneSuspectLeavesTheCheckOfTheOtherRunning() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let other = "com.apple.finder"
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: other).first)
        let icon = ["bundle": other, "pid": String(finder.processIdentifier), "name": "Other"]
        let (controller, agent, model, item) = try make(suite, settle: .milliseconds(400), otherIcons: { hasHidden in
            // Its icon goes for good once Ice hides: the check finds nothing to bring back.
            hasHidden ? [] : [icon]
        })
        controller.start()
        defer { controller.quit() }
        await waitUntil { model.pausedFor == [bundle, other] }
        #expect(model.pausedFor == [bundle, other])

        model.setVisibility(.hide, for: item)
        await waitUntil { model.pausedFor.isEmpty && agent.isHiding }

        #expect(model.pausedFor.isEmpty)
        #expect(agent.isHiding, "the hidden items hide again")
        #expect(model.settings.appsMacOSHides[other] == nil)
    }

    /// With the pause off nothing is learned, but the row still says why the icon is missing.
    @Test func theRowGivesTheCauseWhileThePauseIsOff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, item) = try make(suite)
        model.pausesHidingForAppsMacOSHides = false
        controller.start()
        defer { controller.quit() }

        await waitUntil { model.hiddenByMacOS == [item.id] && agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)
        #expect(model.settings.appsMacOSHides.isEmpty)
        #expect(model.isHiddenByMacOS(item))

        // On again: the note waits until the pause acts on the app.
        model.pausesHidingForAppsMacOSHides = true
        #expect(!model.isHiddenByMacOS(item))
        model.setVisibility(.hide, for: item)
        model.setVisibility(.show, for: item)
        await waitUntil { model.settings.appsMacOSHides[bundle] != nil }
        #expect(model.isHiddenByMacOS(item))
    }

    /// With the pause on, the row's note and Forget come from the saved list, so the two never disagree.
    @Test func theRowGivesTheCauseOnlyOnceTheAppIsRemembered() throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let (_, _, model, item) = try make(suite)

        model.update(discovered: [], hiddenByMacOS: [item.id])
        #expect(model.listedItems.contains { $0.id == item.id }, "the row stays, so it can be set")
        #expect(!model.isHiddenByMacOS(item))

        model.recordAppsMacOSHides(learned: [bundle: "1.0"], forgotten: [])
        #expect(model.isHiddenByMacOS(item))
        #expect(model.isAppMacOSHides(item))
    }
}

/// Ice holds at most two assertions, the older one only until macOS answers for the newer, and
/// lets go of both when nothing is to be hidden. One it lost track of would hide items for good.
@MainActor
struct MenuBarControllerAssertionTests {
    /// Assertions numbered in the order taken, whose answers the test gives when and how it likes.
    private final class LateAgent: @unchecked Sendable {
        private final class Assertion {
            let number: Int
            init(_ number: Int) { self.number = number }
        }

        private struct State {
            var held: Set<Int> = []
            var taken = 0
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        /// The answers not given yet, those of assertions replaced long ago included.
        var answers: [(Error?) -> Void] = []

        var held: Set<Int> { state.withLock { $0.held } }
        var newest: Int { state.withLock { $0.taken } }

        func attach(to client: inout MenuBarAgentClient) {
            client.activate = { [self] _, _, answer in
                answers.append(answer)
                return Assertion(state.withLock {
                    $0.taken += 1
                    $0.held.insert($0.taken)
                    return $0.taken
                })
            }
            client.invalidate = { [self] assertion in
                if let assertion = assertion as? Assertion {
                    state.withLock { _ = $0.held.remove(assertion.number) }
                }
            }
        }
    }

    /// SplitMix64: the same steps for the same seed, on every run.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Lets the answers' tasks run.
    private func settle() async {
        for _ in 0..<12 {
            await Task.yield()
        }
    }

    /// Hide, Show, the pause, Forget, an app quitting and coming back, reads that fail, sleep and
    /// wake, in a random order, while macOS answers late, out of order or with an error.
    @Test(arguments: 1...40 as ClosedRange<UInt64>)
    func theOlderAssertionIsAlwaysLetGo(seed: UInt64) async throws {
        var random = SeededGenerator(state: seed)
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let dock = "com.apple.dock", finder = "com.apple.finder"
        let items = try ["system:0", "system:1", "bundle:\(dock)", "bundle:\(finder)"].map {
            try #require(MenuBarItem(id: $0, name: "Item"))
        }
        model.setHidden(true, for: items[1])

        let agent = LateAgent()
        let failsReads = OSAllocatedUnfairLock(initialState: false)
        let finderRuns = OSAllocatedUnfairLock(initialState: true)
        var client = FakeMenuBarAgent([FakeMenuBarAgent.complete]).client(recheck: .milliseconds(2), backoff: .milliseconds(1))
        let apps = client.runningApps().filter { [dock, finder].contains($0.bundleIdentifier) }
        let dockApp = try #require(apps.first { $0.bundleIdentifier == dock })
        try #require(apps.contains { $0.bundleIdentifier == finder })
        client.runningApps = { apps.filter { $0.bundleIdentifier == dock || finderRuns.withLock { $0 } } }
        client.readRetryDelay = .milliseconds(1)
        agent.attach(to: &client)
        let icon = ["bundle": dock, "pid": String(dockApp.processIdentifier), "name": "Dock"]
        client.snapshot = { _ in
            guard !failsReads.withLock({ $0 }) else {
                return FakeMenuBarAgent.incomplete
            }
            let rows = FakeMenuBarAgent.complete.rows + (agent.held.isEmpty ? [icon] : [])
            return MenuBarAgentClient.Snapshot(rows: rows, isComplete: true)
        }
        let controller = MenuBarController(model: model, client: client)
        controller.start()
        defer { controller.quit() }

        for step in 0..<80 {
            switch Int.random(in: 0..<14, using: &random) {
            case 0, 1:
                model.setVisibility(.hide, for: items[Int.random(in: 0..<items.count, using: &random)])
            case 2, 3:
                model.setVisibility(.show, for: items[Int.random(in: 0..<items.count, using: &random)])
            case 4:
                model.pausesHidingForAppsMacOSHides.toggle()
            case 5:
                controller.forget(items[2])
            case 6:
                finderRuns.withLock { $0.toggle() }
                controller.synchronize()
            case 7:
                await controller.refresh()
            case 8:
                failsReads.withLock { $0 = true }
                await controller.refresh()
                failsReads.withLock { $0 = false }
            case 9:
                controller.sleep()
                #expect(agent.held.isEmpty, "asleep, at step \(step)")
                controller.wake()
            case 10, 11, 12:
                if !agent.answers.isEmpty {
                    let answer = agent.answers.remove(at: Int.random(in: 0..<agent.answers.count, using: &random))
                    answer(Int.random(in: 0..<6, using: &random) == 0 ? CocoaError(.featureUnsupported) : nil)
                }
            default:
                try await Task.sleep(for: .milliseconds(3))
            }
            let held = agent.held
            #expect(held.count <= 2, "at step \(step)")
            #expect(held.count < 2 || held.contains(agent.newest), "at step \(step)")
            if Bool.random(using: &random) {
                await settle()
            }
        }

        // Every answer comes in the end, in any order. One may lead to another assertion.
        for _ in 0..<200 where !agent.answers.isEmpty {
            agent.answers.remove(at: Int.random(in: 0..<agent.answers.count, using: &random))(nil)
            await settle()
        }
        #expect(agent.held.isSubset(of: [agent.newest]), "the newest at most")

        for item in items {
            model.setVisibility(.show, for: item)
        }
        #expect(agent.held.isEmpty, "Show All")
        model.setVisibility(.hide, for: items[1])
        controller.quit()
        #expect(agent.held.isEmpty, "quit")
        agent.answers.forEach { $0(nil) }
        await settle()
        #expect(agent.held.isEmpty, "a late answer takes nothing back")
    }

    /// macOS never answers for the replacement: both go after 5 seconds, and everything shows.
    @Test func anAssertionMacOSNeverAnswersForIsGivenUpWithTheOlderOne() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        let agent = LateAgent()
        var client = FakeMenuBarAgent([FakeMenuBarAgent.complete]).client()
        agent.attach(to: &client)
        let controller = MenuBarController(model: model, client: client)
        defer { controller.quit() }
        await controller.refresh()
        try #require(agent.answers.count == 1)
        agent.answers.removeFirst()(nil)
        await settle()

        model.setHidden(true, for: try #require(MenuBarItem(id: "system:0", name: "")))
        controller.synchronize()
        #expect(agent.held == [1, 2], "the older one hides until the newer one does")

        let deadline = ContinuousClock.now + .seconds(15)
        while !agent.held.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(agent.held.isEmpty)
        #expect(controller.errorMessage != nil)
        agent.answers.forEach { $0(nil) }
        await settle()
        #expect(agent.held.isEmpty, "a late answer takes nothing back")
    }
}

/// Process identity and the baseline gate (issue 572, second review).
struct MacOSHiddenAppsLifecycleTests {
    private let unverified = "com.example.unverified"
    private let stats = "eu.exelban.Stats"

    private func observation(
        onScreen: [String: Int32],
        hiding: MacOSHiddenApps.Hiding,
        running: [String: MacOSHiddenApps.Process],
        isComplete: Bool = true
    ) -> MacOSHiddenApps.Observation {
        MacOSHiddenApps.Observation(
            onScreen: onScreen, isComplete: isComplete, hiding: hiding,
            runningBefore: running, runningAfter: running, hidden: ["system:1"]
        )
    }

    @Test func aReusedPIDDoesNotInheritAnExclusion() {
        let first = MacOSHiddenApps.Process(pid: 501, launched: Date(timeIntervalSince1970: 100))
        let reused = MacOSHiddenApps.Process(pid: 501, launched: Date(timeIntervalSince1970: 900))
        let allowed = MacOSHiddenApps.Hiding.confirmed(allowed: [unverified, stats])
        var apps = MacOSHiddenApps()
        apps.clear(first)
        _ = apps.record(observation(onScreen: [unverified: 501], hiding: .nothing, running: [unverified: first]))
        _ = apps.record(observation(onScreen: [:], hiding: allowed, running: [unverified: first]))
        #expect(apps.suspects.isEmpty, "the forgotten process stays excluded")

        // The app quits, and a new process gets the same pid: the exclusion went with the old one.
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed, running: [stats: .init(pid: 700)]))
        #expect(apps.cleared.isEmpty, "pruned when the process exits")
        _ = apps.record(observation(onScreen: [unverified: 501], hiding: .nothing, running: [unverified: reused]))
        _ = apps.record(observation(onScreen: [:], hiding: allowed, running: [unverified: reused]))
        #expect(apps.suspects == [unverified: reused])
    }

    @Test func onlyACompleteSettledReadWithoutAnAssertionIsABaseline() {
        let running: [String: MacOSHiddenApps.Process] = [stats: .init(pid: 700)]
        var apps = MacOSHiddenApps()
        #expect(!apps.hasBaseline)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .unsettled, running: running))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: running, isComplete: false))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .confirmed(allowed: [stats]), running: running))
        #expect(!apps.hasBaseline)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: running))
        #expect(apps.hasBaseline)
        apps.requireBaseline()
        #expect(!apps.hasBaseline)
    }

    @Test func droppedSuspectsAreClearedSoTheirPauseEnds() {
        let process = MacOSHiddenApps.Process(pid: 501)
        let running = [unverified: process]
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: 501], hiding: .nothing, running: running))
        _ = apps.record(observation(onScreen: [:], hiding: .confirmed(allowed: [unverified]), running: running))
        #expect(apps.suspects == [unverified: process])
        apps.dropSuspects()
        #expect(apps.suspects.isEmpty)
        #expect(apps.cleared == [process])
    }

    @Test @MainActor func settingsListsARememberedAppThatIsNotOnScreenWithItsForget() throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.recordAppsMacOSHides(learned: [unverified: "1.0"], forgotten: [])

        let row = try #require(model.listedItems.first { $0.id == "bundle:\(unverified)" })
        #expect(model.isAppMacOSHides(row))
        #expect(model.isHiddenByMacOS(row))

        model.forgetAppMacOSHides(unverified)
        #expect(!model.listedItems.contains { $0.id == "bundle:\(unverified)" })
    }
}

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

    @Test func aWholeReadCarriesTheGroupsFrame() {
        let frame = NSValue(rect: CGRect(x: 10, y: 0, width: 30, height: 30))
        let group: [String: Any] = ["AXFrame": frame, "AXChildren": [app, clock]]
        let rows = walk([window([group])]).rows
        #expect(rows.contains { $0["bundle"] == "com.example.app" && $0["frame"] == "10.00,0.00,30.00,30.00" })
        #expect(rows.contains { $0["identifier"] == "com.apple.menuextra.clock" && $0["frame"] == "10.00,0.00,30.00,30.00" })
    }

    @Test func severalIconsOfOneAppSpanTheirFrames() {
        let first: [String: Any] = [
            "AXFrame": NSValue(rect: CGRect(x: 10, y: 0, width: 20, height: 24)),
            "AXChildren": [app],
        ]
        let second: [String: Any] = [
            "AXFrame": NSValue(rect: CGRect(x: 80, y: 0, width: 20, height: 24)),
            "AXChildren": [app],
        ]
        let rows = walk([window([first, second])]).rows
        #expect(rows.contains {
            $0["bundle"] == "com.example.app"
                && $0["frame"] == "10.00,0.00,90.00,24.00"
                && $0["count"] == "2"
        })
    }

    @Test func ownStatusItemsKeepTheirIdentifiersAndFrames() {

        let ownPid = ProcessInfo.processInfo.processIdentifier
        let ownApps: [NSNumber: [AnyHashable: Any]] = [
            NSNumber(value: ownPid): ["bundle": "com.dragonapp.ice", "name": "Ice 2"],
        ]
        let icon: [String: Any] = ["pid": ownPid, "AXIdentifier": "IceIcon-com.dragonapp.ice"]
        let spacer: [String: Any] = ["pid": ownPid, "AXIdentifier": "Ice.Spacer.ABC"]
        let iconGroup: [String: Any] = [
            "AXFrame": NSValue(rect: CGRect(x: 10, y: 0, width: 20, height: 24)),
            "AXChildren": [icon],
        ]
        let spacerGroup: [String: Any] = [
            "AXFrame": NSValue(rect: CGRect(x: 40, y: 0, width: 24, height: 24)),
            "AXChildren": [spacer],
        ]
        var complete: ObjCBool = false
        let rows = ICEMenuBarAgentSnapshotOfFakeTree(
            ["AXChildren": [window([iconGroup, spacerGroup])]],
            ownApps, 1, &complete, nil, nil
        )
        #expect(complete.boolValue)
        #expect(rows.count == 2)
        #expect(rows.contains { $0["identifier"] == "IceIcon-com.dragonapp.ice" && $0["frame"] == "10.00,0.00,20.00,24.00" })
        #expect(rows.contains { $0["identifier"] == "Ice.Spacer.ABC" && $0["frame"] == "40.00,0.00,24.00,24.00" })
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

/// Stands in for MenuBarAgent: hands out the queued snapshots (the last one repeats) and
/// records reads, activations and invalidations.
private final class FakeMenuBarAgent: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [MenuBarAgentClient.Snapshot]
    private(set) var events: [String] = []
    var completions: [(Error?) -> Void] = []
    /// While set, each activation confirms at once, as MenuBarAgent does; while clear, its
    /// completion waits in `completions` for the test. Every app that launches or quits on the
    /// Mac changes the allowed bundles and so takes a new activation, which a test can't count
    /// on confirming by hand.
    var confirmsActivations = false
    /// Assertions taken and not yet invalidated.
    private var held: Set<ObjectIdentifier> = []

    /// Exactly one assertion held: hiding, with no replacement pending.
    var isHiding: Bool {
        lock.withLock { held.count == 1 }
    }

    /// Whether an invalidation ever left no assertion held, which shows every hidden item.
    private(set) var wasEverReleased = false

    /// No assertion held: nothing hidden.
    var isShowingEverything: Bool {
        lock.withLock { held.isEmpty }
    }

    /// Answers reads instead of the queue, when set.
    var answer: (() -> MenuBarAgentClient.Snapshot)?

    /// The cameras, idle unless a test says otherwise.
    let camera = FakeCamera()

    init(_ snapshots: [MenuBarAgentClient.Snapshot]) {
        queue = snapshots
    }

    func setSnapshots(_ snapshots: [MenuBarAgentClient.Snapshot]) {
        lock.withLock { queue = snapshots }
    }

    func count(_ event: String) -> Int {
        lock.withLock { events.filter { $0 == event }.count }
    }

    private func log(_ event: String) {
        lock.withLock { events.append(event) }
    }

    /// While held, a read logs itself and then waits for ``releaseReads()``, so a test acts while
    /// one is surely in flight. A fixed delay let a slow runner wake the test after the read.
    private let gate = NSCondition()
    private var readsHeld = false
    private var readsBeforeHold = 0
    private var readsWaiting = 0

    var hasReadsWaiting: Bool {
        gate.withLock { readsWaiting > 0 }
    }

    /// `after` lets that many reads through first.
    func holdReads(after count: Int = 0) {
        gate.withLock {
            readsHeld = true
            readsBeforeHold = count
        }
    }

    func releaseReads() {
        gate.withLock {
            readsHeld = false
            gate.broadcast()
        }
    }

    private func next() -> MenuBarAgentClient.Snapshot {
        let snapshot = lock.withLock {
            events.append("read")
            return answer?() ?? (queue.count > 1 ? queue.removeFirst() : queue[0])
        }
        gate.withLock {
            if readsHeld, readsBeforeHold > 0 {
                readsBeforeHold -= 1
                return
            }
            readsWaiting += 1
            while readsHeld {
                gate.wait()
            }
            readsWaiting -= 1
        }
        return snapshot
    }

    func client(
        settle: Duration = .zero,
        recheck: Duration = .milliseconds(20),
        backoff: Duration = .seconds(15),
        appsWithoutDockIcon: [MenuBarAgentClient.BackgroundApp] = []
    ) -> MenuBarAgentClient {
        var client = MenuBarAgentClient(
            isAvailable: { true },
            isTrusted: { true },
            snapshot: { [self] _ in next() },
            activate: { [self] _, _, completion in
                log("activate")
                let assertion = NSObject()
                lock.withLock { _ = held.insert(ObjectIdentifier(assertion)) }
                if confirmsActivations {
                    completion(nil)
                } else {
                    completions.append(completion)
                }
                return assertion
            },
            invalidate: { [self] assertion in
                if let assertion {
                    lock.withLock {
                        held.remove(ObjectIdentifier(assertion))
                        wasEverReleased = wasEverReleased || held.isEmpty
                    }
                    log("invalidate")
                }
            }
        )
        client.settleTime = settle
        client.recheckDelay = recheck
        client.failureBackoff = backoff
        client.readRetryDelay = .milliseconds(20)
        // Long, so that a slow runner never ends a read a test holds.
        client.readWindow = .seconds(30)
        client.installsEventTap = false
        client.camera = camera.hardware
        // The test Mac's own apps never take part, and one that starts or quits during a test must
        // not make the controller replace its assertion.
        client.appsWithoutDockIcon = { appsWithoutDockIcon }
        let runningApps = NSWorkspace.shared.runningApplications
        client.runningApps = { runningApps }
        return client
    }

    static let complete = MenuBarAgentClient.Snapshot(
        rows: [["identifier": "com.apple.menuextra.clock", "name": "Clock"]], isComplete: true
    )
    static let withBluetooth = MenuBarAgentClient.Snapshot(
        rows: [
            ["identifier": "com.apple.menuextra.clock", "name": "Clock"],
            ["identifier": "com.apple.menuextra.bluetooth", "name": "Bluetooth"],
        ],
        isComplete: true
    )
    static let incomplete = MenuBarAgentClient.Snapshot(rows: [], isComplete: false, reason: "test")
    /// Incomplete for a reason another read may not meet (a timeout, say).
    static let transient = MenuBarAgentClient.Snapshot(
        rows: [], isComplete: false, reason: "test", mayBeTransient: true
    )
}

/// The controller's hiding lifecycle around reads, with MenuBarAgent faked: it never hides
/// before a baseline, a failed read releases the assertion and keeps the last discovery, and
/// rechecks are bounded and stop at sleep.
@MainActor
struct MenuBarControllerLifecycleTests {
    private func makeModel(_ suite: String) throws -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        return model
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func hidingWaitsForACompleteSettledReadAtStartup() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client(settle: .milliseconds(60)))

        // An app launch synchronizes before any read: nothing may hide yet.
        controller.synchronize()
        #expect(agent.count("activate") == 0)
        // The first read comes too soon after launch to count.
        await controller.refresh()
        #expect(agent.count("activate") == 0)

        await waitUntil { agent.count("activate") > 0 }
        #expect(agent.count("activate") == 1)
        #expect(agent.events.first == "read")
        #expect(agent.count("read") >= 2, "a settled read came before hiding")
        controller.quit()
    }

    @Test func settingAnItemToShowKeepsItsRowAndReadsOnceHidingSettles() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = try makeModel(suite)
        let clock = try #require(MenuBarItem(id: "system:1", name: ""))
        let other = try #require(MenuBarItem(id: "bundle:com.example.other", name: "Other"))
        model.update(discovered: [other, clock])
        model.setHidden(true, for: other)
        model.setHidden(true, for: clock)
        let before = model.listedItems.map(\.id)
        #expect(before.contains(clock.id))

        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: model, client: agent.client())
        controller.start()
        await waitUntil { agent.count("read") >= 1 }
        let reads = agent.count("read")

        model.setHidden(false, for: clock)
        #expect(model.listedItems.map(\.id) == before, "the row stays at once, in place")
        #expect(model.hasPendingShown)

        await waitUntil { !model.hasPendingShown }
        #expect(agent.count("read") > reads, "hiding settling led to a read, not the 15 s timer")

        model.setHidden(true, for: clock)
        model.setHidden(false, for: clock)
        model.setHidden(true, for: clock)
        #expect(!model.hasPendingShown)
        #expect(model.listedItems.map(\.id).filter { $0 == clock.id }.count == 1)
        controller.quit()
    }

    @Test func aReadWhileTheReplacementAssertionIsPendingDoesNotDropTheShownRow() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [battery, bluetooth])
        model.setHidden(true, for: battery)
        model.setHidden(true, for: bluetooth)
        let before = model.listedItems.map(\.id)
        #expect(before == [battery.id, bluetooth.id])

        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: model, client: agent.client(settle: .milliseconds(60)))
        controller.start()
        await waitUntil { agent.isHiding && controller.isHidingSettled }  // confirmed, and settled
        #expect(agent.isHiding && controller.isHidingSettled)

        // Show: the replacement assertion is pending (its completion has not run), and the
        // old one still hides Bluetooth, so a read now omits it.
        agent.confirmsActivations = false
        let activations = agent.count("activate")
        model.setHidden(false, for: bluetooth)
        #expect(agent.count("activate") == activations + 1, "one Show takes one replacement")
        await controller.refresh()
        #expect(model.hasPendingShown, "a read under a pending replacement settles nothing")
        #expect(model.listedItems.map(\.id) == before)

        // The replacement takes effect; once settled, a read shows the item.
        agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        agent.confirmsActivations = true
        agent.completions.last?(nil)
        await waitUntil { !model.hasPendingShown }
        #expect(model.discovered.contains { $0.id == bluetooth.id })
        #expect(model.listedItems.map(\.id) == before)
        controller.quit()
    }

    @Test func aReadInFlightPastTheRetryWindowDoesNotUseUpTheFollowUp() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [battery, bluetooth])
        model.setHidden(true, for: battery)
        model.setHidden(true, for: bluetooth)
        let before = model.listedItems.map(\.id)

        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: model, client: agent.client(settle: .milliseconds(60)))
        controller.start()
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)

        // An ordinary read starts, and stays in flight far longer than four 50 ms tries.
        let readsBefore = agent.count("read")
        agent.holdReads()
        defer { agent.releaseReads() }
        let slow = Task {
            // The controller's own read may still be under way, which makes a refresh do nothing.
            while agent.count("read") == readsBefore, !Task.isCancelled {
                await controller.refresh()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        defer { slow.cancel() }
        await waitUntil { agent.count("read") > readsBefore }
        #expect(agent.count("read") > readsBefore, "the slow read has taken its snapshot")

        model.setHidden(false, for: bluetooth)
        agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        #expect(model.listedItems.map(\.id) == before)

        // Past the four tries the old follow-up spent as no-ops, the read is still in flight.
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.hasPendingShown)
        agent.releaseReads()

        await waitUntil { !model.hasPendingShown }
        #expect(!model.hasPendingShown, "the follow-up waited for the reader instead of spending its tries")
        #expect(model.discovered.contains { $0.id == bluetooth.id })
        #expect(model.listedItems.map(\.id) == before)
        await slow.value
        controller.quit()
    }

    @Test(arguments: [ItemVisibility.hide, .invisible])
    func showingAConcealedItemKeepsItsRowAndReadsOnceHidingSettles(from concealed: ItemVisibility) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = try makeModel(suite)
        let clock = try #require(MenuBarItem(id: "system:1", name: ""))
        let other = try #require(MenuBarItem(id: "bundle:com.example.other", name: "Other"))
        model.update(discovered: [other, clock])
        model.setVisibility(.hide, for: other)
        model.setVisibility(concealed, for: clock)
        let before = model.listedItems.map(\.id)

        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: model, client: agent.client())
        controller.start()
        await waitUntil { agent.count("read") >= 1 }
        let reads = agent.count("read")

        model.setVisibility(.show, for: clock)
        #expect(model.listedItems.map(\.id) == before, "the row stays at once, in place")
        #expect(model.hasPendingShown)

        await waitUntil { !model.hasPendingShown }
        #expect(agent.count("read") > reads, "hiding settling led to a read, not the 15 s timer")

        // Concealing it again, either way, settles the pending Show.
        model.setVisibility(.invisible, for: clock)
        model.setVisibility(.show, for: clock)
        model.setVisibility(.hide, for: clock)
        #expect(!model.hasPendingShown)
        model.setVisibility(.show, for: clock)
        model.setVisibility(.invisible, for: clock)
        #expect(!model.hasPendingShown)
        #expect(model.listedItems.map(\.id).filter { $0 == clock.id }.count == 1)
        controller.quit()
    }

    @Test(arguments: [ItemVisibility.hide, .invisible])
    func aStaleReadDoesNotDropAnItemShownFromAConcealedState(from concealed: ItemVisibility) throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let wifi = try #require(MenuBarItem(id: "system:6", name: ""))
        model.update(discovered: [battery, bluetooth, wifi])
        model.setVisibility(concealed, for: bluetooth)
        model.update(discovered: [battery, wifi])
        let before = model.listedItems.map(\.id)
        #expect(before == [battery.id, bluetooth.id, wifi.id])

        let staleMark = model.showMark
        model.setVisibility(.show, for: bluetooth)
        #expect(model.visibility(of: bluetooth) == .show)
        model.update(discovered: [battery, wifi], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == before, "a read from before the Show keeps the row in place")
        #expect(model.hasPendingShown)

        // Concealed again before any read confirms it: nothing waits, and the row stays.
        model.setVisibility(concealed, for: bluetooth)
        #expect(!model.hasPendingShown)
        model.update(discovered: [battery, wifi], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == before)

        // Shown once more, a read that began after the Show settles it.
        model.setVisibility(.show, for: bluetooth)
        model.update(discovered: [battery, bluetooth, wifi], readMark: model.showMark)
        #expect(!model.hasPendingShown)
        #expect(model.listedItems.map(\.id) == before)
    }

    @Test func switchingBetweenHideAndInvisibleLeavesHidingAlone() throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [battery, bluetooth])
        model.setVisibility(.hide, for: battery)
        model.setVisibility(.hide, for: bluetooth)
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.setVisibility(.invisible, for: bluetooth)
        #expect(changes == 0, "the menu bar hides the same items")
        #expect(model.hiddenItems.map(\.id) == [battery.id], "the Ice Bar leaves the invisible item out")
        #expect(!model.hasPendingShown)

        model.setVisibility(.hide, for: bluetooth)
        #expect(changes == 0)
        #expect(model.hiddenItems.map(\.id) == [battery.id, bluetooth.id])

        model.setVisibility(.invisible, for: bluetooth)
        model.setVisibility(.show, for: bluetooth)
        #expect(changes == 1)
        #expect(model.hiddenItems.map(\.id) == [battery.id])
        #expect(model.hasPendingShown)
    }

    @Test func aReadThatBeganBeforeTheShowDoesNotSettleIt() async throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let item = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [item])
        model.setHidden(true, for: item)
        model.update(discovered: [])

        let staleMark = model.showMark
        model.setHidden(false, for: item)
        model.update(discovered: [], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == [item.id])

        model.update(discovered: [], readMark: model.showMark)
        #expect(model.listedItems.isEmpty)
    }

    @Test func aFailedReadReleasesTheAssertionKeepsDiscoveryAndRetries() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = try makeModel(suite)
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: model, client: agent.client())
        await controller.refresh()
        #expect(agent.count("activate") == 1)
        agent.completions.last?(nil)
        try await Task.sleep(for: .milliseconds(50))  // the completion confirms on the main actor
        let discovered = model.discovered

        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()

        #expect(agent.count("invalidate") >= 1, "fail open: the failed read released the assertion")
        #expect(model.discovered == discovered, "the last good discovery stays")
        await waitUntil { agent.count("activate") == 2 }
        #expect(agent.count("activate") == 2, "a complete read later hides again")
        controller.quit()
    }

    @Test func anIncompleteRecheckIsRetriedNotLost() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())

        await controller.refresh()

        await waitUntil { agent.count("activate") > 0 }
        #expect(agent.count("activate") == 1)
        #expect(agent.count("read") == 3)
        controller.quit()
    }

    @Test func rechecksAreBoundedAndStopAtSleep() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.incomplete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client(recheck: .milliseconds(5)))

        await controller.refresh()
        // Suites run in parallel, so wait for the burst rather than a fixed time.
        await waitUntil { agent.count("read") >= 1 + MenuBarController.maxRechecks }
        try await Task.sleep(for: .milliseconds(200))
        #expect(agent.count("read") == 1 + MenuBarController.maxRechecks)
        #expect(agent.count("activate") == 0, "never hides from failed reads")

        await controller.refresh()
        controller.sleep()
        let reads = agent.count("read")
        try await Task.sleep(for: .milliseconds(200))
        #expect(agent.count("read") == reads, "no read while asleep")
        controller.synchronize()
        #expect(agent.count("activate") == 0, "and nothing hides while asleep")
    }
}

/// Round 4: wake, a quit during a read, repeated failures while hiding, and a screen that fails
/// every read (locked), with MenuBarAgent faked.
@MainActor
struct MenuBarControllerStopAndBackoffTests {
    private func makeModel(_ suite: String) throws -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        return model
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Hides once and lets the fake confirm it.
    private func hide(_ controller: MenuBarController, _ agent: FakeMenuBarAgent) async throws {
        let before = agent.count("activate")
        await controller.refresh()
        await waitUntil { agent.count("activate") > before }
        agent.completions.last?(nil)
        try await Task.sleep(for: .milliseconds(30))  // the completion confirms on the main actor
    }

    @Test func wakeWaitsForANewBaselineBeforeHiding() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())
        try await hide(controller, agent)
        #expect(agent.count("activate") == 1)

        controller.sleep()
        #expect(agent.count("invalidate") >= 1)
        controller.synchronize()
        await controller.refresh()
        #expect(agent.count("activate") == 1, "nothing hides or reads while asleep")
        let readsBeforeWake = agent.count("read")

        controller.wake()
        await waitUntil { agent.count("activate") == 2 }
        #expect(agent.count("activate") == 2)
        #expect(agent.count("read") > readsBeforeWake, "a new read came before hiding again")
        controller.quit()
    }

    @Test func quitDuringAReadIsFinal() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())

        agent.holdReads()
        let inFlight = Task { await controller.refresh() }
        await waitUntil { agent.count("read") == 1 }
        controller.quit()
        agent.releaseReads()
        await inFlight.value

        #expect(agent.count("activate") == 0, "the read that finished after quit doesn't hide")
        controller.synchronize()
        controller.wake()
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(100))
        #expect(agent.count("read") == 1, "nothing reads after quit")
        #expect(agent.count("activate") == 0, "nothing hides after quit")
    }

    @Test func aOneOffFailureRecoversButRepeatedFailuresBackOff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(
            model: try makeModel(suite),
            client: agent.client(recheck: .milliseconds(5), backoff: .seconds(30))
        )
        try await hide(controller, agent)

        // One failure while hiding: released, then hidden again by the recheck.
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        await waitUntil { agent.count("activate") == 2 }
        #expect(agent.count("activate") == 2, "a one-off failure recovers on its own")
        agent.completions.last?(nil)
        try await Task.sleep(for: .milliseconds(30))

        // A second failure in a row while hiding: released, and hiding waits.
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(200))
        await controller.refresh()
        #expect(agent.count("activate") == 2, "no hide-and-show every poll")
        controller.quit()
    }

    @Test func aCompleteReadWhileHidingResetsTheBackoff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(
            model: try makeModel(suite),
            client: agent.client(recheck: .milliseconds(5), backoff: .seconds(30))
        )
        try await hide(controller, agent)
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        await waitUntil { agent.count("activate") == 2 }
        agent.completions.last?(nil)
        try await Task.sleep(for: .milliseconds(30))
        // Hiding works: a complete read under the assertion.
        await controller.refresh()

        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        await waitUntil { agent.count("activate") == 3 }
        #expect(agent.count("activate") == 3, "counted as a new one-off failure")
        controller.quit()
    }

    @Test func aScreenThatFailsEveryReadGetsOneBurstThenOnlyTimerReads() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.incomplete])
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client(recheck: .milliseconds(5)))

        await controller.refresh()
        await waitUntil { agent.count("read") >= 1 + MenuBarController.maxRechecks }
        try await Task.sleep(for: .milliseconds(200))
        #expect(agent.count("read") == 1 + MenuBarController.maxRechecks)

        // The next timer read fails too: no new burst.
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(300))
        #expect(agent.count("read") == 2 + MenuBarController.maxRechecks)
        #expect(agent.count("activate") == 0)

        // Unlocked: the next timer read is complete, and hiding starts.
        agent.setSnapshots([FakeMenuBarAgent.complete])
        await controller.refresh()
        await waitUntil { agent.count("activate") == 1 }
        #expect(agent.count("activate") == 1, "recovers on the first complete read")
        controller.quit()
    }

    @Test func hidingResumesOnceTheBackoffRunsOut() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        var client = agent.client(recheck: .milliseconds(5), backoff: .seconds(30))
        // The back-off's clock moves only when the test moves it, however slow the runner is.
        var now = ContinuousClock.now
        client.backoffNow = { now }
        let controller = MenuBarController(model: try makeModel(suite), client: client)
        let isHiding = { agent.isHiding && controller.isHidingSettled }
        await controller.refresh()
        await waitUntil(isHiding)
        #expect(isHiding())

        // The first failure recovers at once.
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        #expect(agent.isShowingEverything)
        await waitUntil(isHiding)
        #expect(isHiding())

        // Second failure in a row: hiding waits out the back-off...
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        let reads = agent.count("read")
        await controller.refresh()
        now += .seconds(29)
        // (the recheck's complete read has come and gone)
        await waitUntil { agent.count("read") >= reads + 2 }
        await controller.refresh()
        #expect(agent.isShowingEverything, "still backing off")

        // ...and the first read after it hides again.
        now += .seconds(2)
        await controller.refresh()
        await waitUntil(isHiding)
        #expect(isHiding(), "the cooldown ran out")
        controller.quit()
    }

    @Test func aFailedReadThatOverlapsAnActivationDoesntCountTowardTheBackoff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        let controller = MenuBarController(model: model, client: agent.client(recheck: .milliseconds(5), backoff: .seconds(30)))
        // A baseline, with nothing hidden yet.
        await controller.refresh()
        #expect(agent.count("activate") == 0)

        // A read starts with no assertion; an item is hidden while it is in flight; it fails.
        let item = try #require(MenuBarItem(id: "system:1", name: ""))
        agent.holdReads()
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        let reads = agent.count("read")
        let inFlight = Task { await controller.refresh() }
        await waitUntil { agent.count("read") > reads }
        model.setHidden(true, for: item)
        controller.synchronize()
        #expect(agent.count("activate") == 1)
        agent.releaseReads()
        await inFlight.value
        #expect(agent.count("invalidate") >= 1, "every failure still releases")
        await waitUntil { agent.count("activate") == 2 }
        agent.completions.last?(nil)
        try await Task.sleep(for: .milliseconds(30))

        // A real failure while hiding is then the first in a row: it recovers at once.
        agent.setSnapshots([FakeMenuBarAgent.incomplete, FakeMenuBarAgent.complete])
        await controller.refresh()
        await waitUntil { agent.count("activate") == 3 }
        #expect(agent.count("activate") == 3, "the overlapping failure wasn't counted")
        controller.quit()
    }
}

/// A read that fails for a passing reason while Ice hides is read again before anything shows
/// (#266), a few times and for about a second at most, with MenuBarAgent faked.
@MainActor
struct MenuBarControllerReadRetryTests {
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A controller hiding Bluetooth, settled.
    private func hiding(
        _ suite: String,
        adjust: (inout MenuBarAgentClient) -> Void = { _ in }
    ) async throws -> (MenuBarController, FakeMenuBarAgent, SettingsModel, MenuBarItem) {
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: bluetooth)
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        var client = agent.client(recheck: .milliseconds(5), backoff: .seconds(30))
        adjust(&client)
        let controller = MenuBarController(model: model, client: client)
        await controller.refresh()
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)
        return (controller, agent, model, bluetooth)
    }

    @Test func aTransientFailureThatARetryRecoversNeverReleasesTheAssertion() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite)
        // More rounds than the back-off allows failures: a recovered read counts as none.
        for _ in 0..<3 {
            let reads = agent.count("read")
            agent.setSnapshots([FakeMenuBarAgent.transient, FakeMenuBarAgent.complete])
            await controller.refresh()
            #expect(agent.count("read") == reads + 2)
            #expect(!agent.wasEverReleased, "nothing flashed")
            // Not isHiding yet: an app that launches or quits takes a second assertion for a moment.
            #expect(!agent.isShowingEverything)
            await waitUntil { agent.isHiding }
            #expect(agent.isHiding, "settled, exactly one is held")
        }
        controller.quit()
    }

    @Test func failuresPastTheRetryLimitFailOpenAndCountOnceTowardTheBackoff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite)
        let failed = Array(repeating: FakeMenuBarAgent.transient, count: 1 + MenuBarController.maxReadRetries)

        // The first is a one-off: shown, then hidden again by the recheck.
        let reads = agent.count("read")
        let activations = agent.count("activate")
        agent.setSnapshots(failed + [FakeMenuBarAgent.complete])
        await controller.refresh()
        #expect(agent.count("read") == reads + failed.count)
        #expect(agent.isShowingEverything, "fails open")
        await waitUntil { agent.count("activate") > activations && agent.isHiding }
        #expect(agent.isHiding, "a one-off failure recovers on its own")

        // The second in a row while hiding: shown, and hiding waits.
        agent.setSnapshots(failed + [FakeMenuBarAgent.complete])
        await controller.refresh()
        #expect(agent.isShowingEverything)
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(100))
        #expect(agent.isShowingEverything, "backing off")
        controller.quit()
    }

    @Test func aFailureThatCannotBeTransientFailsOpenWithoutARetry() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite)
        let reads = agent.count("read")
        agent.setSnapshots([FakeMenuBarAgent.incomplete])
        await controller.refresh()
        #expect(agent.count("read") == reads + 1)
        #expect(agent.isShowingEverything)
        controller.quit()
    }

    /// Only the window list has MenuBarAgent's 0.1 s timeout, so a retry can hang for longer.
    @Test func aRetryThatHangsFailsOpenAtTheDeadline() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite) { $0.readWindow = .seconds(1) }
        let reads = agent.count("read")
        agent.setSnapshots([FakeMenuBarAgent.transient, FakeMenuBarAgent.complete])
        agent.holdReads(after: 1)
        defer { agent.releaseReads() }
        let refresh = Task { await controller.refresh() }
        await waitUntil { agent.isShowingEverything }
        try #require(agent.isShowingEverything, "failed open with the retry still in flight")
        #expect(agent.count("read") >= reads + 2)
        await refresh.value
        controller.quit()
    }

    /// The limit counts from the start of the first read, so one that never answers can't keep
    /// the items hidden, nor keep later reads from running.
    @Test func aFirstReadThatHangsFailsOpenAtTheDeadline() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite) { $0.readWindow = .milliseconds(300) }
        let reads = agent.count("read")
        agent.holdReads()
        defer { agent.releaseReads() }
        let start = ContinuousClock.now
        let refresh = Task { await controller.refresh() }
        await waitUntil { agent.isShowingEverything }
        try #require(agent.isShowingEverything, "failed open with the read still in flight")
        #expect(ContinuousClock.now - start >= .milliseconds(300), "but not before the deadline")
        await refresh.value
        #expect(agent.count("read") == reads + 1, "no time was left for a retry")

        // The late answer hides nothing by itself, and the next read runs as usual.
        agent.releaseReads()
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding, "a later read hides again")
        #expect(agent.count("read") > reads + 1)
        controller.quit()
    }

    /// The timeout runs on the main actor. While that is busy, a read that ends after the deadline
    /// answers first, and still must not count.
    @Test func aReadThatEndsLateFailsEvenWhenTheTimeoutIsDelayed() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let isSlow = OSAllocatedUnfairLock(initialState: false)
        let isNearDeadline = OSAllocatedUnfairLock(initialState: false)
        let ended = DispatchSemaphore(value: 0)
        let (controller, agent, _, _) = try await hiding(suite) {
            $0.readWindow = .milliseconds(300)
            $0.snapshot = { deadline in
                if isSlow.withLock({ $0 }) {
                    while ContinuousClock.now < deadline - .milliseconds(50) {
                        usleep(2000)
                    }
                    isNearDeadline.withLock { $0 = true }
                    while ContinuousClock.now < deadline + .milliseconds(5) {
                        usleep(1000)
                    }
                    ended.signal()
                }
                return FakeMenuBarAgent.complete
            }
        }
        isSlow.withLock { $0 = true }
        let refresh = Task { await controller.refresh() }
        await waitUntil { isNearDeadline.withLock { $0 } }
        // Keeps the main actor busy until the late answer is in, and no longer: other tests share it.
        blockMainThread(until: ended)
        isSlow.withLock { $0 = false }
        await refresh.value
        #expect(agent.wasEverReleased, "the late read failed open")
        controller.quit()
    }

    private func blockMainThread(until semaphore: DispatchSemaphore) {
        #expect(semaphore.wait(timeout: .now() + 5) == .success)
        usleep(10_000)
    }

    /// A menu bar that stays stuck must not collect one more waiting read per try.
    @Test func atMostTwoHungReadsWaitAtOnceAndFurtherTriesFailOpen() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite) { $0.readWindow = .milliseconds(200) }
        let reads = agent.count("read")
        agent.holdReads()
        defer { agent.releaseReads() }
        // The controller's own rechecks count among the tries.
        for _ in 0..<6 {
            await controller.refresh()
            #expect(agent.isShowingEverything)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(agent.count("read") == reads + 2)

        // Once they end, reading and hiding work again.
        agent.releaseReads()
        await waitUntil { !agent.hasReadsWaiting }
        for _ in 0..<20 where !agent.isHiding {
            await controller.refresh()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(agent.isHiding)
        #expect(agent.count("read") > reads + 2)
        controller.quit()
    }

    @Test func theReadGetsTheDeadlineTheControllerKeeps() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        let (deadlines, deadline) = AsyncStream.makeStream(of: ContinuousClock.Instant.self)
        var client = FakeMenuBarAgent([FakeMenuBarAgent.complete]).client()
        #expect(MenuBarAgentClient.live.readWindow == .seconds(1), "what the app itself uses")
        client.readWindow = .seconds(20)
        client.snapshot = { deadline.yield($0); return FakeMenuBarAgent.complete }
        let controller = MenuBarController(model: model, client: client)
        let before = ContinuousClock.now
        await controller.refresh()
        let given = try #require(await deadlines.first { _ in true })
        #expect(given >= before + .seconds(20) && given <= .now + .seconds(20))
        controller.quit()
    }

    enum Ending: CaseIterable {
        case sleep, quit, showAll
    }

    /// `duringRead`: the ending comes while the retry reads, else in the pause before it.
    @Test(arguments: Ending.allCases, [true, false])
    func anEndingDuringARetryHidesAndSchedulesNothing(_ ending: Ending, duringRead: Bool) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        // The window is long, so only the ending can stop the retry.
        let (controller, agent, model, bluetooth) = try await hiding(suite) {
            $0.readWindow = .seconds(30)
            $0.readRetryDelay = duringRead ? .milliseconds(1) : .milliseconds(600)
        }
        let reads = agent.count("read")
        let activations = agent.count("activate")
        agent.setSnapshots([FakeMenuBarAgent.transient])
        if duringRead {
            agent.holdReads(after: 1)
        }
        defer { agent.releaseReads() }
        let refresh = Task { await controller.refresh() }
        let started = reads + (duringRead ? 2 : 1)
        await waitUntil { agent.count("read") == started }
        if !duringRead {
            // The first read has to answer too, for the pause to begin.
            try await Task.sleep(for: .milliseconds(200))
        }
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled, "still hiding when the ending comes")

        switch ending {
        case .sleep:
            controller.sleep()
        case .quit:
            controller.quit()
        case .showAll:
            model.setHidden(false, for: bluetooth)
            controller.synchronize()
        }
        #expect(agent.isShowingEverything)
        agent.releaseReads()
        await refresh.value
        try await Task.sleep(for: .milliseconds(150))
        #expect(agent.isShowingEverything)
        #expect(agent.count("activate") == activations, "nothing hides")
        // On a busy main actor, Show All can come before the first failed read is handled. No retry
        // begins then: it is an ordinary failed read, which rightly reads again for a new baseline
        // and, with nothing set to Hide, can hide nothing.
        if ending != .showAll || duringRead {
            #expect(agent.count("read") == started, "nothing reads again")
        }
        controller.quit()
    }

    /// `inPause`: Show All comes in the pause before the retry, else before the first failed read is
    /// handled. The recheck waits here, so any further read would be a retry.
    @Test(arguments: [true, false])
    func showAllEndsTheRetries(inPause: Bool) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, bluetooth) = try await hiding(suite) {
            $0.recheckDelay = .seconds(60)
            $0.readRetryDelay = inPause ? .seconds(1) : .milliseconds(1)
        }
        let reads = agent.count("read")
        let activations = agent.count("activate")
        agent.setSnapshots([FakeMenuBarAgent.transient])
        if !inPause {
            agent.holdReads()
        }
        defer { agent.releaseReads() }
        let refresh = Task { await controller.refresh() }
        await waitUntil { agent.count("read") == reads + 1 }
        if inPause {
            try await Task.sleep(for: .milliseconds(200))
        }
        model.setHidden(false, for: bluetooth)
        controller.synchronize()
        agent.releaseReads()
        await refresh.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(agent.count("read") == reads + 1, "no retry")
        #expect(agent.count("activate") == activations)
        #expect(agent.isShowingEverything)
        controller.quit()
    }

    /// The other ways out of a retry still bring hiding back: here a wake inside the pause.
    @Test func aSleepAndWakeInsideARetryStillHidesAgain() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, _) = try await hiding(suite) { $0.readRetryDelay = .milliseconds(600) }
        let reads = agent.count("read")
        agent.setSnapshots([FakeMenuBarAgent.transient, FakeMenuBarAgent.complete])
        let refresh = Task { await controller.refresh() }
        await waitUntil { agent.count("read") == reads + 1 }
        try await Task.sleep(for: .milliseconds(200))  // the first read has to answer too
        controller.sleep()
        controller.wake()
        #expect(agent.isShowingEverything)
        await refresh.value
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding, "without waiting for the 15 s timer")
        controller.quit()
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

    /// A controller that hides Bluetooth and whose reads walk `tree`.
    @MainActor
    private func readsWhileHiding(_ suite: String, tree: [String: Any]) async throws -> (reads: Int, released: Bool) {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: model, client: agent.client(recheck: .seconds(30)))
        await controller.refresh()
        let deadline = ContinuousClock.now + .seconds(3)
        while !(agent.isHiding && controller.isHidingSettled), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(agent.isHiding)
        let before = agent.count("read")
        nonisolated(unsafe) let tree = tree
        agent.answer = { Self.walk(tree) }
        await controller.refresh()
        let result = (agent.count("read") - before, agent.wasEverReleased)
        controller.quit()
        return result
    }

    @Test @MainActor func aReasonThatLastsGetsNoRetry() async throws {
        for (root, reason) in Self.lasting {
            let (_, suite) = ScratchDefaults.make(label: "MenuBar")
            defer { ScratchDefaults.destroy(suite) }
            let result = try await readsWhileHiding(suite, tree: root)
            #expect(result.reads == 1, "\(reason)")
            #expect(result.released, "\(reason)")
        }
    }

    @Test @MainActor func aWalkThatFailsOnceIsReadAgainAndNothingShows() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        // An array of errors is used up one read at a time.
        let once = NSMutableArray(object: NSNumber(value: AXError.cannotComplete.rawValue))
        let flaky = Self.good.merging(["errors": ["AXRole": once]]) { $1 }
        let result = try await readsWhileHiding(suite, tree: ["AXChildren": [flaky]])
        #expect(result.reads == 2)
        #expect(!result.released)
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
        #expect(result.reads == ["AXIdentifier", "press"])
    }

    @Test func anAppsItemIsPressedByItsBundle() {
        let reads = NSMutableArray()
        let root: [String: Any] = ["AXChildren": [["AXChildren": [["pid": 42, "reads": reads]]]]]
        let pid = ICEMenuBarAgentPressInFakeTree(root, apps, "com.example.app", [], 1) { false }
        #expect(pid == 42)
        #expect(reads == ["press"])
    }

    @Test func aSearchPastItsTimeLimitStopsAndPressesNothing() {
        let result = press(padding: [["seconds": 0.6], ["seconds": 0.6]])
        #expect(result.pid == 0)
        #expect(result.reads.isEmpty, "it didn't even reach the item")
    }

    /// Finding MenuBarAgent takes time too, and the caller's deadline doesn't move for it.
    @Test func theLookupOfMenuBarAgentCountsTowardTheTimeLimit() {
        #expect(press(seconds: 0.6, lookupSeconds: 0.3).pid == ICEFakeAgentPID)
        let late = press(seconds: 0.6, lookupSeconds: 0.6)
        #expect(late.pid == 0)
        #expect(late.reads == ["AXIdentifier"])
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
        // Of 10 s, a read takes three steps (the lookup, two attributes) and a press two.
        let inTime = liveCalls(seconds: 2.5)
        #expect(inTime.snapshot.isComplete)
        #expect(inTime.pid == ICEFakeAgentPID)
        #expect(inTime.reads == ["AXIdentifier", "press"])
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

/// What the unified log shows of the system's errors and the user's apps.
@MainActor
struct MenuBarControllerLogPrivacyTests {
    @Test func appsAndSystemErrorsStayOutOfTheLog() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let start = Date()
        let secret = "secret-\(UUID().uuidString)"
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        var client = agent.client()
        client.press = { _, _, _, _ in 0 }
        let controller = MenuBarController(model: model, client: client)
        await controller.refresh()
        agent.completions.last?(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: secret]))
        controller.reveal(try #require(MenuBarItem(id: "bundle:com.example.\(secret)", name: "")))

        // The failed press is logged once its 1.5 s are up.
        try await Task.sleep(for: .milliseconds(2500))
        // The log's own text can show private values to the process that wrote them, so check
        // how each value was marked. Reading the log is slow: off the main actor.
        let formats = try await Task.detached {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            return try store.getEntries(
                at: store.position(date: start),
                matching: NSPredicate(format: "category == 'MenuBar' AND composedMessage CONTAINS %@", secret)
            ).compactMap { ($0 as? OSLogEntryWithPayload)?.formatString }
        }.value
        #expect(formats.contains { $0.contains("Hiding failed") })
        #expect(formats.contains { $0.contains("to open its menu") })
        #expect(formats.allSatisfy { $0.contains("private") && !$0.contains("public") }, "\(formats)")
        controller.quit()
    }
}

/// An app that starts while Ice already hides: macOS drops a name-keyed icon as soon as it is
/// made, so no read under the assertion can show it. Ice checks such a process with a new
/// baseline and learns it the usual way (#195). A check shows every hidden item for a moment,
/// so one check covers every newcomer waiting, and cooldowns keep it rare.
struct MacOSHiddenAppsNewcomerTests {
    private let unverified = "com.example.unverified"
    private let stats = "eu.exelban.Stats"
    private let statsProcess = MacOSHiddenApps.Process(pid: 700)
    private let newcomer = MacOSHiddenApps.Process(pid: 501, launched: Date(timeIntervalSince1970: 900))
    private var allowed: MacOSHiddenApps.Hiding { .confirmed(allowed: [unverified, stats]) }
    /// Monotonic time the tests drive by hand: a wall-clock change can't move it.
    private let start = ContinuousClock.now

    private func observation(
        onScreen: [String: Int32],
        hiding: MacOSHiddenApps.Hiding,
        running: [String: MacOSHiddenApps.Process],
        at: ContinuousClock.Instant? = nil
    ) -> MacOSHiddenApps.Observation {
        MacOSHiddenApps.Observation(
            onScreen: onScreen, isComplete: true, hiding: hiding,
            runningBefore: running, runningAfter: running, hidden: ["system:1"],
            settled: Set(running.values), at: at ?? start
        )
    }

    @Test func aProcessThatStartedWhileHidingAsksForANewBaseline() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        #expect(apps.hasBaseline)

        // It starts under the assertion; its icon is dropped at once, so the read can't show it.
        let running = [stats: statsProcess, unverified: newcomer]
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed, running: running))
        let asked = apps.checkNewcomers([statsProcess: stats, newcomer: unverified], now: start)
        #expect(asked)
        #expect(!apps.hasBaseline, "hiding stops until a read without an assertion")

        // The baseline shows its icon; under the assertion again it goes, so it is suspected.
        _ = apps.record(observation(onScreen: [stats: 700, unverified: 501], hiding: .nothing, running: running))
        let askedAgain = apps.checkNewcomers([statsProcess: stats, newcomer: unverified], now: start + .seconds(60))
        #expect(!askedAgain, "a checked process doesn't ask again soon")
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed, running: running))
        #expect(apps.suspects == [unverified: newcomer])
        let after = apps.record(observation(onScreen: [stats: 700, unverified: 501], hiding: .nothing, running: running))
        #expect(after.learn == [unverified: newcomer])
    }

    @Test func processesSeenSettledAtTheBaselineAndClearedOnesAskNothingSoon() {
        var apps = MacOSHiddenApps()
        let beforeBaseline = apps.checkNewcomers([newcomer: unverified], now: start)
        #expect(!beforeBaseline, "no baseline yet: the next one checks it anyway")
        _ = apps.record(observation(
            onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, unverified: newcomer]
        ))
        let seenAtBaseline = apps.checkNewcomers([statsProcess: stats, newcomer: unverified], now: start)
        #expect(!seenAtBaseline)

        let later = MacOSHiddenApps.Process(pid: 502, launched: Date(timeIntervalSince1970: 950))
        apps.clear(later)
        let forgotten = apps.checkNewcomers([later: "com.example.later"], now: start + .seconds(7200))
        #expect(!forgotten, "Forget rules a process out of checks too")
        #expect(apps.hasBaseline)
    }

    /// A process with no icon when it was checked can put one up later (after a sign-in, or
    /// when the user turns it on): it is checked again after the recheck delay, and learned.
    @Test func theSameProcessGettingAnIconAfterItsFirstCheckIsFound() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        let running = [stats: statsProcess, unverified: newcomer]
        let first = apps.checkNewcomers([newcomer: unverified], now: start)
        #expect(first)
        // No icon yet.
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: running, at: start))

        // It makes its icon now, under the assertion, which drops it.
        let recheck = start + MacOSHiddenApps.recheckDelay
        let tooSoon = apps.checkNewcomers([newcomer: unverified], now: recheck - .nanoseconds(1))
        #expect(!tooSoon)
        let again = apps.checkNewcomers([newcomer: unverified], now: recheck)
        #expect(again, "the negative check expired")
        _ = apps.record(observation(onScreen: [stats: 700, unverified: 501], hiding: .nothing, running: running, at: recheck))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed, running: running, at: recheck))
        #expect(apps.suspects == [unverified: newcomer])
        let after = apps.record(observation(onScreen: [stats: 700, unverified: 501], hiding: .nothing, running: running, at: recheck))
        #expect(after.learn == [unverified: newcomer])
        #expect(MacOSHiddenApps.recheckDelay == .seconds(30 * 60))
    }

    /// A helper that never makes an icon stops costing checks after a few.
    @Test func aProcessThatNeverMakesAnIconIsCheckedAtMostACappedNumberOfTimes() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        let running = [stats: statsProcess, unverified: newcomer]
        var checks = 0
        for minute in 0..<(24 * 60) {
            let now = start + .seconds(60 * minute)
            if apps.checkNewcomers([newcomer: unverified], now: now) {
                checks += 1
                _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: running, at: now))
            }
        }
        #expect(checks == MacOSHiddenApps.maxChecksPerProcess)
        #expect(MacOSHiddenApps.maxChecksPerProcess == 3)
    }

    /// The global cooldown, to the nanosecond, on the monotonic clock.
    @Test func theGlobalCooldownBoundary() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        let firstAsked = apps.checkNewcomers([newcomer: unverified], now: start)
        #expect(firstAsked)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, unverified: newcomer]))
        let other = MacOSHiddenApps.Process(pid: 600)
        let cooldown = start + MacOSHiddenApps.newcomerCooldown
        let justBefore = apps.checkNewcomers([other: "com.example.other"], now: cooldown - .nanoseconds(1))
        #expect(!justBefore)
        let atCooldown = apps.checkNewcomers([other: "com.example.other"], now: cooldown)
        #expect(atCooldown)
        #expect(MacOSHiddenApps.newcomerCooldown == .seconds(5 * 60))
    }

    /// Helpers that show no item, launched one after another: one check covers those waiting,
    /// and the next waits out the global cooldown.
    @Test func manyHelpersWithoutAnItemCauseAtMostOneCheckPerCooldown() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        var checks = 0
        // 40 helpers, one every 15 s (the poll), for 10 minutes. A check's baseline read sees the
        // helpers that were waiting, so they don't ask again within the recheck delay.
        var running = [stats: statsProcess]
        for index in 0..<40 {
            let now = start + .seconds(15 * index)
            let helper = MacOSHiddenApps.Process(pid: 1000 + Int32(index))
            running["com.example.helper\(index)"] = helper
            let waiting = Dictionary(uniqueKeysWithValues: running.map { ($0.value, $0.key) })
            if apps.checkNewcomers(waiting, now: now) {
                checks += 1
                _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: running, at: now))
            }
        }
        #expect(checks == 2, "one at the start and one after the 5-minute cooldown, not 40")
    }

    /// An agent that relaunches every hour is a new process each time, but its bundle was
    /// checked: no new check until the bundle's cooldown runs out, to the nanosecond.
    @Test func aRelaunchedBundleIsNotRecheckedInsideItsCooldown() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        let first = MacOSHiddenApps.Process(pid: 900, launched: Date(timeIntervalSince1970: 100))
        let asked = apps.checkNewcomers([first: unverified], now: start)
        #expect(asked)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, unverified: first]))

        for hour in 1..<24 {
            let relaunched = MacOSHiddenApps.Process(pid: 900 + Int32(hour), launched: Date(timeIntervalSince1970: 100 + 3600 * Double(hour)))
            let askedOnRelaunch = apps.checkNewcomers([relaunched: unverified], now: start + .seconds(3600 * hour))
            #expect(!askedOnRelaunch, "hour \(hour)")
        }
        let nextDay = MacOSHiddenApps.Process(pid: 950)
        let cooldown = start + MacOSHiddenApps.bundleCooldown
        let justBefore = apps.checkNewcomers([nextDay: unverified], now: cooldown - .nanoseconds(1))
        #expect(!justBefore)
        let askedNextDay = apps.checkNewcomers([nextDay: unverified], now: cooldown)
        #expect(askedNextDay, "the bundle's cooldown has run out")
        #expect(MacOSHiddenApps.bundleCooldown == .seconds(24 * 60 * 60))
    }

    /// A checked helper relaunches, and a baseline taken for something else (another app, a
    /// wake) sees the new process: it had no check of its own, so it gets no 30-minute recheck,
    /// which is only for a process that was itself checked.
    @Test func aRelaunchSeenByAnUnrelatedBaselineStillWaitsForItsBundle() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess]))
        let first = MacOSHiddenApps.Process(pid: 900, launched: Date(timeIntervalSince1970: 100))
        let asked = apps.checkNewcomers([first: unverified], now: start)
        #expect(asked)
        _ = apps.record(observation(onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, unverified: first]))

        let relaunched = MacOSHiddenApps.Process(pid: 901, launched: Date(timeIntervalSince1970: 700))
        let unrelated = start + .seconds(10 * 60)
        _ = apps.record(observation(
            onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, unverified: relaunched], at: unrelated
        ))

        let afterRecheckDelay = apps.checkNewcomers([relaunched: unverified], now: unrelated + MacOSHiddenApps.recheckDelay)
        #expect(!afterRecheckDelay, "an incidental baseline gives no 30-minute recheck")
        let atCooldown = apps.checkNewcomers([relaunched: unverified], now: start + MacOSHiddenApps.bundleCooldown)
        #expect(!atCooldown, "the baseline saw it settled: its icon had its chance, so it is no newcomer")
    }

    /// A helper already running at Ice's launch baseline, with no icon, had its chance then:
    /// it is no newcomer, so it never brings a check (no flashes after every launch).
    @Test func aHelperSeenByTheLaunchBaselineNeverAsks() {
        var apps = MacOSHiddenApps()
        let helper = MacOSHiddenApps.Process(pid: 800)
        _ = apps.record(observation(
            onScreen: [stats: 700], hiding: .nothing, running: [stats: statsProcess, "com.example.helper": helper]
        ))
        for now in [
            start + MacOSHiddenApps.recheckDelay,
            start + .seconds(90 * 60),
            start + MacOSHiddenApps.bundleCooldown,
        ] {
            let asked = apps.checkNewcomers([helper: "com.example.helper"], now: now)
            #expect(!asked)
        }
    }
}

/// The newcomer check in the controller: it releases the assertion for a read, but never while
/// an item is revealed or the Ice Bar is open, where it would show the other hidden items too.
@MainActor
struct MenuBarControllerNewcomerTests {
    private let helper = MenuBarAgentClient.BackgroundApp(
        bundle: "com.example.helper",
        process: MacOSHiddenApps.Process(pid: 99_001, launched: Date(timeIntervalSinceNow: -60))
    )

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Two hidden items, so revealing one still hides the other; hiding confirmed and settled.
    private func hiding(
        _ suite: String,
        prepare: (SettingsModel) -> Void = { _ in }
    ) async throws -> (MenuBarController, FakeMenuBarAgent) {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        prepare(model)
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:0", name: "")))
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: model, client: agent.client(appsWithoutDockIcon: [helper]))
        await controller.refresh()
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)
        return (controller, agent)
    }

    @Test func aNewcomerReleasesTheAssertionForARead() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent) = try await hiding(suite)

        await controller.refresh()

        #expect(agent.isShowingEverything, "the check reads without the assertion")
        controller.quit()
    }

    /// An app added in Settings is set to Hide or Invisible, and so is every helper it resolved:
    /// none of them is a newcomer, so none brings a check that shows the hidden items.
    @Test(arguments: [ItemVisibility.hide, .invisible])
    func anAddedAppsHelperNeverBringsACheck(_ visibility: ItemVisibility) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent) = try await hiding(suite) { model in
            model.add(
                ResolvedApp(bundle: "com.example.app", name: "Example", path: "/nowhere/Example.app", helpers: [helper.bundle]),
                as: visibility
            )
        }

        await controller.refresh()

        // Hiding comes back by itself after a check, so holding one now isn't enough.
        #expect(!agent.wasEverReleased, "no check: the helper is set to \(visibility) with its app")
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)
        controller.quit()
    }

    @Test func noCheckWhileAnItemIsRevealedThenItRunsAfter() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent) = try await hiding(suite)
        // As reveal() does, without pressing a real item: allow it, and let that settle.
        controller.setRevealingForTesting("system:1")
        await waitUntil { agent.isHiding && controller.isHidingSettled }

        await controller.refresh()
        // Not isHiding yet: an app that launches or quits takes a second assertion for a moment.
        #expect(!agent.isShowingEverything, "the other hidden item stays hidden while one is revealed")
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding, "settled, exactly one assertion is held")

        controller.setRevealingForTesting(nil)
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        await controller.refresh()
        #expect(agent.isShowingEverything, "the check waited, it wasn't dropped")
        controller.quit()
    }

    @Test func noCheckWhileTheIceBarIsOpen() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent) = try await hiding(suite)
        var isOpen = true
        controller.isIceBarOpen = { isOpen }

        await controller.refresh()
        #expect(!agent.wasEverReleased, "no check while it is open")
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)

        isOpen = false
        await controller.refresh()
        #expect(agent.isShowingEverything)
        controller.quit()
    }
}

/// Round 4: Forget excludes every running copy of an app, and an exclusion stays while any
/// copy that earned it still runs.
struct MacOSHiddenAppsSecondCopyTests {
    @Test func anExclusionStaysWhileItsProcessRunsBesideAnotherCopy() {
        let bundle = "com.example.unverified"
        let first = MacOSHiddenApps.Process(pid: 501, launched: Date(timeIntervalSince1970: 100))
        let second = MacOSHiddenApps.Process(pid: 502, launched: Date(timeIntervalSince1970: 200))
        var apps = MacOSHiddenApps()
        apps.clear(first)
        // `runningAfter` names one process per bundle (the second copy); `alive` has both.
        _ = apps.record(MacOSHiddenApps.Observation(
            onScreen: [bundle: 502], isComplete: true, hiding: .nothing,
            runningBefore: [bundle: second], runningAfter: [bundle: second],
            alive: [first, second], hidden: []
        ))
        #expect(apps.cleared.contains(first))
    }
}

/// Ice never learns itself: a build macOS keys by name (the self-signed Debug build) would
/// otherwise pause its own hiding for as long as it runs, as the live test showed.
struct IceNeverLearnsItselfTests {
    private func suspects(bundle: String, pid: Int32) -> [String: MacOSHiddenApps.Process] {
        let running = [bundle: MacOSHiddenApps.Process(pid: pid)]
        var apps = MacOSHiddenApps()
        _ = apps.record(MacOSHiddenApps.Observation(
            onScreen: [bundle: pid], isComplete: true, hiding: .nothing,
            runningBefore: running, runningAfter: running, hidden: []
        ))
        _ = apps.record(MacOSHiddenApps.Observation(
            onScreen: [:], isComplete: true, hiding: .confirmed(allowed: [bundle]),
            runningBefore: running, runningAfter: running, hidden: []
        ))
        return apps.suspects
    }

    @Test func noIceBuildIsEverSuspected() {
        let builds = ["com.dragonapp.ice", "com.dragonapp.ice.debug", Bundle.main.bundleIdentifier ?? "com.dragonapp.ice.debug"]
        for bundle in builds {
            #expect(suspects(bundle: bundle, pid: 900).isEmpty, "\(bundle)")
        }
        #expect(!suspects(bundle: "com.example.unverified", pid: 900).isEmpty, "another app still is")
    }

    @Test func iceIsNeverSuspectedByItsOwnPID() {
        #expect(suspects(bundle: "com.example.renamed-ice", pid: ProcessInfo.processInfo.processIdentifier).isEmpty)
    }

    @Test func aRememberedIceEntryIsIgnoredAndDropped() {
        var settings = IceSettings()
        settings.appsMacOSHides = ["com.dragonapp.ice.debug": "3.1.2 1478 65f5", "com.example.unverified": "1.0"]
        let running = ["com.dragonapp.ice.debug": "3.1.2 1478 65f5", "com.example.unverified": "1.0"]

        #expect(settings.rememberedAppsMacOSHides == ["com.example.unverified": "1.0"])
        #expect(settings.appsThatPauseHiding(runningBuilds: running) == ["com.example.unverified"])
        #expect(settings.appsThatPauseHiding(runningBuilds: running, suspects: ["com.dragonapp.ice.debug"]) == ["com.example.unverified"])
        #expect(settings.staleAppsMacOSHides(runningBuilds: ["com.dragonapp.ice.debug": "other"]).isEmpty)

        // The next record drops the saved self entry, and never stores a new one.
        settings.recordAppsMacOSHides(learned: ["com.dragonapp.ice": "3.1.2 1 aa"])
        #expect(settings.appsMacOSHides == ["com.example.unverified": "1.0"])
    }
}

/// Stands in for the cameras: one device, idle, whose reads and listener registrations can
/// fail. Keeps every listener ever added, so a test can fire one that was already removed, as
/// a callback queued before removal would.
private final class FakeCamera: @unchecked Sendable {
    var isRunning = false
    var listFails = false
    var stateFails = false
    /// Registering the device-list listener fails while set.
    var devicesListenerFails = false
    /// Registering these devices' running-state listeners fails.
    var deviceListenerFails: Set<CMIOObjectID> = []
    var devices: [CMIOObjectID] = [7]

    struct Listener {
        let object: CMIOObjectID
        let block: CMIOObjectPropertyListenerBlock
    }

    /// Listeners registered and not removed, in order.
    private(set) var active: [Listener] = []
    /// Every listener ever registered.
    private(set) var everAdded: [Listener] = []

    var hardware: CameraHardware {
        CameraHardware(
            devices: { [self] in listFails ? nil : devices },
            isRunning: { [self] _ in stateFails ? nil : isRunning },
            addListener: { [self] object, _, block in
                let fails = object == CameraHardware.systemObject ? devicesListenerFails : deviceListenerFails.contains(object)
                guard !fails else {
                    return false
                }
                active.append(Listener(object: object, block: block))
                everAdded.append(Listener(object: object, block: block))
                return true
            },
            removeListener: { [self] object, _, _ in
                if let index = active.firstIndex(where: { $0.object == object }) {
                    active.remove(at: index)
                }
            }
        )
    }

    func isWatching(_ object: CMIOObjectID) -> Bool {
        active.contains { $0.object == object }
    }

    /// Calls the active listeners on `object`, as CoreMediaIO does on a change.
    func fire(_ object: CMIOObjectID) {
        call(active.filter { $0.object == object })
    }

    /// Calls every listener ever added on `object`, removed ones too.
    func fireEvenRemoved(_ object: CMIOObjectID) {
        call(everAdded.filter { $0.object == object })
    }

    private func call(_ listeners: [Listener]) {
        var address = CMIOObjectPropertyAddress()
        for listener in listeners {
            listener.block(1, &address)
        }
    }
}

/// The camera indicator is a privacy signal and assessment mode removes it, so hiding pauses
/// while a camera is in use, with no setting to turn that off. The camera pause and the pause
/// for apps macOS hides are separate reasons: hiding resumes only once both have cleared.
struct CameraPauseDecisionTests {
    private let running: Set<String> = ["com.getdropbox.dropbox", "com.example.unverified"]
    private let hidden: Set<String> = ["bundle:com.getdropbox.dropbox"]

    private func decide(apps: Bool, camera: Bool, revealing: String? = nil) -> HidingPolicy.Decision {
        HidingPolicy.decision(
            hidden: hidden,
            runningBundles: running,
            revealing: revealing,
            pausingFor: apps ? ["com.example.unverified"] : [],
            cameraInUse: camera
        )
    }

    @Test func overlappingPausesWhereTheCameraEndsFirst() {
        let both = decide(apps: true, camera: true)
        #expect(both.configuration == nil)
        #expect(both.pausedForCamera)
        #expect(both.pausedForApps == ["com.example.unverified"])

        let appsOnly = decide(apps: true, camera: false)
        #expect(appsOnly.configuration == nil, "the app still pauses hiding")
        #expect(!appsOnly.pausedForCamera)
        #expect(appsOnly.pausedForApps == ["com.example.unverified"])

        let neither = decide(apps: false, camera: false)
        #expect(neither.configuration != nil)
        #expect(!neither.pausedForCamera && neither.pausedForApps.isEmpty)
    }

    @Test func overlappingPausesWhereTheAppsEndFirst() {
        #expect(decide(apps: true, camera: true).configuration == nil)

        let cameraOnly = decide(apps: false, camera: true)
        #expect(cameraOnly.configuration == nil, "the camera still pauses hiding")
        #expect(cameraOnly.pausedForCamera)
        #expect(cameraOnly.pausedForApps.isEmpty)

        #expect(decide(apps: false, camera: false).configuration != nil)
    }

    @Test func revealingTheOnlyHiddenItemShowsNoCameraNote() {
        let decision = decide(apps: false, camera: true, revealing: "bundle:com.getdropbox.dropbox")
        #expect(decision == .none, "nothing would hide anyway, so the camera is not why items show")
    }

    @Test func revealingOneOfTwoHiddenItemsKeepsTheCameraNote() {
        let decision = HidingPolicy.decision(
            hidden: ["bundle:com.getdropbox.dropbox", "system:1"],
            runningBundles: running,
            revealing: "bundle:com.getdropbox.dropbox",
            cameraInUse: true
        )
        #expect(decision.configuration == nil)
        #expect(decision.pausedForCamera)
    }

    @Test func nothingHiddenShowsNoCameraNote() {
        #expect(HidingPolicy.decision(hidden: [], runningBundles: running, cameraInUse: true) == .none)
    }

    @Test func aFailedOrUnknownReadCountsAsInUse() {
        #expect(CameraMonitor.isInUse(devices: nil, isRunning: { _ in false }), "the device list failed")
        #expect(CameraMonitor.isInUse(devices: [1, 2], isRunning: { $0 == 2 ? nil : false }), "one device's state failed")
        #expect(!CameraMonitor.isInUse(devices: [1, 2], isRunning: { _ in false }))
        #expect(!CameraMonitor.isInUse(devices: [], isRunning: { _ in nil }), "no cameras at all")
        #expect(CameraMonitor.isInUse(devices: [1], isRunning: { _ in true }))
    }

    @Test func thereIsNoSettingForTheCameraPause() throws {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(IceSettings())) as? [String: Any]
        let keys = try #require(json).keys
        #expect(!keys.contains { $0.localizedCaseInsensitiveContains("camera") })
    }
}

@MainActor
struct CameraMonitorTests {
    @Test func theCameraCountsAsInUseUntilTheFirstRead() {
        #expect(CameraMonitor(hardware: FakeCamera().hardware).isCameraInUse)
    }

    @Test func aFailedReadAfterAnIdleOneCountsAsInUse() {
        let camera = FakeCamera()
        let monitor = CameraMonitor(hardware: camera.hardware)
        var changes = 0
        monitor.onChange = { changes += 1 }
        monitor.update()
        #expect(!monitor.isCameraInUse)

        camera.listFails = true
        monitor.update()
        #expect(monitor.isCameraInUse)

        camera.listFails = false
        monitor.update()
        camera.stateFails = true
        monitor.update()
        #expect(monitor.isCameraInUse)
        #expect(changes == 4)
    }

    @Test func aFailedDeviceListListenerKeepsTheStateUnknownUntilARetrySucceeds() {
        let camera = FakeCamera()
        camera.devicesListenerFails = true
        let monitor = CameraMonitor(hardware: camera.hardware)
        monitor.start()
        #expect(monitor.isCameraInUse, "a camera plugged in now would go unseen")
        #expect(!camera.isWatching(CameraHardware.systemObject))

        monitor.update()
        #expect(monitor.isCameraInUse, "still failing: still unknown")

        camera.devicesListenerFails = false
        monitor.update()
        #expect(camera.isWatching(CameraHardware.systemObject), "the refresh registered it again")
        #expect(!monitor.isCameraInUse)
    }

    @Test func aFailedDeviceListenerKeepsTheStateUnknownUntilARetrySucceeds() {
        let camera = FakeCamera()
        camera.deviceListenerFails = [7]
        let monitor = CameraMonitor(hardware: camera.hardware)
        monitor.start()
        #expect(monitor.isCameraInUse, "a short session on that camera would go unseen")

        camera.deviceListenerFails = []
        monitor.update()
        #expect(camera.isWatching(7))
        #expect(!monitor.isCameraInUse)
    }

    @Test func aCallbackRereadsTheCamera() {
        let camera = FakeCamera()
        let monitor = CameraMonitor(hardware: camera.hardware)
        var changes = 0
        monitor.onChange = { changes += 1 }
        monitor.start()
        #expect(!monitor.isCameraInUse)

        camera.isRunning = true
        camera.fire(7)
        #expect(monitor.isCameraInUse, "the running-state listener saw the camera turn on")

        camera.isRunning = false
        camera.fire(7)
        #expect(!monitor.isCameraInUse)
        #expect(changes == 3)
    }

    @Test func aCameraPluggedInIsWatched() {
        let camera = FakeCamera()
        let monitor = CameraMonitor(hardware: camera.hardware)
        monitor.start()

        camera.devices = [7, 8]
        camera.fire(CameraHardware.systemObject)
        #expect(camera.isWatching(8), "the device-list listener added the new camera's")

        camera.devices = [7]
        camera.fire(CameraHardware.systemObject)
        #expect(!camera.isWatching(8), "and removed it when the camera went away")
    }

    @Test func stopRemovesEveryListenerAndIgnoresQueuedCallbacks() {
        let camera = FakeCamera()
        let monitor = CameraMonitor(hardware: camera.hardware)
        var changes = 0
        monitor.onChange = { changes += 1 }
        monitor.start()
        #expect(!monitor.isCameraInUse)
        let changesBeforeStop = changes

        monitor.stop()
        #expect(camera.active.isEmpty)
        #expect(monitor.isCameraInUse, "stopped is unknown")

        camera.fireEvenRemoved(7)
        camera.fireEvenRemoved(CameraHardware.systemObject)
        monitor.update()
        #expect(monitor.isCameraInUse, "a callback queued before stop reads nothing")
        #expect(camera.active.isEmpty, "and registers nothing")
        #expect(changes == changesBeforeStop)

        monitor.start()
        #expect(!monitor.isCameraInUse, "start reads again")
        #expect(camera.isWatching(7) && camera.isWatching(CameraHardware.systemObject))
    }
}

/// The controller with a camera in use, with MenuBarAgent and the cameras faked.
@MainActor
struct MenuBarControllerCameraTests {
    private func makeModel(_ suite: String) throws -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: try #require(MenuBarItem(id: "system:1", name: "")))
        return model
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func aCameraInUsePausesHidingAndSaysWhyUntilItTurnsOff() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        agent.camera.isRunning = true
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())

        await controller.refresh()
        #expect(agent.count("activate") == 0, "nothing hides while the camera is on")
        #expect(controller.isPausedForCamera)

        agent.camera.isRunning = false
        await controller.refresh()
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding, "hiding resumes once the camera is off")
        #expect(!controller.isPausedForCamera)

        agent.camera.isRunning = true
        await controller.refresh()
        #expect(agent.isShowingEverything, "the assertion is released when the camera turns on")
        #expect(controller.isPausedForCamera)
        controller.quit()
        controller.synchronize()
        #expect(!controller.isPausedForCamera, "after quit no pause is why items show")
    }

    @Test func aFailedCameraReadReleasesTheAssertion() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())
        await controller.refresh()
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding)

        agent.camera.stateFails = true
        await controller.refresh()
        #expect(agent.isShowingEverything, "an unknown camera state fails open")
        #expect(controller.isPausedForCamera)
        controller.quit()
    }

    @Test func aFailedListenerRegistrationReleasesTheAssertion() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        agent.camera.deviceListenerFails = [8]
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())
        await controller.refresh()
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding)

        // A camera is plugged in whose listener can't be registered.
        agent.camera.devices = [7, 8]
        await controller.refresh()
        #expect(agent.isShowingEverything, "an unwatched camera fails open")
        #expect(controller.isPausedForCamera)
        controller.quit()
    }

    @Test func sleepAndQuitStopTheCameraListenersAndWakeStartsThemAgain() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        let controller = MenuBarController(model: try makeModel(suite), client: agent.client())
        await controller.refresh()
        await waitUntil { agent.isHiding }
        #expect(agent.camera.isWatching(7))

        controller.sleep()
        #expect(agent.camera.active.isEmpty, "nothing reads the cameras while asleep")
        let activations = agent.count("activate")
        agent.camera.fireEvenRemoved(7)
        #expect(agent.count("activate") == activations, "a queued callback does nothing")
        #expect(agent.isShowingEverything)

        controller.wake()
        #expect(agent.camera.isWatching(7) && agent.camera.isWatching(CameraHardware.systemObject))
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding, "hiding resumes after a new baseline with the camera idle")

        controller.quit()
        #expect(agent.camera.active.isEmpty, "nothing reads the cameras after quit")
        agent.camera.fireEvenRemoved(7)
        #expect(agent.isShowingEverything)
    }
}

/// An Ice Bar click always presses the item. The hold that keeps it shown lasts as long as what
/// the press opened stays on screen, so it ends at sleep, quit, a pause and Show All, and its
/// polling stops (#217). These go through the real press and wait, with only MenuBarAgent's
/// press and the window list stood in for.
@MainActor
struct MenuBarControllerRevealHoldTests {
    /// Stands in for MenuBarAgent's press and the window list, and counts both.
    @MainActor
    private final class Fake {
        /// The pid that owns the pressed item.
        let owner: pid_t = 4242
        var presses = 0
        /// Reads of the windows on screen: one per poll of the wait.
        var polls = 0
        /// Whether a popover the press opened is on screen.
        var isOpen = true

        func attach(to controller: MenuBarController) {
            controller.revealPress = { [unowned self] _ in
                presses += 1
                return owner
            }
            controller.revealWindows = { [unowned self] onScreenOnly in
                guard onScreenOnly else {
                    return []
                }
                polls += 1
                return isOpen ? [RevealHold.Window(number: 77, owner: owner, layer: 3)] : []
            }
        }
    }

    private func waitUntil(within limit: Duration = .seconds(3), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + limit
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A controller hiding Bluetooth, with the camera in use if `cameraInUse`.
    private func controller(
        _ suite: String,
        cameraInUse: Bool = false
    ) async throws -> (MenuBarController, FakeMenuBarAgent, SettingsModel, Fake, MenuBarItem) {
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: bluetooth)
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        agent.camera.isRunning = cameraInUse
        let controller = MenuBarController(model: model, client: agent.client())
        let fake = Fake()
        fake.attach(to: controller)
        await controller.refresh()
        if !cameraInUse {
            await waitUntil { agent.isHiding }
            #expect(agent.isHiding)
        }
        return (controller, agent, model, fake, bluetooth)
    }

    /// A controller hiding Bluetooth, with a hold on it from the Ice Bar: pressed once, and its
    /// wait polling while the popover it opened is on screen.
    private func holding(
        _ suite: String
    ) async throws -> (MenuBarController, FakeMenuBarAgent, SettingsModel, Fake, MenuBarItem) {
        let (controller, agent, model, fake, bluetooth) = try await controller(suite)
        controller.reveal(bluetooth)
        await waitUntil { fake.polls >= 2 }
        #expect(fake.presses == 1)
        #expect(fake.polls >= 2)
        #expect(controller.revealingForTesting == bluetooth.id)
        // Hiding goes on during the hold, with the held item the only hidden one.
        controller.synchronize()
        #expect(controller.revealingForTesting == bluetooth.id)
        return (controller, agent, model, fake, bluetooth)
    }

    /// Whether the wait has stopped polling: no poll for well over one poll interval.
    private func pollingStopped(_ fake: Fake) async -> Bool {
        let polls = fake.polls
        try? await Task.sleep(for: .milliseconds(450))
        return fake.polls == polls
    }

    @Test func theHoldLastsWhileThePopoverIsOpenAndEndsAfterItCloses() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, _, _, fake, _) = try await holding(suite)
        fake.isOpen = false
        await waitUntil { controller.revealingForTesting == nil }
        #expect(controller.revealingForTesting == nil, "hides a moment after the popover closes")
        #expect(await pollingStopped(fake))
        #expect(fake.presses == 1)
        controller.quit()
    }

    @Test func sleepEndsTheHold() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, fake, _) = try await holding(suite)
        controller.sleep()
        #expect(controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake), "the wait stops polling")
        #expect(agent.isShowingEverything)
        controller.quit()
    }

    /// The search for the item runs outside the reveal's task: sleep, quit and the next click
    /// have to reach it, and it has to know when the reveal gives up.
    @Test(arguments: ["sleep", "quit", "another item"])
    func anEndingReachesAPressStillSearching(_ ending: String) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: bluetooth)
        let (events, event) = AsyncStream.makeStream(of: String.self)
        let canceled = DispatchSemaphore(value: 0)
        var client = FakeMenuBarAgent([FakeMenuBarAgent.complete]).client()
        let old = bluetooth.systemIdentifiers
        client.press = { _, identifiers, deadline, isCancelled in
            guard identifiers == old else {
                return 0
            }
            event.yield(deadline <= .now + .milliseconds(1500) ? "searching" : "no deadline")
            // Well past the reveal's own 1.5 s: only the cancellation can end it in time.
            let limit = ContinuousClock.now + .seconds(10)
            while !isCancelled(), ContinuousClock.now < limit {
                usleep(1000)
            }
            canceled.signal()
            event.yield(isCancelled() ? "canceled" : "never canceled")
            return 0
        }
        let controller = MenuBarController(model: model, client: client)
        controller.reveal(bluetooth)
        var next = events.makeAsyncIterator()
        #expect(await next.next() == "searching")
        switch ending {
        case "sleep":
            controller.sleep()
        case "quit":
            controller.quit()
        default:
            controller.reveal(battery)
        }
        // Without giving up the main actor: the press must not get away while that is busy.
        let isCanceledAtOnce = { canceled.wait(timeout: .now() + 1) == .success }
        #expect(isCanceledAtOnce())
        #expect(await next.next() == "canceled")
        controller.quit()
    }

    /// Presses of `identifiers` that never answer, not even to a cancellation, until released.
    private final class HungPresses: @unchecked Sendable {
        private let gate = NSCondition()
        private var isHeld = true
        private var started = 0
        private var pressDeadline: ContinuousClock.Instant?
        private var others = 0
        /// For each press that ended, whether it was told not to press anything any more.
        private var wereCanceled: [Bool] = []

        var startedCount: Int {
            gate.withLock { started }
        }

        var ended: [Bool] {
            gate.withLock { wereCanceled }
        }

        var deadline: ContinuousClock.Instant? {
            gate.withLock { pressDeadline }
        }

        /// Presses of other items, which don't hang.
        var otherCount: Int {
            gate.withLock { others }
        }

        func pressOther() {
            gate.withLock { others += 1 }
        }

        func press(_ deadline: ContinuousClock.Instant, _ isCancelled: () -> Bool) {
            gate.withLock {
                started += 1
                pressDeadline = deadline
                let limit = Date(timeIntervalSinceNow: 10)
                while isHeld, gate.wait(until: limit) {}
                wereCanceled.append(isCancelled())
            }
        }

        func release() {
            gate.withLock {
                isHeld = false
                gate.broadcast()
            }
        }
    }

    /// A controller hiding Bluetooth whose presses of it hang; Battery's press is found at once.
    private func hangingController(
        _ suite: String
    ) async throws -> (MenuBarController, FakeMenuBarAgent, Fake, HungPresses, bluetooth: MenuBarItem, battery: MenuBarItem) {
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: bluetooth)
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        var client = agent.client()
        let hung = HungPresses()
        let slow = bluetooth.systemIdentifiers
        client.press = { _, identifiers, deadline, isCancelled in
            if identifiers == slow {
                hung.press(deadline, isCancelled)
            } else {
                hung.pressOther()
            }
            return 4242
        }
        let controller = MenuBarController(model: model, client: client)
        let fake = Fake()
        fake.attach(to: controller)
        controller.revealPress = nil
        await controller.refresh()
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding)
        return (controller, agent, fake, hung, bluetooth, battery)
    }

    @Test func aPressThatHangsEndsItsHoldAndItsLateAnswerIsDropped() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, fake, hung, bluetooth, _) = try await hangingController(suite)
        defer { hung.release() }
        controller.reveal(bluetooth)
        await waitUntil { hung.startedCount == 1 }
        #expect(controller.revealingForTesting == bluetooth.id)
        await waitUntil(within: .seconds(8)) { controller.revealingForTesting == nil }
        #expect(controller.revealingForTesting == nil, "the item hides again with the press still out")
        #expect(MenuBarController.pressAnswerGrace == .milliseconds(500))
        #expect(try #require(hung.deadline) + .milliseconds(500) <= .now, "but not before the grace time is over")
        #expect(hung.ended.isEmpty)

        hung.release()
        await waitUntil { !hung.ended.isEmpty }
        #expect(hung.ended == [true], "and that press may press nothing any more")
        #expect(await pollingStopped(fake))
        #expect(fake.polls == 0, "nobody waits for a menu it opened")
        #expect(controller.revealingForTesting == nil)
        await waitUntil { agent.isHiding && controller.isHidingSettled }
        #expect(agent.isHiding && controller.isHidingSettled)
        controller.quit()
    }

    /// A press that began in time takes 0.25 s to return once the menu is open.
    @Test func aPressThatAnswersWithinTheGraceTimeCounts() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let model = SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
        model.setHidden(true, for: bluetooth)
        let agent = FakeMenuBarAgent([FakeMenuBarAgent.complete])
        agent.confirmsActivations = true
        var client = agent.client()
        client.press = { _, _, deadline, _ in
            while ContinuousClock.now < deadline + .milliseconds(250) {
                usleep(5000)
            }
            return 4242
        }
        let controller = MenuBarController(model: model, client: client)
        let fake = Fake()
        fake.attach(to: controller)
        controller.revealPress = nil
        await controller.refresh()
        controller.reveal(bluetooth)
        await waitUntil(within: .seconds(8)) { fake.polls > 0 }
        #expect(fake.polls > 0, "its menu is waited for")
        #expect(controller.revealingForTesting == bluetooth.id)
        controller.quit()
    }

    /// Hung presses share a queue with the reads, so one over the limit isn't made.
    @Test func aPressOverTheLimitPressesNothingAndFails() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, fake, hung, bluetooth, battery) = try await hangingController(suite)
        defer { hung.release() }
        for count in 1...4 {
            controller.reveal(bluetooth)
            await waitUntil { hung.startedCount == count }
            try #require(hung.startedCount == count)
        }
        controller.reveal(battery)
        #expect(controller.revealingForTesting == battery.id)
        await waitUntil(within: .seconds(8)) { controller.revealingForTesting == nil }
        #expect(controller.revealingForTesting == nil, "given up on")
        #expect(hung.otherCount == 0, "and never pressed")
        #expect(fake.polls == 0)
        let reads = agent.count("read")
        await controller.refresh()
        #expect(agent.count("read") > reads, "reads go on")
        await waitUntil { agent.isHiding }
        #expect(agent.isHiding)

        // Once they return, items can be pressed again.
        hung.release()
        await waitUntil { hung.ended.count == 4 }
        controller.reveal(battery)
        await waitUntil { fake.polls > 0 }
        #expect(hung.otherCount == 1)
        #expect(fake.polls > 0)
        controller.quit()
    }

    /// One, and as many as may hang with a place left for the next.
    @Test(arguments: [1, 3])
    func hungPressesDoNotHoldUpTheNextReveal(_ presses: Int) async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, _, fake, hung, bluetooth, battery) = try await hangingController(suite)
        defer { hung.release() }
        for count in 1...presses {
            controller.reveal(bluetooth)
            await waitUntil { hung.startedCount == count }
            try #require(hung.startedCount == count)
        }
        controller.reveal(battery)
        await waitUntil { fake.polls > 0 }
        #expect(fake.polls > 0, "the next item was pressed, and its menu is waited for")
        #expect(controller.revealingForTesting == battery.id)
        #expect(hung.ended.isEmpty, "with the others still hung")
        controller.quit()
    }

    @Test func quitEndsTheHold() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, fake, bluetooth) = try await holding(suite)
        controller.quit()
        #expect(controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake))
        #expect(agent.isShowingEverything)
        // Nothing is pressed or held after quit.
        controller.reveal(bluetooth)
        #expect(controller.revealingForTesting == nil)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(fake.presses == 1)
    }

    @Test func aPauseEndsTheHold() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, fake, _) = try await holding(suite)
        agent.camera.isRunning = true
        await controller.refresh()
        #expect(controller.isPausedForCamera, "the pause still says why items show")
        #expect(controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake))
        #expect(fake.presses == 1)
        controller.quit()
    }

    @Test func showAllEndsTheHold() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, fake, bluetooth) = try await holding(suite)
        model.setHidden(false, for: bluetooth)
        controller.synchronize()
        #expect(agent.isShowingEverything)
        #expect(controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake))
        #expect(fake.presses == 1)
        controller.quit()
    }

    @Test func aClickWhileHidingIsPausedPressesOnceAndHoldsNothing() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, _, fake, bluetooth) = try await controller(suite, cameraInUse: true)
        #expect(controller.isPausedForCamera)
        #expect(agent.isShowingEverything)
        controller.reveal(bluetooth)
        #expect(controller.revealingForTesting == nil, "the item shows anyway, so nothing holds it")
        await waitUntil { fake.presses == 1 }
        try? await Task.sleep(for: .milliseconds(450))
        #expect(fake.presses == 1, "the click opens the item, once")
        #expect(fake.polls == 0, "nothing waits or polls")
        #expect(agent.isShowingEverything)
        controller.quit()
    }

    @Test func aClickWithNothingToHidePressesOnceAndHoldsNothing() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, agent, model, fake, bluetooth) = try await controller(suite)
        model.setHidden(false, for: bluetooth)
        controller.synchronize()
        #expect(agent.isShowingEverything)
        controller.reveal(bluetooth)
        #expect(controller.revealingForTesting == nil)
        await waitUntil { fake.presses == 1 }
        try? await Task.sleep(for: .milliseconds(450))
        #expect(fake.presses == 1)
        #expect(fake.polls == 0)
        controller.quit()
    }

    @Test func revealingWhileAsleepPressesNothing() async throws {
        let (_, suite) = ScratchDefaults.make(label: "MenuBar")
        defer { ScratchDefaults.destroy(suite) }
        let (controller, _, _, fake, bluetooth) = try await holding(suite)
        controller.sleep()
        controller.reveal(bluetooth)
        #expect(controller.revealingForTesting == nil)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(fake.presses == 1)
        controller.quit()
    }
}
