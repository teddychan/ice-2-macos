//
//  ProfileDraftTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// What the profile sheet edits, and what Save stores.
@MainActor
struct ProfileDraftTests {
    private let normal = Profile.normalID
    private let reserved = ["Normal", "Automatic"]
    private let battery = "system:0"
    private let bluetooth = "system:1"
    private let sound = "system:5"
    private let chat = "bundle:com.example.chat"
    private let chatHelper = "bundle:com.example.chat.helper"

    /// Normal and Work, with Chat added in Settings.
    private func book(active: Profile.ID = Profile.normalID) -> ProfileBook {
        ProfileBook(
            profiles: [
                Profile(id: normal, name: "Normal", set: ProfileSet(order: [battery, bluetooth, sound, chat])),
                Profile(id: "work", name: "Work", set: ProfileSet(
                    hidden: [sound],
                    invisible: [sound],
                    order: [sound, battery, bluetooth, chat]
                )),
            ],
            addedApps: ["com.example.chat": AddedApp(path: "/Applications/Chat.app", helpers: ["com.example.chat.helper"])],
            choice: .profile(active)
        )
    }

    /// The rows Settings lists for a profile while the three system items are on screen.
    private func rows(_ id: Profile.ID, in book: ProfileBook) -> [MenuBarItem] {
        book.listedItems(in: id, settings: IceSettings(), discovered: [battery, bluetooth, sound].compactMap { MenuBarItem(id: $0, name: "") })
    }

    private func edit(_ id: Profile.ID, in book: ProfileBook) throws -> ProfileDraft {
        try #require(ProfileDraft(editing: id, in: book, rows: rows(id, in: book)))
    }

    // MARK: The rows of any profile

    @Test func aProfilesRowsAreItsOwnAlsoWhileAnotherIsOn() {
        let quit = "bundle:com.example.quit"
        var book = book()
        book.join([quit], hidden: false)
        book.replaceSet(of: "work", with: ProfileSet(hidden: [quit], order: [quit, sound, battery, bluetooth, chat]))

        #expect(rows("work", in: book).map(\.id) == [quit, sound, battery, bluetooth, chat], "hidden there, so listed though it quit")
        #expect(rows(normal, in: book).map(\.id) == [battery, bluetooth, sound, chat])
        #expect(rows("gone", in: book).isEmpty)
    }

    // MARK: Opening

    @Test func theEditSheetShowsTheProfilesOwnNameChoicesAndOrder() throws {
        let draft = try edit("work", in: book())
        #expect(draft.name == "Work")
        #expect(draft.rows.map(\.id) == [sound, battery, bluetooth, chat])
        #expect(draft.visibility(of: sound) == .invisible)
        #expect(draft.visibility(of: battery) == .show)
        #expect(draft.hasName)
        #expect(draft.canDelete)
        #expect(withEnglish { draft.title } == "Edit Profile")
    }

    @Test func editNormalHasNoNameAndNoDelete() throws {
        let draft = try edit(normal, in: book())
        #expect(!draft.hasName)
        #expect(!draft.canDelete)
        #expect(draft.canSave)
        #expect(withEnglish { draft.title } == "Edit Default")
    }

    @Test func aNewProfileStartsAsTheChoicesOnNowWithNoNameAndNoDelete() {
        let book = book(active: "work")
        let draft = ProfileDraft(newIn: book, rows: rows("work", in: book))
        #expect(draft.name.isEmpty)
        #expect(draft.rows.map(\.id) == [sound, battery, bluetooth, chat])
        #expect(draft.visibility(of: sound) == .invisible)
        #expect(draft.hasName)
        #expect(!draft.canDelete)
        #expect(withEnglish { draft.title } == "New Profile")
    }

    @Test func aProfileThatIsGoneCannotBeEdited() {
        #expect(ProfileDraft(editing: "gone", in: book(), rows: []) == nil)
    }

