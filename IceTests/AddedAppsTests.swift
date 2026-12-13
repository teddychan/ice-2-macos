//
//  AddedAppsTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// Apps added in Settings ("Add App…") hide whenever they open, also before Ice sees them.
struct AddedAppsTests {
    private let gemini = ResolvedApp(
        bundle: "com.google.GeminiMacOS",
        name: "Gemini",
        path: "/Applications/Gemini.app",
        helpers: ["com.google.GeminiAppLauncher"]
    )
    private let dropbox = MenuBarItem(id: "bundle:com.getdropbox.dropbox", name: "Dropbox")!

    // MARK: Adding

    @Test func addingAnAppListsItWhileItIsNotRunning() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox])

        settings.add(gemini, as: .hide)

        let listed = settings.listedItems(discovered: [dropbox])
        #expect(listed.map(\.id) == [dropbox.id, "bundle:com.google.GeminiMacOS"])
        #expect(listed.last?.name == "Gemini")
        #expect(listed.last?.appPath == "/Applications/Gemini.app")
        #expect(settings.visibility(of: "bundle:com.google.GeminiMacOS") == .hide)
    }

    @Test func theAppAndItsHelpersAreHiddenTogether() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        #expect(settings.hidden == ["bundle:com.google.GeminiMacOS", "bundle:com.google.GeminiAppLauncher"])

        settings.setVisibility(.invisible, for: "bundle:com.google.GeminiMacOS")
        #expect(settings.visibility(of: "bundle:com.google.GeminiAppLauncher") == .invisible)

        settings.setVisibility(.show, for: "bundle:com.google.GeminiMacOS")
        #expect(settings.hidden.isEmpty)
        #expect(settings.invisible.isEmpty)
    }

    @Test func addingIgnoresTheDefaultForNewItems() {
        var settings = IceSettings()
        settings.hideNewItems = true

        settings.add(gemini, as: .invisible)

        #expect(settings.visibility(of: "bundle:com.google.GeminiMacOS") == .invisible)
    }

    @Test func iceItselfCanNotBeAdded() {
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: "com.dragonapp.ice.debug", name: "Ice 2 Debug", path: "/tmp/Ice 2 Debug.app", helpers: []), as: .hide)

        #expect(settings.addedApps.isEmpty)
        #expect(settings.hidden.isEmpty)
        #expect(settings.order.isEmpty)
    }

    @Test func anAppAlreadyListedKeepsItsPlace() {
        var settings = IceSettings()
        let main = MenuBarItem(id: "bundle:com.google.GeminiMacOS", name: "Gemini")!
        settings.merge(discovered: [main, dropbox])

        settings.add(gemini, as: .hide)

        #expect(settings.order == [main.id, dropbox.id])
    }

    @Test func aHelperIceAlreadyListedBecomesTheAppsRow() {
        var settings = IceSettings()
        let helper = MenuBarItem(id: "bundle:com.google.GeminiAppLauncher", name: "GeminiAppLauncher")!
        settings.merge(discovered: [dropbox, helper])

        settings.add(gemini, as: .hide)

        #expect(settings.order == [dropbox.id, "bundle:com.google.GeminiMacOS"])
        let listed = settings.listedItems(discovered: [dropbox, helper])
        #expect(listed.map(\.id) == [dropbox.id, "bundle:com.google.GeminiMacOS"])
        #expect(listed.last?.name == "Gemini")
    }

    @Test func aHelperOnScreenIsTheAddedAppsItemAndNeverANewOne() {
        var settings = IceSettings()
        settings.hideNewItems = true
        settings.add(gemini, as: .show)
        let helper = MenuBarItem(id: "bundle:com.google.GeminiAppLauncher", name: "GeminiAppLauncher")!

        settings.merge(discovered: [helper])

        #expect(settings.order == ["bundle:com.google.GeminiMacOS"])
        #expect(settings.hidden.isEmpty, "the helper isn't a new item, so the default doesn't hide it")
        #expect(settings.names["bundle:com.google.GeminiMacOS"] == "Gemini")
        #expect(settings.addedApps["com.google.GeminiMacOS"]?.iconBundle == "com.google.GeminiAppLauncher")
    }

    // MARK: Removing

    @Test func removeTakesTheAppOutOfTheListAndOutOfHiding() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        settings.removeAddedApp("com.google.GeminiMacOS")

        #expect(settings.addedApps.isEmpty)
        #expect(settings.hidden.isEmpty)
        #expect(settings.listedItems(discovered: []).isEmpty)
    }

    @Test func aRemovedAppOnScreenStaysWhereItWasAndIsNotNew() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox])
        settings.add(gemini, as: .hide)
        settings.hideNewItems = true
        settings.removeAddedApp("com.google.GeminiMacOS")
        let main = MenuBarItem(id: "bundle:com.google.GeminiMacOS", name: "Gemini")!

        settings.merge(discovered: [dropbox, main])

        #expect(settings.order == [dropbox.id, main.id])
        #expect(!settings.isHidden(main.id))
    }

    @Test func anAddedAppSetToShowStaysListed() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        settings.setVisibility(.show, for: "bundle:com.google.GeminiMacOS")

        #expect(settings.listedItems(discovered: []).map(\.id) == ["bundle:com.google.GeminiMacOS"])
    }

    // MARK: Locate

    @Test func locatingTheSameAppUpdatesItsPathAndHelpers() {
        var settings = IceSettings()
        settings.add(gemini, as: .invisible)
        let moved = ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: "/Users/me/Apps/Gemini.app", helpers: ["com.google.GeminiUpdater"])

        settings.relocate(gemini.bundle, to: moved)

        #expect(settings.addedApps[gemini.bundle]?.path == "/Users/me/Apps/Gemini.app")
        #expect(settings.isHidden("bundle:com.google.GeminiUpdater"))
        #expect(settings.visibility(of: "bundle:com.google.GeminiMacOS") == .invisible)
    }

    @Test func locatingAnotherAppTakesTheOldOnesPlaceAndChoice() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox])
        settings.add(gemini, as: .hide)
        settings.merge(discovered: [dropbox, MenuBarItem(id: "bundle:eu.exelban.Stats", name: "Stats")!])
        let other = ResolvedApp(bundle: "com.synology.drive", name: "Synology Drive", path: "/Applications/Synology Drive Client.app", helpers: [])

        settings.relocate(gemini.bundle, to: other)

        #expect(settings.addedApps.keys.sorted() == ["com.synology.drive"])
        #expect(settings.order == [dropbox.id, "bundle:com.synology.drive", "bundle:com.google.GeminiMacOS", "bundle:eu.exelban.Stats"])
        #expect(settings.hidden == ["bundle:com.synology.drive"])
    }

    // MARK: Helpers launched later

    @Test func aHelperLaunchedFromInsideTheAppJoinsIt() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        let adopted = settings.adoptHelpers(running: [
            RunningApp(bundle: "com.google.GeminiUpdater", path: "/Applications/Gemini.app/Contents/Library/Updater.app", name: "Updater"),
            RunningApp(bundle: "com.other.App", path: "/Applications/Gemini Other.app", name: "Other"),
        ])

        #expect(adopted)
        #expect(settings.addedApps[gemini.bundle]?.helpers == ["com.google.GeminiAppLauncher", "com.google.GeminiUpdater"])
        #expect(settings.isHidden("bundle:com.google.GeminiUpdater"))
        #expect(!settings.isHidden("bundle:com.other.App"))
        let again = settings.adoptHelpers(running: [
            RunningApp(bundle: "com.google.GeminiUpdater", path: "/Applications/Gemini.app/Contents/Library/Updater.app", name: "Updater"),
        ])
        #expect(!again, "an adopted helper joins once")
    }

    @Test func iceIsNeverAdoptedAsAHelper() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        settings.adoptHelpers(running: [RunningApp(bundle: "com.dragonapp.ice", path: "/Applications/Gemini.app/Contents/Ice 2.app", name: "Ice 2")])

        #expect(settings.addedApps[gemini.bundle]?.helpers == ["com.google.GeminiAppLauncher"])
    }

    @Test func anOlderBuildsShowIsCarriedToTheHelpers() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        // An older build sets the app alone to Show.
        settings.hidden.remove("bundle:com.google.GeminiMacOS")

        settings.syncAddedApps()

        #expect(settings.hidden.isEmpty)
    }

    // MARK: Hiding

    @Test func hidingAnAddedAppKeepsItsHelperOutOfTheAllowList() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        let configuration = HidingPolicy.configuration(
            hidden: settings.hidden,
            runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher", "com.getdropbox.dropbox"]
        )

        #expect(configuration?.bundles == ["com.dragonapp.ice", "com.dragonapp.ice.debug", "com.getdropbox.dropbox"])
    }

    @Test func anAddedAppThatIsNotRunningTakesNoAssertion() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        #expect(HidingPolicy.configuration(hidden: settings.hidden, runningBundles: ["com.getdropbox.dropbox"]) == nil)
    }

    // MARK: Ice Bar

    @Test func theIceBarListsAnAddedAppWhileOnlyItsHelperRuns() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        #expect(settings.iceBarItems(discovered: [], runningBundles: ["com.google.GeminiAppLauncher"]).map(\.id) == ["bundle:com.google.GeminiMacOS"])
        #expect(settings.iceBarItems(discovered: [], runningBundles: []).isEmpty)
    }

    @Test func theIceBarOpensTheBundleThatDrawsTheIcon() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        let item = settings.listedItems(discovered: [])[0]

        #expect(settings.revealTarget(for: item, runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"]).id == "bundle:com.google.GeminiAppLauncher")
        #expect(settings.revealTarget(for: item, runningBundles: ["com.google.GeminiMacOS"]).id == item.id)

        settings.addedApps[gemini.bundle]?.iconBundle = "com.google.GeminiMacOS"
        #expect(settings.revealTarget(for: item, runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"]).id == item.id)
        #expect(settings.revealTarget(for: dropbox, runningBundles: ["com.getdropbox.dropbox"]) == dropbox)
    }

    @Test func anAppMacOSKeysByNameIsMarkedInTheIceBar() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        settings.recordAppsMacOSHides(learned: ["com.google.GeminiAppLauncher": "1"])

        #expect(settings.isKeyedByName(MenuBarItem(id: "bundle:com.google.GeminiMacOS", name: "")!))
        #expect(!settings.isKeyedByName(dropbox))
        #expect(!settings.isKeyedByName(MenuBarItem(id: "system:6", name: "")!))
    }

    // MARK: Storage

    @Test func addedAppsRoundTripThroughTheStore() {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        settings.addedApps[gemini.bundle]?.iconBundle = "com.google.GeminiAppLauncher"

        store.save(settings)

        #expect(store.load() == settings)
    }

    @Test func settingsFromBeforeAddedAppsLoadWithNone() {
        let (defaults, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(#"{"hidden":["system:6"],"order":["system:6"]}"#.utf8), forKey: "settings.v1")

        let loaded = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load()

        #expect(loaded.addedApps.isEmpty)
        #expect(loaded.hidden == ["system:6"])
    }
}

/// Reading an app picked in Finder: its identifier, name and helper apps.
struct AppResolverTests {
    /// A throwaway folder that holds fake app bundles.
    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("IceTests-AppResolver-\(UUID().uuidString)")

        init() {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: url)
        }

        @discardableResult
        func app(_ path: String, bundle: String?, name: String? = nil) -> URL {
            let app = url.appendingPathComponent(path)
            let contents = app.appendingPathComponent("Contents")
            try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            var info: [String: Any] = [:]
            info["CFBundleIdentifier"] = bundle
            info["CFBundleName"] = name
            let data = try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try? data?.write(to: contents.appendingPathComponent("Info.plist"))
            return app
        }
    }

    @Test func findsHelpersInEveryHelperFolderTwoLevelsDeep() {
        let folder = Folder()
        let app = folder.app("Gemini.app", bundle: "com.google.GeminiMacOS", name: "Gemini")
        folder.app("Gemini.app/Contents/Helpers/GeminiAppLauncher.app", bundle: "com.google.GeminiAppLauncher")
        folder.app("Gemini.app/Contents/Library/LoginItems/Login.app", bundle: "com.google.GeminiLogin")
        folder.app("Gemini.app/Contents/MacOS/Agent.app", bundle: "com.google.GeminiAgent")
        folder.app("Gemini.app/Contents/Applications/Tool.app", bundle: "com.google.GeminiTool")
        folder.app("Gemini.app/Contents/Helpers/GeminiAppLauncher.app/Contents/Helpers/Deep.app", bundle: "com.google.GeminiDeep")
        folder.app(
            "Gemini.app/Contents/Helpers/GeminiAppLauncher.app/Contents/Helpers/Deep.app/Contents/Helpers/TooDeep.app",
            bundle: "com.google.GeminiTooDeep"
        )
        folder.app("Gemini.app/Contents/Resources/NotAHelper.app", bundle: "com.google.GeminiResource")

        let resolved = AppResolver.resolve(app)

        #expect(resolved?.bundle == "com.google.GeminiMacOS")
        #expect(resolved?.name == "Gemini")
        #expect(resolved?.helpers == [
            "com.google.GeminiAgent", "com.google.GeminiAppLauncher", "com.google.GeminiDeep",
            "com.google.GeminiLogin", "com.google.GeminiTool",
        ])
    }

    @Test func aLinkOutOfTheAppIsNotFollowed() throws {
        let folder = Folder()
        let app = folder.app("Gemini.app", bundle: "com.google.GeminiMacOS")
        let outside = folder.app("Other.app", bundle: "com.other.App")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: helpers.appendingPathComponent("Other.app"), withDestinationURL: outside)

        #expect(AppResolver.resolve(app)?.helpers == [])
    }

    @Test func runningAppsInsideTheAppFolderAreHelpers() {
        let folder = Folder()
        let app = folder.app("Synology Drive.app", bundle: "com.synology.drive")

        let resolved = AppResolver.resolve(app, running: [
            RunningApp(bundle: "com.synology.cloud-drive-ui", path: app.path + "/Contents/Resources/ui.app", name: "ui"),
            RunningApp(bundle: "com.synology.other", path: app.path + " Other.app", name: "other"),
            RunningApp(bundle: "com.dragonapp.ice", path: app.path + "/Contents/Ice 2.app", name: "Ice 2"),
        ])

        #expect(resolved?.helpers == ["com.synology.cloud-drive-ui"])
    }

    @Test func aFolderWithoutABundleIdentifierIsNoApp() {
        let folder = Folder()
        #expect(AppResolver.resolve(folder.app("Broken.app", bundle: nil)) == nil)
        #expect(AppResolver.resolve(folder.url.appendingPathComponent("Missing.app")) == nil)
    }

    @Test func theNameFallsBackToTheFileName() {
        let folder = Folder()
        #expect(AppResolver.resolve(folder.app("Plain.app", bundle: "com.example.plain"))?.name == "Plain")
    }

    @Test func aHelpersParentIsTheOutermostApp() {
        #expect(AppResolver.parentApp(of: "/Applications/Gemini.app/Contents/Helpers/GeminiAppLauncher.app") == "/Applications/Gemini.app")
        #expect(AppResolver.parentApp(of: "/Applications/Gemini.app") == nil)
        #expect(AppResolver.isInside("/Applications/Gemini.app/Contents/x.app", app: "/Applications/Gemini.app/"))
        #expect(!AppResolver.isInside("/Applications/Gemini.app", app: "/Applications/Gemini.app"))
    }
}

