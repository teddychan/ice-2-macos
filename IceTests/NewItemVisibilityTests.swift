//
//  NewItemVisibilityTests.swift
//  Ice
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

@MainActor
struct NewItemVisibilityTests {
    @Test func storedDefaultHidesOnlyNewItems() {
        let (defaults, suite) = ScratchDefaults.make(label: "NewItems")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(#"{"hideNewItems":true,"hidden":["system:1"],"order":["system:1","system:6"]}"#.utf8), forKey: "settings.v1")
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var settings = store.load()
        let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!
        let app = MenuBarItem(id: "bundle:com.example.new", name: "New")!

        settings.merge(discovered: [wifi, app])

        #expect(settings.hidden == ["system:1", app.id])
        settings.setHidden(false, for: app.id)
        store.save(settings)
        var restored = store.load()
        restored.merge(discovered: [])
        restored.merge(discovered: [app, wifi, MenuBarItem(id: "system:0", name: "Battery")!])
        #expect(restored.hidden == ["system:1", "system:0"])
    }

    @Test func oldSettingsKeepTheirChoicesAndShowNewItems() {
        let (defaults, suite) = ScratchDefaults.make(label: "OldSettings")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(#"{"launchAtLogin":true,"showInMenuBar":false,"hidden":["system:6"],"order":["system:6"],"names":{},"language":"zh-Hans"}"#.utf8), forKey: "settings.v1")
        var settings = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()
        settings.merge(discovered: [MenuBarItem(id: "system:1", name: "Bluetooth")!])
        #expect(settings.launchAtLogin)
        #expect(!settings.showInMenuBar)
        #expect(settings.language == "zh-Hans")
        #expect(settings.hidden == ["system:6"])
        #expect(settings.order == ["system:6", "system:1"])
    }

    @Test func newItemDefaultIsSavedAndOnlyDiscoveryChangesVisibility() {
        let (_, suite) = ScratchDefaults.make(label: "NewItemDefault")
        defer { ScratchDefaults.destroy(suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!
        let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
        model.update(discovered: [wifi])
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.hideNewItems = true
        #expect(changes == 0)
        model.update(discovered: [wifi, bluetooth])
        #expect(!model.isHidden(wifi))
        #expect(model.isHidden(bluetooth))
        #expect(changes == 1)

        let restored = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        #expect(restored.hideNewItems)
        restored.hideNewItems = false
        let battery = MenuBarItem(id: "system:0", name: "Battery")!
        restored.update(discovered: [wifi, bluetooth, battery])
        #expect(restored.isHidden(bluetooth))
        #expect(!restored.isHidden(battery))
        #expect(!SettingsModel(suiteName: suite, legacyDefaults: defaults).hideNewItems)
    }

    /// Ice can learn that macOS drops an app's icon before discovery ever ordered it (a restored
    /// backup, say). That app is new too, so it takes the default, and set to Hide it is hidden
    /// rather than pausing all hiding.
    @Test func anAppLearnedBeforeItsFirstSnapshotTakesTheDefault() {
        let bundle = "com.example.unverified"
        let id = "bundle:\(bundle)"
        let build = "1.0 (1) abcd"
        var settings = IceSettings()
        settings.hideNewItems = true

        settings.recordAppsMacOSHides(learned: [bundle: build])
        #expect(settings.order == [id])
        #expect(settings.isHidden(id))
        let pausing = settings.appsThatPauseHiding(runningBuilds: [bundle: build])
        #expect(pausing.isEmpty)
        let hiding = HidingPolicy.configuration(hidden: settings.hidden, runningBundles: [bundle], pausingFor: pausing)
        #expect(hiding != nil && !(hiding?.bundles.contains(bundle) ?? true), "Ice hides it")

        // Its first snapshot finds it already ordered: still hidden, still listed once.
        settings.merge(discovered: [MenuBarItem(id: id, name: "Unverified")!])
        #expect(settings.order == [id])
        #expect(settings.isHidden(id))

        // With Show, the learned app shows and pauses hiding as before.
        var shown = IceSettings()
        shown.recordAppsMacOSHides(learned: [bundle: build])
        #expect(!shown.isHidden(id))
        #expect(shown.appsThatPauseHiding(runningBuilds: [bundle: build]) == [bundle])
    }

    /// Ice is never one of its own items: learning it (which the detector already refuses)
    /// neither orders nor hides it, whatever the default.
    @Test func learningIceItselfNeitherOrdersNorHidesIt() {
        var settings = IceSettings()
        settings.hideNewItems = true

        settings.recordAppsMacOSHides(learned: ["com.dragonapp.ice": "3.2.0 1 aa", "com.dragonapp.ice.debug": "3.2.0 1 bb"])

        #expect(settings.order.isEmpty)
        #expect(settings.hidden.isEmpty)
        #expect(settings.appsMacOSHides.isEmpty)
    }

    /// An item that quits and comes back is not new: it keeps its choice, whatever the default
    /// says now, both for an item first found under Show and one a learned app ordered.
    @Test func aReturningItemKeepsItsState() {
        let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!
        let app = MenuBarItem(id: "bundle:com.example.app", name: "App")!
        var settings = IceSettings()
        settings.merge(discovered: [wifi, app])
        settings.hideNewItems = true
        settings.recordAppsMacOSHides(learned: ["com.example.app": "1.0"])

        settings.merge(discovered: [])
        settings.merge(discovered: [wifi, app])
        #expect(settings.hidden.isEmpty)
        #expect(settings.order == [wifi.id, app.id])

        settings.hideNewItems = false
        settings.setHidden(true, for: wifi.id)
        settings.merge(discovered: [])
        settings.merge(discovered: [wifi])
        #expect(settings.hidden == [wifi.id])
    }

    /// Changing the default in Settings touches no item, so the menu bar doesn't change either.
    @Test func changingTheDefaultLeavesExistingItemsAlone() {
        let (_, suite) = ScratchDefaults.make(label: "ChangeDefault")
        defer { ScratchDefaults.destroy(suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!
        let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
        model.update(discovered: [wifi, bluetooth])
        model.setHidden(true, for: bluetooth)
        model.recordAppsMacOSHides(learned: ["com.example.unverified": "1.0"], forgotten: [])
        let before = model.settings
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.hideNewItems = true
        model.hideNewItems = false
        model.hideNewItems = true

        #expect(changes == 0)
        #expect(model.settings.hidden == before.hidden)
        #expect(model.settings.order == before.order)
        #expect(model.settings.appsMacOSHides == before.appsMacOSHides)
    }
}
