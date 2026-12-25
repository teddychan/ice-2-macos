//
//  ProfileMenuTests.swift
//  IceTests
//

import AppKit
import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// The menu a right-click on the Ice icon opens: what it lists, and what choosing a profile does.
@MainActor
final class ProfileMenuTests {
    private let normal = Profile.normalID
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!

    private let defaults: UserDefaults
    private let suite: String
    private var closedIceBar = 0

    private let standard = DragonAppMenu.Config(
        appName: "Ice 2", onAbout: {}, onSettings: {}, onCheckForUpdates: {}
    )

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfileMenu")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    /// Normal is on and hides Wi-Fi. Work hides Sound.
    private func model(hasWork: Bool = true) -> SettingsModel {
        let order = [sound.id, wifi.id]
        var profiles = [Profile(id: normal, name: "Normal", set: ProfileSet(hidden: [wifi.id], order: order))]
        if hasWork {
            profiles.append(Profile(id: "work", name: "Work", set: ProfileSet(hidden: [sound.id], order: order)))
        }
        let book = ProfileBook(revision: 1, profiles: profiles, choice: .profile(normal), active: normal)
        ProfileStorage(suiteName: suite).save(book, settings: IceSettings())
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        model.onHandChoice = { [weak self] in self?.closedIceBar += 1 }
        return model
    }

    /// The menu as a right-click opens it now, in English.
    private func menu(_ model: SettingsModel) -> NSMenu {
        withEnglish {
            let menu = NSMenu()
            menu.items = IceMenu.items(model: model, standard: standard)
            return menu
        }
    }

    /// Clicks the item called `title`.
    private func click(_ title: String, in menu: NSMenu) throws {
        let index = menu.indexOfItem(withTitle: title)
        try #require(index >= 0, "the menu has no such item")
        menu.performActionForItem(at: index)
    }

    /// What each line of the menu reads; a separator is "-".
    private func lines(_ items: [NSMenuItem]) -> [String] {
        items.map { $0.isSeparatorItem ? "-" : $0.title }
    }

    @Test func withNoProfilesTheMenuIsExactlyTheStandardItems() {
        let items = menu(model(hasWork: false)).items

        #expect(lines(items) == ["About Ice 2", "Check for Updates…", "Settings…", "-", "Quit Ice 2"])
        let expected = withEnglish { DragonAppMenu.items(standard) }
        #expect(lines(items) == lines(expected))
        #expect(items.map(\.keyEquivalent) == expected.map(\.keyEquivalent))
        #expect(items.map { $0.image == nil } == expected.map { $0.image == nil })
        #expect(items.allSatisfy { !$0.isSectionHeader && $0.state == .off && $0.subtitle == nil })
    }

    @Test func theProfilesAreAboveTheStandardItemsWithoutShortcuts() {
        let items = menu(model()).items

        #expect(lines(items) == [
            "Profiles", "Default", "Work", "-",
            "About Ice 2", "Check for Updates…", "Settings…", "-", "Quit Ice 2",
        ])
        #expect(items.map(\.isSectionHeader) == [true] + Array(repeating: false, count: 8))
        #expect(items.prefix(4).allSatisfy { $0.keyEquivalent.isEmpty })
        #expect(items.filter { $0.state == .on }.map(\.title) == ["Default"])
        #expect(items.allSatisfy { $0.subtitle == nil }, "nobody has chosen yet")
    }

    @Test func choosingAnotherProfileTurnsItOnByHandAndClosesTheIceBar() throws {
        let model = model()

        try click("Work", in: menu(model))

        #expect(model.book.active == "work")
        #expect(model.book.choice == .profile("work"))
        #expect(model.settings.hidden == [sound.id])
        #expect(closedIceBar == 1)
        let items = menu(model).items
        #expect(items.filter { $0.state == .on }.map(\.title) == ["Work"])
        #expect(items.prefix(3).map(\.subtitle) == [nil, nil, "Chosen by you"])
    }

    @Test func c4ChoosingTheProfileThatIsOnChangesNoChoice() throws {
        let model = model()
        let before = model.book.profiles
        var hidingChanges = 0
        model.onHiddenChange = { hidingChanges += 1 }

        try click("Default", in: menu(model))

        #expect(model.book.active == normal)
        #expect(model.book.profiles == before)
        #expect(model.settings.hidden == [wifi.id])
        #expect(hidingChanges == 0)
        #expect(model.book.hasChosenByHand)
        #expect(closedIceBar == 1)
        #expect(menu(model).items.prefix(3).map(\.subtitle) == [nil, "Chosen by you", nil])
    }

    /// A test build shows the item, too. There it only opens the Updates pane.
    @Test func checkForUpdatesInATestBuildOnlyOpensThePane() {
        let updates = UpdatesManager()
        var opened = 0
        updates.showUpdatesPane = { opened += 1 }
        #expect(UpdatesManager.updatingIsDisabled, "the tests run in the Debug app")
        updates.checkForUpdates()
        #expect(opened == 1)
    }

    /// Also one started straight from Xcode, which no script has stamped.
    @Test func aDebugBuildSaysSoByItself() {
        #expect(DragonAbout.isDebugBuild())
    }
}
