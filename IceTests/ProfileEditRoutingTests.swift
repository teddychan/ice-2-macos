//
//  ProfileEditRoutingTests.swift
//  IceTests
//

import SwiftUI
import Testing
@testable import Ice_2

/// Rule E1: a change made in General or the Ice Bar is for the profile whose rows were on screen,
/// even when another profile was turned on just before the click landed.
@MainActor
final class ProfileEditRoutingTests {
    private let normal = Profile.normalID
    private let battery = MenuBarItem(id: "system:0", name: "Battery")!
    private let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!

    private let defaults: UserDefaults
    private let suite: String

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfileEditRouting")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    /// Work hides Battery, Sound and Wi-Fi. Normal hides Battery, Bluetooth and Wi-Fi. Both start
    /// in the order Battery, Bluetooth, Sound, Wi-Fi, and all four were found on screen.
    private func model(on active: Profile.ID) -> SettingsModel {
        let order = [battery.id, bluetooth.id, sound.id, wifi.id]
        let book = ProfileBook(
            revision: 1,
            profiles: [
                Profile(id: normal, name: "Normal", set: ProfileSet(hidden: [battery.id, bluetooth.id, wifi.id], order: order)),
                Profile(id: "work", name: "Work", set: ProfileSet(hidden: [battery.id, sound.id, wifi.id], order: order)),
            ],
            choice: .profile(active),
            active: active
        )
        ProfileStorage(suiteName: suite).save(book, settings: IceSettings())
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        model.update(discovered: [battery, bluetooth, sound, wifi])
        return model
    }

    /// Only Normal, which hides Battery, Bluetooth and Wi-Fi.
    private func modelWithNormalAlone() -> SettingsModel {
        let model = model(on: normal)
        model.deleteProfile("work")
        return model
    }

    /// Runs `edit` while Normal is on, and expects that Normal and all it shows stay as they were.
    private func expectNormalUntouched(
        in model: SettingsModel,
        by edit: () -> Void,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let normalBefore = model.book.profile(normal)
        let rows = model.listedItems
        let choices = rows.map(model.visibility)
        let iceBar = model.hiddenItems
        var menuBarChanges = 0
        model.onHiddenChange = { menuBarChanges += 1 }

        edit()

        #expect(model.book.active == normal, sourceLocation: sourceLocation)
        #expect(model.book.profile(normal) == normalBefore, sourceLocation: sourceLocation)
        #expect(model.listedItems == rows, sourceLocation: sourceLocation)
        #expect(model.listedItems.map(model.visibility) == choices, sourceLocation: sourceLocation)
        #expect(model.hiddenItems == iceBar, sourceLocation: sourceLocation)
        #expect(menuBarChanges == 0, sourceLocation: sourceLocation)
    }

    private func set(_ profile: Profile.ID, in model: SettingsModel) -> ProfileSet? {
        model.book.profile(profile)?.set
    }

    /// What the next launch finds stored for a profile.
    private func stored(_ profile: Profile.ID) -> ProfileSet? {
        ProfileStorage(suiteName: suite).load().book.profile(profile)?.set
    }

    /// Drags one of the rows General showed onto another, as its row does.
    private func drag(_ item: MenuBarItem, onto target: MenuBarItem, in shown: GeneralRows) {
        let drag = ItemRowDrag(profile: shown.profile, item: item.id)
        if let move = drag.move(onto: target.id, rows: shown.ids, profile: shown.profile) {
            _ = shown.move(move)
        }
    }

    // MARK: The profile switched just before the click landed

    @Test func e1AChoiceInGeneralIsSavedInTheProfileThatWasOnScreen() {
        let model = model(on: "work")
        let shown = GeneralRows(of: model)
        model.choose(normal)

        expectNormalUntouched(in: model) {
            shown.choose(.invisible, for: bluetooth)
        }

        #expect(set("work", in: model)?.hidden == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(set("work", in: model)?.invisible == [bluetooth.id])
        #expect(stored("work") == set("work", in: model))
    }

    @Test func e1ADragInGeneralIsSavedInTheProfileThatWasOnScreen() {
        let model = model(on: "work")
        let shown = GeneralRows(of: model)
        model.choose(normal)

        expectNormalUntouched(in: model) {
            drag(wifi, onto: battery, in: shown)
        }

        #expect(set("work", in: model)?.order == [wifi.id, battery.id, bluetooth.id, sound.id])
        #expect(stored("work") == set("work", in: model))
    }

