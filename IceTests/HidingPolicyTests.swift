//
//  HidingPolicyTests.swift
//  IceTests
//

import DragonKit
import Foundation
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
            runningBefore: pids.filter { running.contains($0.key) },
            runningAfter: pids.filter { running.contains($0.key) },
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
        learned: Set<String> = []
    ) -> MacOSHiddenApps.Observation {
        MacOSHiddenApps.Observation(
            onScreen: onScreen,
            isComplete: isComplete,
            hiding: hiding,
            runningBefore: running,
            runningAfter: runningAfter ?? running,
            hidden: ["bundle:\(dropbox)"],
            learned: learned,
            settled: Set(running.values)
        )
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
        #expect(apps.suspects == [unverified: pid])

        let after = apps.record(observation(onScreen: [unverified: pid, stats: 700, dropbox: 600], hiding: .nothing))

        #expect(after.learn == [unverified: pid])
        #expect(apps.suspects.isEmpty)
    }

    @Test func aSuspectWhoseIconStaysAwayIsClearedNotLearned() {
        var apps = MacOSHiddenApps()
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))

        // It turned its own icon off: the pause brought nothing back.
        let after = apps.record(observation(onScreen: [stats: 700], hiding: .nothing))

        #expect(after.learn.isEmpty)
        #expect(apps.cleared.contains(pid))
        _ = apps.record(observation(onScreen: [unverified: pid, stats: 700], hiding: .nothing))
        _ = apps.record(observation(onScreen: [stats: 700], hiding: allowed))
        #expect(apps.suspects.isEmpty, "a cleared process is never suspected again")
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
        #expect(apps.suspects == [unverified: pid])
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
        #expect(apps.suspects == [unverified: pid])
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
        apps.clear(pid)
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

        settings.recordAppsMacOSHides(learned: [:], forgotten: [unverified])
        #expect(settings.appsMacOSHides.isEmpty)
    }
}
