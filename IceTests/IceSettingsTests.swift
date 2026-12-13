//
//  IceSettingsTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// ``IceSettings`` is every setting Ice has, stored as one value. A backup restored from an
/// older build holds fewer keys, so a value missing some keys must still load, keeping what it
/// has and taking defaults for the rest.
struct IceSettingsTests {
    @Test func freshSettingsShowEverythingAndDoNotLaunchAtLogin() {
        let settings = IceSettings()
        #expect(!settings.launchAtLogin)
        #expect(settings.showInMenuBar)
        #expect(settings.hidden.isEmpty)
        #expect(settings.order.isEmpty)
    }

    @Test func aStoredValueMissingKeysKeepsWhatItHas() throws {
        let (defaults, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(#"{"launchAtLogin":true}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.launchAtLogin)
        #expect(loaded.hidden.isEmpty)
        #expect(loaded.order.isEmpty)
    }

    @Test func aStoredValueWithoutShowInMenuBarShowsTheIcon() throws {
        let (defaults, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        // What a 3.0.0 build before this setting saved: no `showInMenuBar` key at all.
        defaults.set(Data(#"{"launchAtLogin":false,"hidden":["system:6"],"order":["system:6"]}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.showInMenuBar)
        #expect(loaded.hidden == ["system:6"], "the stored keys survive the missing one")
    }

    @Test func settingsRoundTripThroughTheStore() {
        let (_, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var settings = IceSettings()
        settings.hidden = ["bundle:com.getdropbox.dropbox", "system:1"]
        settings.order = ["bundle:com.getdropbox.dropbox", "system:1", "system:6"]
        settings.names = ["bundle:com.getdropbox.dropbox": "Dropbox"]
        settings.showInMenuBar = false

        store.save(settings)

        #expect(store.load() == settings)
    }

    /// A backup is the stored value, so what round-trips through the store is what a backup keeps.
    @Test func invisibleItemsRoundTripThroughTheStore() {
        let (_, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var settings = IceSettings()
        settings.setVisibility(.invisible, for: "bundle:com.getdropbox.dropbox")
        settings.setVisibility(.hide, for: "system:1")

        store.save(settings)
        let loaded = store.load()

        #expect(loaded == settings)
        #expect(loaded.visibility(of: "bundle:com.getdropbox.dropbox") == .invisible)
        #expect(loaded.visibility(of: "system:1") == .hide)
        #expect(loaded.visibility(of: "system:6") == .show)
    }

    @Test func aBackupFromBeforeInvisibleLoadsHiddenItemsAsHide() {
        let (defaults, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        // What 3.2.0 saved: no `invisible` key at all.
        defaults.set(Data(#"{"hidden":["system:6"],"order":["system:6"]}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.visibility(of: "system:6") == .hide)
        #expect(loaded.invisible.isEmpty)
    }

    @Test func anInvisibleIdThatIsNoLongerHiddenReadsAsShow() {
        let (defaults, suite) = ScratchDefaults.make(label: "IceSettings")
        defer { ScratchDefaults.destroy(suite) }
        // An older build set the item to Show, which clears only `hidden`.
        defaults.set(Data(#"{"hidden":[],"invisible":["system:6"],"order":["system:6"]}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.visibility(of: "system:6") == .show)
        #expect(!loaded.isHidden("system:6"))
    }
}

/// "Show in menu bar" is saved like every other setting, and the Ice icon follows each change.
@MainActor
struct ShowInMenuBarTests {
    @Test func turningTheIconOffIsSavedAndReported() {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        var reported = [Bool]()
        model.onShowInMenuBarChange = { reported.append(model.showInMenuBar) }

        model.showInMenuBar = false
        model.showInMenuBar = false

        #expect(reported == [false], "only a real change is reported")
        #expect(!SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!).showInMenuBar)
    }
}