    @Test func theSheetSaysThatChangesApplyOnSaveOnlyForTheProfileThatIsOn() throws {
        let on = book(active: "work")
        let draft = try edit("work", in: on)
        #expect(withEnglish { draft.appliesOnSave(in: on) } == "Work is on now, so changes apply when you save.")
        #expect(draft.appliesOnSave(in: book()) == nil)
        #expect(ProfileDraft(newIn: on, rows: rows("work", in: on)).appliesOnSave(in: on) == nil)
        #expect(try withEnglish { try edit(normal, in: book()).appliesOnSave(in: book()) }
            == "Default is on now, so changes apply when you save.")
    }

    // MARK: E2: saving

    @Test func e2AnItemFoundWhileTheSheetIsOpenIsKept() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.setVisibility(.hide, for: battery)
        draft.move(ProfileMove(profile: "work", item: sound, place: .end))

        book.join(["system:6"], hidden: true)
        let saved = draft.save(to: &book, reserved: reserved)

        #expect(saved == "work")
        #expect(book.profile("work")?.set == ProfileSet(
            hidden: [sound, battery, "system:6"],
            invisible: [sound],
            order: [battery, bluetooth, chat, sound, "system:6"]
        ))
    }

    @Test func e2OnlyWhatWasChangedInTheSheetIsSaved() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.setVisibility(.hide, for: battery)

        // Meanwhile the rest of the profile changed elsewhere.
        book.replaceSet(of: "work", with: ProfileSet(hidden: [bluetooth], order: [bluetooth, sound, battery, chat]))
        book.rename("work", to: "Office", reserved: reserved)
        draft.save(to: &book, reserved: reserved)

        #expect(book.profile("work")?.set == ProfileSet(hidden: [bluetooth, battery], order: [bluetooth, sound, battery, chat]))
        #expect(book.profile("work")?.name == "Office")
    }

    @Test func e2SavingWithoutAChangeOrAfterChangingBackChangesNothing() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.setVisibility(.show, for: sound)
        draft.setVisibility(.invisible, for: sound)
        draft.move(ProfileMove(profile: "work", item: battery, place: .end))
        draft.move(ProfileMove(profile: "work", item: battery, place: .before(bluetooth)))
        book.replaceSet(of: "work", with: ProfileSet(order: [chat, bluetooth, battery, sound]))
        let before = book
        draft.save(to: &book, reserved: reserved)
        #expect(book == before)
    }

    @Test func savingOneProfileLeavesTheOthersAndTheChoiceAlone() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.name = "Office"
        draft.setVisibility(.show, for: sound)
        let before = book
        draft.save(to: &book, reserved: reserved)
        #expect(book.profile("work")?.name == "Office")
        #expect(book.profile(normal) == before.profile(normal))
        #expect(book.active == normal)
        #expect(book.choice == before.choice)
    }

    @Test func anAddedAppsHelpersFollowTheAppOnSave() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.setVisibility(.hide, for: chat)
        draft.save(to: &book, reserved: reserved)
        #expect(book.profile("work")?.set.hidden == [sound, chat, chatHelper])
    }

    @Test func aChoiceForAnItemThatLeftTheListWhileTheSheetWasOpenIsDropped() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.setVisibility(.hide, for: battery)
        draft.setVisibility(.hide, for: bluetooth)
        draft.move(ProfileMove(profile: "work", item: chat, place: .before(sound)))
        book.replaceSet(of: "work", with: ProfileSet(order: [sound, bluetooth, chat]))
        draft.save(to: &book, reserved: reserved)
        #expect(book.profile("work")?.set == ProfileSet(hidden: [bluetooth], order: [chat, sound, bluetooth]),
                "a hidden item with no row could never be shown again")
    }

    @Test func aProfileDeletedWhileItsSheetWasOpenIsNotSaved() throws {
        var book = book()
        var draft = try edit("work", in: book)
        draft.name = "Office"
        draft.setVisibility(.hide, for: battery)
        book.delete("work")
        let before = book
        let saved = draft.save(to: &book, reserved: reserved)
        #expect(saved == nil)
        #expect(book == before)
    }

    @Test func savingEditNormalKeepsItsName() throws {
        var book = book()
        var draft = try edit(normal, in: book)
        draft.setVisibility(.hide, for: battery)
        #expect(draft.save(to: &book, reserved: reserved) == normal)
        #expect(book.profile(normal)?.name == "Normal")
        #expect(book.profile(normal)?.set.hidden == [battery])
    }

    // MARK: New

    @Test func savingANewProfileAddsItWithTheSheetsChangesAndDoesNotTurnItOn() throws {
        var book = book(active: "work")
        var draft = ProfileDraft(newIn: book, rows: rows("work", in: book))
        draft.name = " Presenting "
        draft.setVisibility(.hide, for: battery)
        draft.move(ProfileMove(profile: draft.id, item: chat, place: .before(sound)))
        let before = book.profile("work")
        book.join(["system:6"], hidden: false)

        let id = try #require(draft.save(to: &book, reserved: reserved))

        #expect(book.profile(id)?.name == "Presenting")
        #expect(book.profile(id)?.set == ProfileSet(
            hidden: [sound, battery],
            invisible: [sound],
            order: [chat, sound, battery, bluetooth, "system:6"]
        ))
        #expect(book.active == "work")
        #expect(book.profile("work")?.set.hidden == before?.set.hidden)
    }

    @Test func aNewProfileCopiesTheRowsTheSheetShowedAlsoAfterASwitch() throws {
        var book = book(active: "work")
        let work = book.profile("work")?.set
        var draft = ProfileDraft(newIn: book, rows: rows("work", in: book))
        draft.name = "Presenting"
        book.choose(normal)
        let id = try #require(draft.save(to: &book, reserved: reserved))
        #expect(book.profile(id)?.set == work)

        // Also when the profile it was a copy of is gone.
        draft.name = "Travel"
        book.delete("work")
        let other = try #require(draft.save(to: &book, reserved: reserved))
        #expect(book.profile(other)?.set == work)
    }

    /// A backup can hold a profile with any id.
    @Test func aRestoredProfileWithTheIdNewIsEditedAndNotAddedAgain() throws {
        var book = book()
        book = ProfileBook(
            profiles: book.profiles + [Profile(id: "new", name: "Travel", set: ProfileSet(order: [battery, bluetooth]))],
            choice: .profile("new")
        )
        var draft = try edit("new", in: book)
        #expect(withEnglish { draft.title } == "Edit Profile")
        #expect(draft.canDelete)
        draft.name = "Holiday"
        draft.setVisibility(.hide, for: battery)

        #expect(draft.save(to: &book, reserved: reserved) == "new")
        #expect(book.profiles.map(\.name) == ["Normal", "Work", "Holiday"])
        #expect(book.profile("new")?.set.hidden == [battery])

        // And a new profile isn't taken for that one.
        var new = ProfileDraft(newIn: book, rows: rows("new", in: book))
        #expect(new.appliesOnSave(in: book) == nil)
        #expect(!new.canDelete)
        new.name = "Fourth"
        new.save(to: &book, reserved: reserved)
        #expect(book.profiles.map(\.name) == ["Normal", "Work", "Holiday", "Fourth"])
    }

    // MARK: E3: names

    @Test func e3SaveIsDisabledWhileTheNameIsEmpty() throws {
        var book = book()
        var draft = try edit("work", in: book)
        #expect(draft.canSave)
        draft.name = " \n "
        draft.setVisibility(.hide, for: battery)
        #expect(!draft.canSave)
        let before = book
        #expect(draft.save(to: &book, reserved: reserved) == nil)
        #expect(book == before)

        var new = ProfileDraft(newIn: book, rows: rows(normal, in: book))
        #expect(!new.canSave)
        #expect(new.save(to: &book, reserved: reserved) == nil)
        #expect(book == before)
        new.name = "\u{0} \u{7}"
        #expect(!new.canSave, "nothing is left of it")
        new.name = "x"
        #expect(new.canSave)
    }

    @Test func e3ANameInUseOrReservedGetsANumber() throws {
        var book = book()
        var draft = ProfileDraft(newIn: book, rows: rows(normal, in: book))
        draft.name = "work"
        let second = try #require(draft.save(to: &book, reserved: reserved))
        #expect(book.profile(second)?.name == "work 2")

        var rename = try edit("work", in: book)
        rename.name = "Automatisch"
        rename.save(to: &book, reserved: ["Normal", "Automatisch"])
        #expect(book.profile("work")?.name == "Automatisch 2")
    }

    @Test func e3TheReservedWordsAreDefaultAndAutomaticInTheCurrentLanguage() {
        #expect(withEnglish { ProfileDraft.reservedNames } == ["Default", "Automatic"])
    }
}
