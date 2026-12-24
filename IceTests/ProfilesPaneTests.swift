//
//  ProfilesPaneTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// What the Profiles pane's two sheets start with and what Save and Delete Profile do, through
/// the settings model.
@MainActor
final class ProfilesPaneTests {
    private let normal = Profile.normalID
    private let battery = MenuBarItem(id: "system:0", name: "Battery")!
    private let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!

    private let defaults: UserDefaults
    private let suite: String

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfilesPane")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    /// Normal hides Bluetooth. Work hides Sound and Wi-Fi, with Wi-Fi invisible, in its own order.
    /// Travel hides nothing.
    private func model(
        choice: ProfileChoice,
        active: Profile.ID,
        rules: [ProfileRule] = [],
        noMatchProfile: Profile.ID = Profile.normalID
    ) -> SettingsModel {
        let order = [battery.id, bluetooth.id, sound.id, wifi.id]
        let book = ProfileBook(
            revision: 1,
            profiles: [
                Profile(id: normal, name: "Normal", set: ProfileSet(hidden: [bluetooth.id], order: order)),
                Profile(id: "work", name: "Work", set: ProfileSet(
                    hidden: [sound.id, wifi.id], invisible: [wifi.id], order: order.reversed()
                )),
                Profile(id: "travel", name: "Travel", set: ProfileSet(order: order)),
            ],
            choice: choice,
            active: active,
            rules: rules,
            noMatchProfile: noMatchProfile
        )
        ProfileStorage(suiteName: suite).save(book, settings: IceSettings())
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        // What the menu bar shows: everything the profile that is on doesn't hide.
        model.update(discovered: [battery, bluetooth, sound, wifi].filter { !model.isHidden($0) })
        return model
    }

    private func set(_ profile: Profile.ID, in model: SettingsModel) -> ProfileSet? {
        model.book.profile(profile)?.set
    }

    // MARK: The profile sheet