    @Test func e1MoveUpInGeneralIsSavedInTheProfileThatWasOnScreen() throws {
        let model = model(on: "work")
        let shown = GeneralRows(of: model)
        let up = try #require(RowMoves(of: wifi.id, in: shown.ids, profile: shown.profile).up)
        model.choose(normal)

        expectNormalUntouched(in: model) {
            #expect(shown.move(up) == [battery.id, bluetooth.id, wifi.id, sound.id], "the new place is told from Work's list")
        }

        #expect(set("work", in: model)?.order == [battery.id, bluetooth.id, wifi.id, sound.id])
    }

    @Test func e1ADropInTheIceBarIsSavedInTheProfileThatWasOnScreen() {
        let model = model(on: "work")
        let shown = IceBarRows(of: model)
        #expect(shown.items == [battery, sound, wifi])
        model.choose(normal)

        expectNormalUntouched(in: model) {
            #expect(shown.drop(wifi.id, onto: battery))
        }

        #expect(set("work", in: model)?.order == [wifi.id, bluetooth.id, battery.id, sound.id], "Bluetooth keeps its place")
        #expect(stored("work") == set("work", in: model))
    }

    // MARK: The list changed just before the click landed

    /// By position, the drag would now move Sound, not Wi-Fi.
    @Test func e1ADragInGeneralMovesTheRowThatWasDragged() {
        let model = model(on: normal)
        let shown = GeneralRows(of: model)
        model.move(ProfileMove(profile: normal, item: wifi.id, place: .before(battery.id)))

        drag(wifi, onto: sound, in: shown)

        #expect(model.listedItems == [battery, bluetooth, wifi, sound])
    }

    @Test func e1ADragInGeneralOntoAPlaceWhoseRowIsGoneDoesNothing() {
        let model = model(on: normal)
        let shown = GeneralRows(of: model)
        // Sound, which Normal shows, went away.
        model.update(discovered: [battery, bluetooth, wifi])
        let before = model.book

        drag(battery, onto: sound, in: shown)
        drag(sound, onto: battery, in: shown)

        #expect(model.book == before)
    }

    @Test func e1ADropInTheIceBarOntoAnItemThatLeftItDoesNothing() {
        let model = model(on: normal)
        let shown = IceBarRows(of: model)
        model.setVisibility(.show, for: bluetooth, in: normal)
        let before = model.book

        _ = shown.drop(wifi.id, onto: bluetooth)
        _ = shown.drop(bluetooth.id, onto: battery)

        #expect(model.book == before)
    }

    @Test func aDropOfSomethingTheIceBarDoesNotShowIsRefused() {
        let model = model(on: normal)
        let shown = IceBarRows(of: model)
        let before = model.book

        #expect(!shown.drop(sound.id, onto: battery))
        #expect(!shown.drop("some text", onto: battery))

        #expect(model.book == before)
    }

    // MARK: Normal alone: as in 3.3.2

    @Test(arguments: [ItemVisibility.show, .hide, .invisible])
    func withNormalAloneAChoiceGivesWhat332Gave(_ visibility: ItemVisibility) {
        for item in [battery, bluetooth, sound, wifi] {
            let model = modelWithNormalAlone()
            var expected = model.settings
            expected.setVisibility(visibility, for: item.id)

            GeneralRows(of: model).choose(visibility, for: item)

            #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: expected))
        }
    }

    @Test func withNormalAloneEveryDragGivesWhat332Gave() {
        for source in 0..<4 {
            for target in 0..<4 {
                let model = modelWithNormalAlone()
                var arrangement = model.listedItems.map(\.id)
                arrangement.move(fromOffsets: [source], toOffset: target > source ? target + 1 : target)
                var expected = model.settings
                expected.reorder(arrangement)

                let shown = GeneralRows(of: model)
                drag(shown.items[source], onto: shown.items[target], in: shown)

                #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: expected), "\(source) onto \(target)")
            }
        }
    }

    @Test func withNormalAloneEveryDropInTheIceBarGivesWhat332Gave() {
        let items = [battery, bluetooth, wifi]
        for item in items {
            for target in items {
                let model = modelWithNormalAlone()
                #expect(model.hiddenItems == items)
                var expected = model.settings
                expected.move(item.id, onto: target.id, within: items.map(\.id))

                #expect(IceBarRows(of: model).drop(item.id, onto: target))

                #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: expected), "\(item.name) onto \(target.name)")
            }
        }
    }

    // MARK: The notice

    @Test func theNoticeNamesTheProfileThatIsOnAndIsGoneForNormal() {
        withEnglish {
            let model = model(on: "work")
            let notice = ProfileNotice(for: model.book)
            #expect(notice?.title == "These are the choices for Work, which is on now")
            #expect(notice?.detail
                == "Changes you make here are saved in Work. Default and your other profiles stay as they are.")

            model.choose(normal)
            #expect(ProfileNotice(for: model.book) == nil)
        }
    }
}
