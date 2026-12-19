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
        let folder = TestAppFolder()
        let app = folder.app("Gemini.app", bundle: gemini.bundle)
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: app.path, helpers: gemini.helpers), as: .hide)
        let updater = RunningApp(bundle: "com.google.GeminiUpdater", path: app.path + "/Contents/Library/Updater.app", name: "Updater")
        let running = [updater, RunningApp(bundle: "com.other.App", path: app.path + " Other.app", name: "Other")]

        let adopted = settings.adopt(AppResolver.adoptions(running: running, addedApps: settings.addedApps))

        #expect(adopted)
        #expect(settings.addedApps[gemini.bundle]?.helpers == ["com.google.GeminiAppLauncher", "com.google.GeminiUpdater"])
        #expect(settings.isHidden("bundle:com.google.GeminiUpdater"))
        #expect(!settings.isHidden("bundle:com.other.App"))
        let again = settings.adopt(AppResolver.adoptions(running: [updater], addedApps: settings.addedApps))
        #expect(!again, "an adopted helper joins once")
    }

    @Test func iceAndAppleAppsAreNeverAdoptedAsHelpers() {
        let folder = TestAppFolder()
        let app = folder.app("Gemini.app", bundle: gemini.bundle)
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: app.path, helpers: []), as: .hide)

        let adoptions = AppResolver.adoptions(running: [
            RunningApp(bundle: "com.dragonapp.ice", path: app.path + "/Contents/Ice 2.app", name: "Ice 2"),
            RunningApp(bundle: "com.apple.Safari", path: app.path + "/Contents/Safari.app", name: "Safari"),
        ], addedApps: settings.addedApps)
        settings.adopt(["com.google.GeminiMacOS": ["com.apple.Safari", "com.dragonapp.ice.debug"]])

        #expect(adoptions.isEmpty)
        #expect(settings.addedApps[gemini.bundle]?.helpers == [])
    }

    /// Finding 2: a different app now at the saved path is not the added app, so running apps
    /// inside it are not adopted.
    @Test func noHelperIsAdoptedFromAnAppThatReplacedTheAddedOne() {
        let folder = TestAppFolder()
        let app = folder.app("Gemini.app", bundle: "com.other.Replacement")
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: app.path, helpers: []), as: .hide)

        let adoptions = AppResolver.adoptions(
            running: [RunningApp(bundle: "com.other.Helper", path: app.path + "/Contents/Helpers/H.app", name: "H")],
            addedApps: settings.addedApps
        )

        #expect(adoptions.isEmpty)
    }

    /// Finding 2: a running path whose text lies inside the app but which resolves outside it
    /// (through a link in the app) is not adopted.
    @Test func aRunningPathThroughALinkOutOfTheAppIsNotAdopted() throws {
        let folder = TestAppFolder()
        let app = folder.app("Gemini.app", bundle: gemini.bundle)
        let outside = folder.url.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: app.appendingPathComponent("Contents/Out"), withDestinationURL: outside)
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: app.path, helpers: []), as: .hide)

        let adoptions = AppResolver.adoptions(
            running: [RunningApp(bundle: "com.other.Helper", path: app.path + "/Contents/Out/H.app", name: "H")],
            addedApps: settings.addedApps
        )

        #expect(adoptions.isEmpty)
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

    @Test func anInvisibleHelperStaysOutOfTheBarAcrossCameraPauseAndNewLaunch() throws {
        var settings = IceSettings()
        settings.add(gemini, as: .invisible)
        let helper = "com.google.GeminiAppLauncher"
        let running: Set<String> = [helper, "com.example.new"]
        #expect(HidingPolicy.configuration(hidden: settings.hidden, runningBundles: running, cameraInUse: true) == nil)
        let resumed = try #require(HidingPolicy.configuration(hidden: settings.hidden, runningBundles: running))
        #expect(!resumed.bundles.contains(helper))
        #expect(resumed.bundles.contains("com.example.new"))
        #expect(settings.iceBarItems(discovered: [], runningBundles: running).isEmpty)
        settings.setVisibility(.hide, for: "bundle:\(gemini.bundle)")
        #expect(settings.iceBarItems(discovered: [], runningBundles: running).map(\.bundleIdentifier) == [gemini.bundle])
    }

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

        let both: Set<String> = ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"]

        // No evidence: the app itself when it runs, else its one running helper.
        #expect(settings.revealTarget(for: item, runningBundles: both).id == item.id)
        #expect(settings.revealTarget(for: item, runningBundles: ["com.google.GeminiAppLauncher"]).id == "bundle:com.google.GeminiAppLauncher")

        // The bundle seen drawing the icon wins while it runs.
        settings.addedApps[gemini.bundle]?.iconBundle = "com.google.GeminiAppLauncher"
        #expect(settings.revealTarget(for: item, runningBundles: both).id == "bundle:com.google.GeminiAppLauncher")
        #expect(settings.revealTarget(for: item, runningBundles: ["com.google.GeminiMacOS"]).id == item.id)
        #expect(settings.revealTarget(for: dropbox, runningBundles: ["com.getdropbox.dropbox"]) == dropbox)
    }

    /// Finding 6: with two running helpers and no evidence, none is guessed.
    @Test func twoRunningHelpersWithNoEvidenceNameNoOwner() {
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: gemini.path, helpers: ["com.a.One", "com.a.Two"]), as: .hide)
        let item = settings.listedItems(discovered: [])[0]
        settings.recordAppsMacOSHides(learned: ["com.a.Two": "1"])

        #expect(settings.iconOwner(of: item, runningBundles: ["com.a.One"]) == "com.a.One")
        settings.recordAppsMacOSHides(learned: [:], forgotten: ["com.a.Two"])
        #expect(settings.iconOwner(of: item, runningBundles: ["com.a.One", "com.a.Two"]) == nil)
        #expect(settings.revealTarget(for: item, runningBundles: ["com.a.One", "com.a.Two"]) == item)
    }

    @Test func anAppMacOSKeysByNameIsMarkedInTheIceBar() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        settings.recordAppsMacOSHides(learned: ["com.google.GeminiAppLauncher": "1"])
        let item = MenuBarItem(id: "bundle:com.google.GeminiMacOS", name: "")!

        #expect(settings.isKeyedByName(item, runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"]))
        #expect(!settings.isKeyedByName(dropbox, runningBundles: ["com.getdropbox.dropbox"]))
        #expect(!settings.isKeyedByName(MenuBarItem(id: "system:6", name: "")!, runningBundles: []))
    }

    /// Finding 6: the caption follows the bundle that draws the icon, not any sibling Ice
    /// learned. Here the app itself draws it, and a helper that isn't running was learned.
    @Test func aLearnedSiblingDoesNotCaptionTheAppThatDrawsTheIcon() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)
        settings.recordAppsMacOSHides(learned: ["com.google.GeminiAppLauncher": "1"])
        settings.addedApps[gemini.bundle]?.iconBundle = "com.google.GeminiMacOS"
        let item = MenuBarItem(id: "bundle:com.google.GeminiMacOS", name: "")!

        #expect(!settings.isKeyedByName(item, runningBundles: ["com.google.GeminiMacOS"]))
        #expect(!settings.isKeyedByName(item, runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"]))
    }

    // MARK: Eligibility

    /// Finding 1: Apple's apps can't be added, by any way in.
    @Test func appleAppsAreNeverAdded() {
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app", helpers: []), as: .hide)

        #expect(settings.addedApps.isEmpty)
        #expect(settings.hidden.isEmpty)
        #expect(settings.order.isEmpty)
        #expect(AddedAppEligibility(bundle: "com.apple.Safari") == .apple)
        #expect(AddedAppEligibility(bundle: "com.apple.MenuBarAgent") == .apple)
        #expect(AddedAppEligibility(bundle: "com.dragonapp.ice.debug") == .ice)
        #expect(AddedAppEligibility(bundle: "com.google.GeminiMacOS") == .eligible)
    }

    /// Finding 1: Locate… to an Apple app changes nothing, and the old row stays.
    @Test func locatingAnAppleAppLeavesTheRowAsItWas() {
        var settings = IceSettings()
        settings.add(gemini, as: .invisible)
        let before = settings

        settings.relocate(gemini.bundle, to: ResolvedApp(bundle: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app", helpers: []))
        settings.relocate(gemini.bundle, to: ResolvedApp(bundle: "com.dragonapp.ice", name: "Ice 2", path: "/Applications/Ice 2.app", helpers: []))

        #expect(settings == before)
    }

    /// Finding 1: an Apple helper in the picked app is never taken.
    @Test func appleHelpersAreNotTaken() {
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: gemini.bundle, name: "Gemini", path: gemini.path, helpers: ["com.apple.Helper", "com.google.GeminiAppLauncher"]), as: .hide)

        #expect(settings.addedApps[gemini.bundle]?.helpers == ["com.google.GeminiAppLauncher"])
        #expect(!settings.isHidden("bundle:com.apple.Helper"))
    }

    // MARK: Helper added before its app

    /// Finding 4: a helper added on its own, then its app: the helper becomes part of the app,
    /// with no rule of its own left behind.
    @Test func aHelperAddedBeforeItsAppJoinsIt() {
        var settings = IceSettings()
        settings.add(ResolvedApp(bundle: "com.google.GeminiAppLauncher", name: "Launcher", path: "/Applications/Gemini.app/Contents/Helpers/GeminiAppLauncher.app", helpers: ["com.google.GeminiDeep"]), as: .invisible)

        settings.add(gemini, as: .hide)

        #expect(settings.addedApps.keys.sorted() == [gemini.bundle])
        #expect(settings.addedApps[gemini.bundle]?.helpers == ["com.google.GeminiAppLauncher", "com.google.GeminiDeep"])
        #expect(settings.order == ["bundle:com.google.GeminiMacOS"])
        #expect(settings.visibility(of: "bundle:com.google.GeminiAppLauncher") == .hide)
        #expect(settings.listedItems(discovered: []).map(\.id) == ["bundle:com.google.GeminiMacOS"])

        settings.setVisibility(.show, for: "bundle:com.google.GeminiMacOS")
        #expect(settings.hidden.isEmpty, "every rule is reachable from the app's row")
    }

    /// Finding 4: picking a helper of an app already added sets that app's choice.
    @Test func addingAHelperOfAnAddedAppSetsTheAppsChoice() {
        var settings = IceSettings()
        settings.add(gemini, as: .hide)

        settings.add(ResolvedApp(bundle: "com.google.GeminiAppLauncher", name: "Launcher", path: "/x", helpers: []), as: .invisible)

        #expect(settings.addedApps.keys.sorted() == [gemini.bundle])
        #expect(settings.visibility(of: "bundle:com.google.GeminiMacOS") == .invisible)
        #expect(settings.visibility(of: "bundle:com.google.GeminiAppLauncher") == .invisible)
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

/// A throwaway folder that holds fake app bundles.
final class TestAppFolder {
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

/// Reading an app picked in Finder: its identifier, name and helper apps.
struct AppResolverTests {
    private typealias Folder = TestAppFolder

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

    /// Finding 2: a helper folder that is a link to a folder outside the app is not listed.
    @Test func aLinkedHelperFolderOutsideTheAppIsNotListed() throws {
        let folder = Folder()
        let app = folder.app("Gemini.app", bundle: "com.google.GeminiMacOS")
        folder.app("Elsewhere/Outside.app", bundle: "com.other.Outside")
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("Contents/Helpers"),
            withDestinationURL: folder.url.appendingPathComponent("Elsewhere")
        )

        #expect(AppResolver.resolve(app)?.helpers == [])
    }

    /// Finding 2: an Info.plist that links out of the app is not read, for the app or a helper.
    @Test func aLinkedInfoPlistOutsideTheAppIsNotRead() throws {
        let folder = Folder()
        let outside = folder.app("Outside.app", bundle: "com.other.Outside")
        let outsidePlist = outside.appendingPathComponent("Contents/Info.plist")
        let app = folder.url.appendingPathComponent("Linked.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: app.appendingPathComponent("Contents/Info.plist"), withDestinationURL: outsidePlist)
        let host = folder.app("Host.app", bundle: "com.example.host")
        let helper = host.appendingPathComponent("Contents/Helpers/H.app/Contents")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: helper.appendingPathComponent("Info.plist"), withDestinationURL: outsidePlist)

        #expect(AppResolver.resolve(app) == nil)
        #expect(AppResolver.resolve(host)?.helpers == [])
    }

    /// Finding 3: an Info.plist that isn't a regular file of a sane size is not read.
    @Test func anOversizedOrIrregularInfoPlistIsNotRead() throws {
        let folder = Folder()
        let big = folder.url.appendingPathComponent("Big.app/Contents")
        try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true)
        try Data(count: AppResolver.maxInfoSize + 1).write(to: big.appendingPathComponent("Info.plist"))
        let odd = folder.url.appendingPathComponent("Odd.app/Contents/Info.plist")
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)

        #expect(AppResolver.resolve(folder.url.appendingPathComponent("Big.app")) == nil)
        #expect(AppResolver.resolve(folder.url.appendingPathComponent("Odd.app")) == nil)
    }

    /// Finding 3: the walk reads a bounded number of entries per folder and of helpers.
    @Test func theWalkIsBounded() throws {
        let folder = Folder()
        let app = folder.app("Big.app", bundle: "com.example.big")
        for index in 0..<(AppResolver.maxHelpers + 10) {
            folder.app("Big.app/Contents/Helpers/H\(index).app", bundle: "com.example.h\(index)")
        }

        let helpers = try #require(AppResolver.resolve(app)?.helpers)

        #expect(helpers.count == AppResolver.maxHelpers)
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
    @Test @MainActor func theSheetStartsOnHideAndExplainsRefusedPicks() {
        #expect(AddAppSheet.defaultVisibility == .hide)
        withEnglish {
            #expect(AddAppSheet.refusal(for: "com.apple.Safari") == "Ice 2 doesn't hide Apple's apps.")
            for id in ["com.dragonapp.ice", "com.dragonapp.ice.debug"] {
                #expect(AddAppSheet.refusal(for: id) == "Ice 2 can't hide itself.")
            }
            #expect(AddAppSheet.refusal(for: "com.dragonapp.iceberg") == nil)
        }
    }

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

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Finding 3: the row reads no disk; the check off the main actor says the app is gone.
    @Test func anAppThatIsNowhereIsNotFoundOnceTheDiskCheckRan() async throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        let bundle = "com.example.gone.\(UUID().uuidString)"
        model.add(ResolvedApp(bundle: bundle, name: "Gone", path: "/nowhere/Gone.app", helpers: []), as: .hide)
        let item = try #require(model.listedItems.first)

        #expect(model.isAdded(item))
        await waitUntil { model.missingAddedApps.contains(bundle) }
        #expect(model.addedAppStatus(item) == .notFound)
    }

    @Test func anAppOnDiskThatIsNotRunningAppliesWhenItOpens() async throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let folder = TestAppFolder()
        let bundle = "com.example.quit.\(UUID().uuidString)"
        let app = folder.app("Quit.app", bundle: bundle)
        let model = try model(suite)
        model.add(ResolvedApp(bundle: bundle, name: "Quit", path: app.path, helpers: []), as: .hide)
        let item = try #require(model.listedItems.first)

        await waitUntil { model.presentAddedPaths.contains(app.path) }
        #expect(model.presentAddedPaths.contains(app.path))
        #expect(model.addedAppStatus(item) == .notRunning)
    }

    /// Finding 2: a different app now at the saved path doesn't count as the added app.
    @Test func anotherAppAtTheSavedPathIsNotFound() async throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let folder = TestAppFolder()
        let app = folder.app("Replaced.app", bundle: "com.example.someoneElse")
        let bundle = "com.example.replaced.\(UUID().uuidString)"
        let model = try model(suite)
        model.add(ResolvedApp(bundle: bundle, name: "Replaced", path: app.path, helpers: []), as: .hide)
        let item = try #require(model.listedItems.first)

        await waitUntil { model.missingAddedApps.contains(bundle) }
        #expect(model.addedAppStatus(item) == .notFound)
    }

    /// Finding 5: a learned helper of an added app is shown, paused for and forgotten from the
    /// app's row, since the helper has no row of its own.
    @Test func aLearnedHelperIsForgottenFromItsAppsRow() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        let helper = "com.example.learnedHelper"
        model.add(ResolvedApp(bundle: "com.example.parent", name: "Parent", path: "/nowhere/Parent.app", helpers: [helper]), as: .show)
        model.recordAppsMacOSHides(learned: [helper: "1"], forgotten: [])
        model.setPausedFor([helper])
        let rows = model.listedItems
        let item = try #require(rows.first)

        #expect(rows.map(\.id) == ["bundle:com.example.parent"], "the helper has no row of its own")
        #expect(model.isAppMacOSHides(item))
        #expect(model.isPausingHiding(item))
        #expect(model.isHiddenByMacOS(item))
        #expect(model.forgetTargets(for: item).map(\.id) == ["bundle:\(helper)"])
    }

    @Test func deleteOnlyRemovesTheSelectedAddedRow() throws {
        let (_, suite) = ScratchDefaults.make(label: "Delete")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        for name in ["First", "Second"] {
            let app = ResolvedApp(bundle: "com.example.\(name)", name: name, path: "/nowhere/\(name).app", helpers: [])
            model.add(app, as: .invisible)
        }
        let first = try #require(model.listedItems.first { $0.bundleIdentifier == "com.example.First" })
        let system = try #require(MenuBarItem(id: "system:6", name: ""))
        model.removeAddedApp(system)
        #expect(model.settings.addedApps.count == 2)
        model.removeAddedApp(first)
        model.removeAddedApp(first)
        let saved = try self.model(suite).settings
        #expect(Array(saved.addedApps.keys) == ["com.example.Second"])
        #expect(saved.isHidden("bundle:com.example.Second"))
        #expect(!saved.isHidden(first.id))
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

/// Round 2, finding 1: the Add App sheet keeps one request; a slow one never lands after Cancel
/// or after a later pick, and it adds with the visibility chosen when Add was clicked.
@MainActor
struct AddAppRequestTests {
    /// A resolve that finishes only when the test says so.
    private final class Gate: @unchecked Sendable {
        private var continuation: CheckedContinuation<Void, Never>?
        private var opened = false
        private let lock = NSLock()

        func wait() async {
            await withCheckedContinuation { continuation in
                lock.lock()
                if opened {
                    lock.unlock()
                    continuation.resume()
                } else {
                    self.continuation = continuation
                    lock.unlock()
                }
            }
        }

        func open() {
            lock.lock()
            opened = true
            let continuation = continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume()
        }
    }

    private nonisolated static func app(_ bundle: String) -> ResolvedApp {
        ResolvedApp(bundle: bundle, name: bundle, path: "/nowhere/\(bundle).app", helpers: [])
    }

    private func settle() async {
        for _ in 0..<20 {
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(50))
    }

    @Test func aSlowAddAfterCancelNeverLands() async {
        let request = AddAppRequest()
        let gate = Gate()
        var committed: [ResolvedApp] = []

        request.start(resolve: { await gate.wait(); return Self.app("com.example.slow") }, commit: { committed.append($0) })
        request.cancel()
        gate.open()
        await settle()

        #expect(committed.isEmpty)
    }

    @Test func aSlowAddAfterASecondPickNeverLands() async {
        let request = AddAppRequest()
        let first = Gate()
        let second = Gate()
        var committed: [String] = []

        request.start(resolve: { await first.wait(); return Self.app("com.example.older") }, commit: { committed.append($0.bundle) })
        request.start(resolve: { await second.wait(); return Self.app("com.example.newer") }, commit: { committed.append($0.bundle) })
        second.open()
        await settle()
        first.open()
        await settle()

        #expect(committed == ["com.example.newer"])
    }

    @Test func aCurrentRequestLands() async {
        let request = AddAppRequest()
        var committed: [String] = []

        request.start(resolve: { Self.app("com.example.app") }, commit: { committed.append($0.bundle) })
        await settle()

        #expect(committed == ["com.example.app"])
    }

    /// A request ends once: after its commit, or when resolving finds no app.
    @Test func aRequestEndsOnceAfterItsCommitOrWithNoApp() async {
        let request = AddAppRequest()
        var log: [String] = []

        request.start(resolve: { Self.app("com.example.app") }, commit: { log.append("commit \($0.bundle)") }, onEnd: { log.append("end") })
        await settle()
        request.start(resolve: { nil }, commit: { log.append("commit \($0.bundle)") }, onEnd: { log.append("end none") })
        await settle()
        request.cancel()

        #expect(log == ["commit com.example.app", "end", "end none"])
    }

    /// Cancel (or the sheet closing) ends a request at once, while its resolve is stalled; the
    /// resolve finishing later commits nothing and doesn't end it again.
    @Test func cancelEndsAStalledRequestAtOnce() async {
        let request = AddAppRequest()
        let gate = Gate()
        var log: [String] = []

        request.start(resolve: { await gate.wait(); return Self.app("com.example.stalled") }, commit: { log.append("commit \($0.bundle)") }, onEnd: { log.append("end") })
        await settle()
        #expect(log.isEmpty)
        request.cancel()
        #expect(log == ["end"])
        gate.open()
        await settle()

        #expect(log == ["end"])
    }

    /// A later pick ends the stalled one before it starts.
    @Test func aLaterPickEndsAStalledOneAtOnce() async {
        let request = AddAppRequest()
        let gate = Gate()
        var log: [String] = []

        request.start(resolve: { await gate.wait(); return Self.app("com.example.older") }, commit: { log.append("commit \($0.bundle)") }, onEnd: { log.append("end older") })
        request.start(resolve: { Self.app("com.example.newer") }, commit: { log.append("commit \($0.bundle)") }, onEnd: { log.append("end newer") })
        await settle()
        gate.open()
        await settle()

        #expect(log == ["end older", "commit com.example.newer", "end newer"])
    }

    #if DEBUG
    /// A Debug Add App route whose pick is stalled resolving moves on when the sheet closes:
    /// the queue advances, and the resolve finishing later commits nothing.
    @Test func closingTheSheetReleasesADebugRouteStalledResolving() async {
        let requests = DebugAddAppRequests()
        let request = AddAppRequest()
        let gate = Gate()
        let log = Lines()
        let sheet = Task { @MainActor in
            // Stands in for the sheet: takes the pick and starts its Add, which stalls.
            guard await DebugLaunchRoute.wait(timeout: .seconds(5), until: { requests.pick != nil }), let pick = requests.pick else {
                return
            }
            requests.pick = nil
            request.start(
                resolve: { await gate.wait(); return Self.app("com.example.stalled") },
                commit: { log.all.append("commit \($0.bundle)") },
                onEnd: { requests.end(pick) }
            )
            log.started = true
        }
        defer { sheet.cancel() }
        let queue = DebugRouteQueue { route in
            switch route {
            case let .addApp(path, visibility):
                let pick = DebugAddAppRequests.Pick(url: URL(fileURLWithPath: path), visibility: visibility)
                let taken = await requests.submit(pick, timeout: .seconds(5))
                log.all.append("taken \(taken)")
            default:
                log.all.append("next route")
            }
        }

        queue.enqueue(.addApp(path: "/Volumes/Stalled/App.app", visibility: .hide))
        queue.enqueue(.openIceBar)
        let started = await DebugLaunchRoute.wait(timeout: .seconds(5)) { log.started }
        #expect(started)
        await settle()
        #expect(log.all.isEmpty, "the route waits while the pick is resolving")
        request.cancel()   // the sheet closes
        let advanced = await DebugLaunchRoute.wait(timeout: .seconds(5)) { !queue.isRunning }
        #expect(advanced)
        gate.open()
        await settle()

        #expect(log.all == ["taken true", "next route"])
    }

    @MainActor
    private final class Lines {
        var all: [String] = []
        var started = false
    }
    #endif
}

/// Round 2, findings 2 and 3: pending Locate and adoption work apply only to the row they
/// started on, and adding an app keeps the icon owner Ice already saw.
@MainActor
struct AddedRowGenerationTests {
    private let launcher = MenuBarItem(id: "bundle:com.google.GeminiAppLauncher", name: "GeminiAppLauncher")!

    private func model(_ suite: String) throws -> SettingsModel {
        SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
    }

    private func gemini(_ path: String = "/nowhere/Gemini.app") -> ResolvedApp {
        ResolvedApp(bundle: "com.google.GeminiMacOS", name: "Gemini", path: path, helpers: ["com.google.GeminiAppLauncher"])
    }

    @Test func anOlderLocateNeverOverwritesANewerOne() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(gemini(), as: .hide)
        let item = try #require(model.listedItems.first)

        // The older one finishes last.
        let older = try #require(model.beginLocate(item))
        let newer = try #require(model.beginLocate(item))
        model.finishLocate(newer, with: gemini("/new/Gemini.app"))
        model.finishLocate(older, with: gemini("/old/Gemini.app"))
        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.path == "/new/Gemini.app")

        // The older one finishes first.
        let first = try #require(model.beginLocate(item))
        let second = try #require(model.beginLocate(item))
        model.finishLocate(first, with: gemini("/first/Gemini.app"))
        model.finishLocate(second, with: gemini("/second/Gemini.app"))
        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.path == "/second/Gemini.app")
    }

    @Test func aLocateStartedBeforeRemoveNeverAddsTheAppBack() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(gemini(), as: .hide)
        let item = try #require(model.listedItems.first)

        let pending = try #require(model.beginLocate(item))
        model.removeAddedApp(item)
        model.finishLocate(pending, with: gemini("/moved/Gemini.app"))

        #expect(model.settings.addedApps.isEmpty)
        #expect(model.settings.hidden.isEmpty)
    }

    @Test func anAdoptionFromBeforeLocateIsDroppedAndOneFromAfterApplies() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(gemini("/old/Gemini.app"), as: .hide)
        let item = try #require(model.listedItems.first)

        // Adoption started, then Locate, then the adoption finishes.
        let stale = model.adoptionSnapshot()
        let locate = try #require(model.beginLocate(item))
        model.finishLocate(locate, with: gemini("/new/Gemini.app"))
        model.applyAdoptions(["com.google.GeminiMacOS": ["com.old.Helper"]], from: stale)
        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.helpers == ["com.google.GeminiAppLauncher"])
        #expect(!model.settings.isHidden("bundle:com.old.Helper"))

        // Locate first, then an adoption started after it: that one applies.
        let fresh = model.adoptionSnapshot()
        model.applyAdoptions(["com.google.GeminiMacOS": ["com.new.Helper"]], from: fresh)
        #expect(model.settings.isHidden("bundle:com.new.Helper"))
    }

    @Test func anAdoptionFromBeforeRemoveNeverAttachesToTheAppAddedAgain() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(gemini(), as: .hide)
        let item = try #require(model.listedItems.first)

        let stale = model.adoptionSnapshot()
        model.removeAddedApp(item)
        model.applyAdoptions(["com.google.GeminiMacOS": ["com.old.Helper"]], from: stale)
        #expect(model.settings.addedApps.isEmpty, "Remove wins")

        // Added again at the same path: still a newer row than the snapshot saw.
        model.add(gemini(), as: .hide)
        model.applyAdoptions(["com.google.GeminiMacOS": ["com.old.Helper"]], from: stale)
        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.helpers == ["com.google.GeminiAppLauncher"])
        #expect(!model.settings.isHidden("bundle:com.old.Helper"))
    }

    @Test func addingAnAppKeepsTheIconOwnerIceAlreadySaw() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        // The launcher was on screen before its app was added.
        model.update(discovered: [launcher])

        model.add(gemini(), as: .hide)
        let item = try #require(model.listedItems.first)

        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.iconBundle == "com.google.GeminiAppLauncher")
        // Hidden now, so later reads no longer see it; reveal still opens the launcher.
        model.update(discovered: [])
        let target = model.settings.revealTarget(for: item, runningBundles: ["com.google.GeminiMacOS", "com.google.GeminiAppLauncher"])
        #expect(target.id == launcher.id)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Round 3: a helper that launched inside the app, outside the scanned helper folders, after
    /// the resolve's running-apps snapshot and before Add commits, joins the app right after Add.
    @Test func aHelperLaunchedWhileAddResolvedJoinsRightAfterAdd() async throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let folder = TestAppFolder()
        let app = folder.app("Synology Drive.app", bundle: "com.synology.drive")
        let model = try model(suite)
        // What the resolve saw: nothing running inside the app yet.
        let resolved = try #require(AppResolver.resolve(app, running: []))
        // The helper launches now, before the commit.
        let helper = RunningApp(bundle: "com.synology.cloud-drive-ui", path: app.path + "/Contents/Resources/ui.app", name: "ui")
        model.currentRunningApps = { [helper] }

        model.add(resolved, as: .hide)

        await waitUntil { model.settings.isHidden("bundle:com.synology.cloud-drive-ui") }
        #expect(model.settings.addedApps["com.synology.drive"]?.helpers == ["com.synology.cloud-drive-ui"])
        #expect(model.settings.isHidden("bundle:com.synology.cloud-drive-ui"))
    }

    /// Round 3: the same for Locate…, at the app's new place.
    @Test func aHelperLaunchedWhileLocateResolvedJoinsRightAfterLocate() async throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let folder = TestAppFolder()
        let moved = folder.app("Moved/Synology Drive.app", bundle: "com.synology.drive")
        let model = try model(suite)
        model.currentRunningApps = { [] }
        model.add(ResolvedApp(bundle: "com.synology.drive", name: "Synology Drive", path: "/nowhere/Synology Drive.app", helpers: []), as: .invisible)
        let item = try #require(model.listedItems.first)
        let claim = try #require(model.beginLocate(item))
        let resolved = try #require(AppResolver.resolve(moved, running: []))
        let helper = RunningApp(bundle: "com.synology.cloud-drive-ui", path: moved.path + "/Contents/Resources/ui.app", name: "ui")
        model.currentRunningApps = { [helper] }

        model.finishLocate(claim, with: resolved)

        await waitUntil { model.settings.isHidden("bundle:com.synology.cloud-drive-ui") }
        #expect(model.settings.addedApps["com.synology.drive"]?.helpers == ["com.synology.cloud-drive-ui"])
        #expect(model.settings.visibility(of: "bundle:com.synology.cloud-drive-ui") == .invisible)
    }

    @Test func adoptingAHelperOnScreenMakesItTheIconOwner() throws {
        let (_, suite) = ScratchDefaults.make(label: "AddedApps")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        model.add(ResolvedApp(bundle: "com.google.GeminiMacOS", name: "Gemini", path: "/nowhere/Gemini.app", helpers: []), as: .hide)
        model.update(discovered: [launcher])

        model.applyAdoptions(["com.google.GeminiMacOS": ["com.google.GeminiAppLauncher"]], from: model.adoptionSnapshot())

        #expect(model.settings.addedApps["com.google.GeminiMacOS"]?.iconBundle == "com.google.GeminiAppLauncher")
    }
}