/// The running apps the Add App sheet lists, and their order.
struct AddAppCandidateTests {
    @Test func seenAppsComeFirstThenAppsWithNoDockIconThenTheRest() {
        let running = [
            RunningApp(bundle: "com.example.zebra", path: "/Applications/Zebra.app", name: "Zebra", hasDockIcon: true),
            RunningApp(bundle: "com.apple.Safari", path: "/Applications/Safari.app", name: "Safari", hasDockIcon: true),
            RunningApp(bundle: "com.example.agent", path: "/Applications/Agent.app", name: "Agent"),
            RunningApp(bundle: "com.example.seen", path: "/Applications/Seen.app", name: "Seen", hasDockIcon: true),
            RunningApp(bundle: "com.example.apple", path: "/Applications/Apple.app", name: "Apple", hasDockIcon: true),
            RunningApp(bundle: "com.dragonapp.ice", path: "/Applications/Ice 2.app", name: "Ice 2"),
            RunningApp(bundle: "com.example.added", path: "/Applications/Added.app", name: "Added"),
            RunningApp(bundle: "com.example.agent", path: "/Applications/Agent.app", name: "Agent"),
        ]

        let list = AddAppCandidate.list(
            running: running,
            seenWithIcon: ["com.example.seen"],
            added: ["com.example.added"],
            parentName: { _ in nil }
        )

        #expect(list.map(\.app.name) == ["Seen", "Agent", "Ice 2", "Apple", "Zebra"])
        #expect(list.map(\.isIce) == [false, false, true, false, false])
    }

