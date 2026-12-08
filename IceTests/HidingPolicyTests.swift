//
//  HidingPolicyTests.swift
//  IceTests
//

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

/// macOS drops an unverified app's icon under any assertion, also one created while Ice already
/// held it, so the only way to keep that icon is to hold none while the app runs. Ice learns
/// such an app the first time its icon goes missing while Ice hides, remembers it, and by
/// default takes no assertion while it runs (issue 572).
struct PauseForAppsMacOSHidesTests {
    private let unverified = "com.example.unverified"
    private let dropbox = "com.getdropbox.dropbox"
    private let stats = "eu.exelban.Stats"

    @Test func theDefaultPausesHidingForAppsMacOSHides() {
        #expect(IceSettings().pausesHidingForAppsMacOSHides)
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

    @Test func anAppWhoseIconWentMissingWhileIceHidPausesHiding() {
        var apps = MacOSHiddenApps()
        apps.record(onScreen: [unverified, stats], concealing: false, running: [unverified, stats, dropbox], hidden: [])
        apps.record(onScreen: [stats], concealing: true, running: [unverified, stats, dropbox], hidden: ["bundle:\(dropbox)"])
        var settings = IceSettings()
        settings.hidden = ["bundle:\(dropbox)"]

        settings.recordAppsMacOSHides(dropped: apps.bundles, shownWhileHiding: [stats])

        #expect(settings.appsMacOSHides == [unverified])
        #expect(HidingPolicy.configuration(
            hidden: settings.hidden,
            runningBundles: [unverified, stats, dropbox],
            pausingFor: settings.appsThatPauseHiding
        ) == nil)
    }

    @Test func turningThePauseOffKeepsHiding() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified]
        settings.pausesHidingForAppsMacOSHides = false
        #expect(settings.appsThatPauseHiding.isEmpty)
    }

    @Test func anAppSetToHideNeverPausesHiding() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified]
        settings.hidden = ["bundle:\(unverified)"]
        #expect(settings.appsThatPauseHiding.isEmpty)
    }

    @Test func anAppShownUnderAnAssertionIsForgotten() {
        var settings = IceSettings()
        settings.appsMacOSHides = [unverified, stats]
        settings.recordAppsMacOSHides(dropped: [], shownWhileHiding: [stats])
        #expect(settings.appsMacOSHides == [unverified])
    }
}
