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

    /// What General shows, with the order in the menu bar allowed.
    private func shown(of model: SettingsModel) -> StripsContent {
        model.generalStrips(order: StripsOrder(isAllowed: true))
    }

    /// Drags one of the icons General showed onto another.
    private func drag(_ item: MenuBarItem, onto target: MenuBarItem, in shown: StripsContent, of model: SettingsModel) {
        guard let place = shown[target.id]?.place, let index = shown.items(in: place).firstIndex(where: { $0.id == target.id }) else {
            return
        }
        if let change = shown.dropping(item.id, in: place, at: index) {
            model.apply(change)
        }
    }

    private func choose(_ visibility: ItemVisibility, for item: MenuBarItem, in shown: StripsContent, of model: SettingsModel) {
        if let change = shown.choosing(StripPlace(visibility), for: item.id) {
            model.apply(change)
        }
    }

    // MARK: The profile switched just before the click landed

    @Test func e1AChoiceInGeneralIsSavedInTheProfileThatWasOnScreen() {
        let model = model(on: "work")
        let shown = shown(of: model)
        model.choose(normal)

        expectNormalUntouched(in: model) {
            choose(.invisible, for: bluetooth, in: shown, of: model)
        }

        #expect(set("work", in: model)?.hidden == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(set("work", in: model)?.invisible == [bluetooth.id])
        #expect(stored("work") == set("work", in: model))
    }

    @Test func e1ADragInGeneralIsSavedInTheProfileThatWasOnScreen() {
        let model = model(on: "work")
        let shown = shown(of: model)
        model.choose(normal)

        expectNormalUntouched(in: model) {
            drag(wifi, onto: battery, in: shown, of: model)
        }

        #expect(set("work", in: model)?.order == [wifi.id, battery.id, bluetooth.id, sound.id])
        #expect(stored("work") == set("work", in: model))
    }

    @Test func e1MoveLeftInGeneralIsSavedInTheProfileThatWasOnScreen() throws {
        let model = model(on: "work")
        let shown = shown(of: model)
        let left = try #require(shown.stepping(wifi.id, .back))
        model.choose(normal)

        expectNormalUntouched(in: model) {
            model.apply(left)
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
        let shown = shown(of: model)
        model.move(ProfileMove(profile: normal, item: wifi.id, place: .before(battery.id)))

        drag(wifi, onto: bluetooth, in: shown, of: model)

        #expect(model.listedItems == [battery, wifi, bluetooth, sound])
    }

    @Test func e1ADragInGeneralOntoAPlaceWhoseRowIsGoneDoesNothing() {
        let model = model(on: normal)
        let shown = shown(of: model)
        // Sound, which Normal shows, went away.
        model.update(discovered: [battery, bluetooth, wifi])
        let before = model.book

        drag(battery, onto: sound, in: shown, of: model)
        drag(sound, onto: battery, in: shown, of: model)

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

            choose(visibility, for: item, in: shown(of: model), of: model)

            #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: expected))
        }
    }

    /// Within a strip. Between strips a drag is a choice, which 3.3.2 didn't have.
    @Test func withNormalAloneEveryDragInHiddenGivesTheIceBarWhat332Gave() {
        let items = [battery, bluetooth, wifi]
        for item in items {
            for target in items {
                let model = modelWithNormalAlone()
                var expected = model.settings
                expected.move(item.id, onto: target.id, within: items.map(\.id))

                drag(item, onto: target, in: shown(of: model), of: model)

                #expect(model.settings.hidden == expected.hidden)
                #expect(
                    model.settings.order.filter(expected.hidden.contains) == expected.order.filter(expected.hidden.contains),
                    "\(item.name) onto \(target.name)"
                )
            }
        }
    }

    @Test func aDragToAnotherStripIsOneChangeOfChoiceAndPlace() {
        let model = model(on: normal)
        let revision = model.book.revision
        var events: [String] = []
        model.onOrderChange = { events.append("order") }
        model.onIconsArrive = { events.append("arrive \($0.sorted())") }
        model.onHiddenChange = { events.append("hidden") }

        drag(battery, onto: sound, in: shown(of: model), of: model)

        #expect(model.settings.hidden == [bluetooth.id, wifi.id])
        #expect(model.settings.order.filter { $0 != SettingsModel.iceIconID } == [bluetooth.id, battery.id, sound.id, wifi.id])
        #expect(model.book.revision == revision + 1)
        #expect(events == ["arrive [\"\(battery.id)\"]", "hidden"], "an icon gets its place before its switch is turned")
    }

    /// The user moved icons in the menu bar itself, so its order isn't the profile's. Writing the
    /// profile's whole order now would undo that.
    @Test func hidingAnIconAndMovingHiddenOnesLeavesTheMenuBarsOrderAlone() {
        let model = model(on: normal)
        var writes = 0
        model.onOrderChange = { writes += 1 }
        model.onIconsArrive = { _ in writes += 1 }

        choose(.hide, for: sound, in: shown(of: model), of: model)
        drag(wifi, onto: battery, in: shown(of: model), of: model)
        _ = IceBarRows(of: model).drop(sound.id, onto: wifi)
        choose(.invisible, for: wifi, in: shown(of: model), of: model)
        #expect(writes == 0)
        #expect(model.settings.order != [battery.id, bluetooth.id, sound.id, wifi.id], "the moves were made")

        choose(.show, for: sound, in: shown(of: model), of: model)
        #expect(writes == 1)
    }

    @Test func anotherOrderInShownAndAnotherProfileAreReportedAsAnOrder() {
        let model = model(on: normal)
        choose(.show, for: battery, in: shown(of: model), of: model)
        var orders = 0
        model.onOrderChange = { orders += 1 }

        drag(sound, onto: battery, in: shown(of: model), of: model)
        #expect(orders == 1)
        model.choose("work")
        #expect(orders == 2)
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