    @Test func c6ANewProfileSavedFromTheSheetCopiesTheChoicesOnNowAndIsNotTurnedOn() throws {
        let model = model(choice: .profile("work"), active: "work")
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        var draft = model.newProfileDraft()
        #expect(draft.rows.map(\.id) == [wifi.id, sound.id, bluetooth.id, battery.id])
        #expect(draft.rows.map { draft.visibility(of: $0.id) } == [.invisible, .hide, .show, .show])
        draft.name = "Evening"
        let id = try #require(model.save(draft))

        #expect(model.book.profile(id)?.name == "Evening")
        #expect(set(id, in: model) == ProfileSet(
            hidden: [sound.id, wifi.id], invisible: [wifi.id], order: [wifi.id, sound.id, bluetooth.id, battery.id]
        ))
        #expect(model.book.active == "work")
        #expect(model.book.choice == .profile("work"))
        #expect(changes == 0)
    }

    @Test func noOtherProfileCanBeCalledDefaultInTheCurrentLanguage() throws {
        let model = model(choice: .profile(normal), active: normal)
        func add(_ name: String) throws -> String? {
            var draft = model.newProfileDraft()
            draft.name = name
            let id = try #require(model.save(draft))
            #expect(id != normal)
            return model.book.profile(id)?.name
        }

        #expect(try withEnglish { try add("default") } == "default 2")
        #expect(try withEnglish { try add("Normal") } == "Normal", "the stored name of the built-in profile isn't taken")
        #expect(try LocalizationManager.shared.withLanguage(.zhHant) { try add("預設") } == "預設 2")

        let stored = SettingsModel(suiteName: suite, legacyDefaults: defaults).book
        #expect(stored.profiles.map(\.name) == ["Normal", "Work", "Travel", "default 2", "Normal", "預設 2"])
        #expect(withEnglish { stored.profiles.filter(\.isNormal).map(\.displayName) } == ["Default"])
    }

    @Test func editingTheProfileThatIsOnAppliesAsOneChange() throws {
        let model = model(choice: .profile("work"), active: "work")
        let others = [set(normal, in: model), set("travel", in: model)]
        var hidden: [Set<String>] = []
        model.onHiddenChange = { hidden.append(model.settings.hidden) }

        var draft = try #require(model.profileDraft(editing: "work"))
        draft.name = "Office"
        draft.setVisibility(.show, for: sound.id)
        draft.setVisibility(.hide, for: battery.id)
        draft.move(ProfileMove(profile: "work", item: battery.id, place: .before(wifi.id)))
        #expect(hidden.isEmpty, "nothing applies before Save")
        model.save(draft)

        #expect(hidden == [[battery.id, wifi.id]])
        #expect(model.settings.order == [battery.id, wifi.id, sound.id, bluetooth.id])
        #expect(model.book.profile("work")?.name == "Office")
        #expect(model.book.active == "work")
        #expect([set(normal, in: model), set("travel", in: model)] == others)
    }

    @Test func theSheetOfAProfileThatIsNotOnShowsItsOwnRows() throws {
        let model = model(choice: .profile(normal), active: normal)

        let draft = try #require(model.profileDraft(editing: "work"))

        #expect(draft.name == "Work")
        #expect(draft.rows.map(\.id).first == wifi.id)
        #expect(draft.visibility(of: wifi.id) == .invisible)
        #expect(model.profileDraft(editing: "gone") == nil)
    }

    // MARK: The delete sheet

    @Test func deletingTheProfileThatIsOnTurnsOnTheProfileTheSheetNamed() throws {
        let model = model(choice: .profile("work"), active: "work")

        let deletion = try #require(withEnglish { model.deletion(of: "work") })
        #expect(deletion.switchesTo == "Work is on now. Ice 2 will switch to Default.")
        model.deleteProfile("work")

        #expect(model.book.active == normal)
        #expect(model.settings.hidden == [bluetooth.id])
    }

    /// The two profiles are made and saved as a person does it, in the sheets.
    @Test(arguments: [true, false])
    func deletingOneOfTwoProfilesKeepsTheOther(whileItIsOn: Bool) throws {
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        model.update(discovered: [battery, bluetooth, sound, wifi])
        var ids: [Profile.ID] = []
        for (name, hidden) in [("Work", sound), ("Travel", wifi)] {
            var draft = model.newProfileDraft()
            draft.name = name
            draft.setVisibility(.invisible, for: hidden.id)
            draft.move(ProfileMove(profile: draft.id, item: hidden.id, place: .before(battery.id)))
            ids.append(try #require(model.save(draft)))
        }
        let (work, travel) = (ids[0], ids[1])
        model.choose(whileItIsOn ? work : travel)
        let normalSet = set(normal, in: model)
        let travelSet = ProfileSet(
            hidden: [wifi.id], invisible: [wifi.id], order: [wifi.id, battery.id, bluetooth.id, sound.id]
        )
        #expect(set(travel, in: model) == travelSet)

        // Edit…, Delete Profile…, then Delete Profile.
        let draft = try #require(model.profileDraft(editing: work))
        #expect(draft.canDelete)
        #expect(model.deletion(of: draft.id)?.next == (whileItIsOn ? normal : travel))
        model.deleteProfile(draft.id)

        for model in [model, SettingsModel(suiteName: suite, legacyDefaults: defaults)] {
            #expect(model.book.profiles.map(\.id) == [normal, travel])
            #expect(model.book.profile(travel)?.name == "Travel")
            #expect(set(travel, in: model) == travelSet)
            #expect(set(normal, in: model) == normalSet)
            #expect(model.book.active == (whileItIsOn ? normal : travel))
        }
    }

    /// A book from a later version, where "When no rule matches, use" is Travel.
    @Test func underAutomaticTheSheetNamesTheProfileThatDeletingTurnsOn() throws {
        let rule = ProfileRule(id: "battery", profile: "travel", conditions: [.powerSource(.battery)])
        let model = model(choice: .automatic, active: "work", rules: [rule], noMatchProfile: "travel")

        let deletion = try #require(withEnglish { model.deletion(of: "work") })
        #expect(deletion.switchesTo == "Work is on now. Ice 2 will switch to Travel.")
        model.deleteProfile("work")

        #expect(model.book.active == "travel")
        #expect(model.settings.hidden.isEmpty)
        #expect(model.book.rules == [rule])
    }

    @Test func aSwitchWhileTheDeleteSheetIsOpenChangesWhatItSays() throws {
        let model = model(choice: .profile("work"), active: "work")
        #expect(model.deletion(of: "work")?.switchesTo != nil)

        model.choose("travel")

        #expect(try #require(model.deletion(of: "work")).switchesTo == nil)
        model.deleteProfile("work")
        #expect(model.book.active == "travel")
    }

    // MARK: Text

    @Test func sentencesJoinWithASpaceExceptAfterAFullWidthStop() {
        #expect(["One.", "Two."].joinedSentences == "One. Two.")
        #expect(["一。", "二。"].joinedSentences == "一。二。")
        #expect(["One."].joinedSentences == "One.")
    }
}