    @Test func aHelperNamesItsParentApp() {
        let list = AddAppCandidate.list(
            running: [RunningApp(bundle: "com.google.GeminiAppLauncher", path: "/nowhere/Gemini.app/Contents/Helpers/GeminiAppLauncher.app", name: "GeminiAppLauncher")],
            seenWithIcon: [],
            added: []
        )

        #expect(list.first?.parentName == "Gemini")
    }
}

/// What an added app's row says under its name.
@MainActor
struct AddedAppStatusTests {
    private func model(_ suite: String) throws -> SettingsModel {
        SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
    }

    @Test func anAppThatIsNowhereIsNotFound() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(ResolvedApp(bundle: "com.example.gone.\(UUID().uuidString)", name: "Gone", path: "/nowhere/Gone.app", helpers: []), as: .hide)
        let item = try #require(model.listedItems.first)

        #expect(model.isAdded(item))
        #expect(model.addedAppStatus(item) == .notFound)
    }

    @Test func anAppOnDiskThatIsNotRunningAppliesWhenItOpens() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("IceTests-Status-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try model(suite)
        model.add(ResolvedApp(bundle: "com.example.quit.\(UUID().uuidString)", name: "Quit", path: folder.path, helpers: []), as: .hide)
        let item = try #require(model.listedItems.first)

        #expect(model.addedAppStatus(item) == .notRunning)
    }

    @Test func removeIsSavedAndOnlyAddedRowsHaveIt() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(ResolvedApp(bundle: "com.example.app", name: "App", path: "/nowhere/App.app", helpers: ["com.example.helper"]), as: .hide)
        let item = try #require(model.listedItems.first)
        let wifi = try #require(MenuBarItem(id: "system:6", name: ""))

        model.removeAddedApp(item)

        #expect(!model.isAdded(wifi))
        #expect(model.listedItems.isEmpty)
        #expect(try self.model(suite).settings.addedApps.isEmpty)
        #expect(try self.model(suite).settings.hidden.isEmpty)
    }
}
