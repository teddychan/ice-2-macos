//
//  ProfileStorageTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// What Ice 2 starts with, whatever the last run or an older version left in the settings suite.
/// The tests are named after the lines of the load table and the cells of the stop table in
/// section 3 of the Profiles spec (issue 284).
///
/// A stop is a storage that lets only the first writes through, as if the app ended there.
final class ProfileStorageTests {
    private let defaults: UserDefaults
    private let suite: String

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfileStorage")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    // MARK: Load table, line 1: no book, or an unreadable one

    @Test func line1WithoutABookTheLiveSetBecomesNormalChosenByHand() {
        put(Settings332Fixture.hiddenAndInvisible, in: "settings.v1")

        let start = load()

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.book.profile(normal)?.set == fixtureSet)
        #expect(start.book.choice == .profile(normal))
        #expect(start.book.active == normal)
        #expect(start.settings.hidden == fixtureSet.hidden, "the menu bar hides what it hid")
        #expect(start.settings.names["bundle:com.example.chat"] == "Example Chat", "other settings stay")
        #expect(start.olderSave == nil)
        expectSettled(start)
    }

    @Test func line1TheAddedAppsMoveIntoTheNewBook() {
        put(Settings332Fixture.addedApps, in: "settings.v1")

        let start = load()

        #expect(Set(start.book.addedApps.keys) == ["com.example.studio", "com.example.vault", "com.example.clock"])
        #expect(start.settings.addedApps == start.book.addedApps)
        #expect(!start.settings.pausesHidingForAppsMacOSHides, "other settings stay")
        expectSettled(start)
    }

    @Test func line1WithNothingStoredNormalStartsEmpty() {
        let start = load()

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.settings.hidden.isEmpty)
        expectSettled(start)
    }

    @Test(arguments: ["", "not a book", "{}", #"{"format":1,"profiles":5}"#])
    func line1AnUnreadableBookIsKeptAsideAndTheLiveSetBecomesNormal(_ stored: String) {
        saved(book(on: "work"))
        put(stored, in: "profiles.v1")

        let start = load()

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.book.profile(normal)?.set == workSet, "Work was on")
        #expect(start.settings.hidden == workSet.hidden)
        expectSettled(start)
        #expect(defaults.data(forKey: "profiles.v1.unreadable") == Data(stored.utf8))
    }

    @Test func line1ABookWithANewerFormatIsKeptAsideAndTheLiveSetBecomesNormal() {
        saved(book(on: "work"))
        let newer = #"{"format":2,"profiles":[{"id":"normal"}]}"#
        put(newer, in: "profiles.v1")

        let start = load()

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.book.profile(normal)?.set == workSet)
        expectSettled(start)
        #expect(defaults.data(forKey: "profiles.v1.unreadable") == Data(newer.utf8))
    }

    @Test func line1ABookKeptAsideIsNeverReplacedByALaterOne() {
        for stored in ["first", "second", "first", "third"] {
            put(stored, in: "profiles.v1")
            _ = load()
            storage().finish(load())
        }

        #expect(defaults.data(forKey: "profiles.v1.unreadable") == Data("first".utf8))
        #expect(defaults.data(forKey: "profiles.v1.unreadable.2") == Data("second".utf8))
        #expect(defaults.data(forKey: "profiles.v1.unreadable.3") == Data("third".utf8))
        #expect(defaults.object(forKey: "profiles.v1.unreadable.4") == nil)
    }

    @Test(arguments: 0...2)
    func line1StoppedAnywhereTheLiveSetStillBecomesNormal(_ writes: Int) {
        put(Settings332Fixture.hiddenAndInvisible, in: "settings.v1")
        storage(stoppingAfter: writes).finish(load())

        let start = load()

        #expect(start.book.profile(normal)?.set == fixtureSet)
        #expect(start.settings.hidden == fixtureSet.hidden)
        expectSettled(start)
    }

    // MARK: Load table, line 2: no live set, or an unreadable one

    @Test func line2WithoutALiveSetTheBookIsExportedAgain() {
        let book = saved(book(on: "work"))
        defaults.removeObject(forKey: "settings.v1")

        expectExportedAgain(book, hiding: workSet)
    }

    /// All but the first two are JSON, but no live set of any version.
    @Test(arguments: ["", "not settings", "[]", "{}", #"{"names":{}}"#, #"{"hidden":[],"order":[],"names":5}"#])
    func line2WithAnEmptyOrUnreadableLiveSetTheBookIsExportedAgain(_ stored: String) {
        let book = saved(book(on: "work"))
        put(stored, in: "settings.v1")

        expectExportedAgain(book, hiding: workSet)
    }

    @Test func line2ALiveSetThatIsNotDataIsExportedAgain() {
        let book = saved(book(on: "work"))
        defaults.set("text", forKey: "settings.v1")

        expectExportedAgain(book, hiding: workSet)
    }

    // MARK: Load table, line 3: the tag matches the book

    @Test func line3WhenTheTagMatchesNothingIsLeftToWrite() {
        let book = saved(book(on: "work"))

        let start = load()

        #expect(start.book == book)
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.settings.language == "de")
        #expect(start.unwritten.isEmpty)
        #expect(start.olderSave == nil)
    }

    @Test func line3AfterASettingOutsideTheBookIsSavedNothingIsLeftToWrite() {
        let book = saved(book(on: "work"))
        var settings = load().settings
        settings.language = "fr"
        storage().saveSettings(settings)

        let start = load()

        #expect(start.settings.language == "fr")
        #expect(start.book == book)
        #expect(start.unwritten.isEmpty)
    }

    /// The mark is missing, holds an empty value, or holds something else than a revision.
    @Test(arguments: [nil, Data(), Data("not a revision".utf8)])
    func line3WithAMissingOrUnreadableMarkOnlyTheMarkIsWritten(_ mark: Data?) {
        let book = saved(book(on: "work"))
        defaults.set(mark, forKey: "profiles.v1.exported")

        let start = load()

        #expect(start.book == book)
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.unwritten == [.mark])
        expectSettled(start)
    }

    // MARK: Load table, line 4: any other tag

    @Test func line4ATagFromAnOlderRevisionIsExportedAgain() {
        let book = saved(book(on: "work"))
        tagLiveSet(profile: "work", revision: book.revision - 1, hidden: ["system:0"])

        expectExportedAgain(book, hiding: workSet)
    }

    @Test func line4ATagForAProfileTheBookDoesNotKnowIsExportedAgainAndNormalIsUntouched() {
        let book = saved(book(on: "travel"))
        tagLiveSet(profile: "gone", revision: book.revision, hidden: ["system:0"])

        expectExportedAgain(book, hiding: travelSet)
    }

    @Test func line4ATagForAnotherProfileAtTheSameRevisionIsExportedAgain() {
        let book = saved(book(on: "work"))
        tagLiveSet(profile: "travel", revision: book.revision, hidden: ["system:0"])

        expectExportedAgain(book, hiding: workSet)
    }

    @Test(arguments: ["5", #""text""#, "{}", #"{"profile":"work"}"#, #"{"profile":"work","revision":"7"}"#])
    func line4AnUnreadableTagIsExportedAgainAndCostsNoOtherSetting(_ tag: String) {
        let book = saved(book(on: "work"))
        put(#"{"exportedFor":\#(tag),"# + Settings332Fixture.learnedApps.dropFirst(), in: "settings.v1")

        expectExportedAgain(book, hiding: workSet)
        #expect(load().settings.hideNewItems)
        #expect(load().settings.appsMacOSHides.count == 2)
    }

    // MARK: Load table, line 5: no tag, and the last export finished

    @Test func line5WhatVersion332SavedGoesIntoTheProfileThatWasOn() {
        upgradedToWork(Settings332Fixture.hiddenAndInvisible)
        save332 { settings in
            settings.hidden = ["system:6", "bundle:com.example.new"]
            settings.invisible = ["system:6"]
            settings.order = ["bundle:com.example.new"] + settings.order
            settings.addedApps = ["com.example.new": AddedApp332(path: "/Applications/New.app")]
            settings.showInMenuBar = false
        }

        let start = load()

        #expect(start.book.active == "work")
        #expect(start.book.profile("work")?.set == ProfileSet(
            hidden: ["system:6", "bundle:com.example.new"],
            invisible: ["system:6"],
            order: ["bundle:com.example.new"] + fixtureSet.order
        ))
        #expect(start.book.addedApps == ["com.example.new": AddedApp(path: "/Applications/New.app")])
        #expect(start.book.profile(normal)?.set == ProfileSet(
            hidden: fixtureSet.hidden, invisible: fixtureSet.invisible, order: fixtureSet.order + ["bundle:com.example.new"]
        ), "Normal keeps every choice, and the new item joins its end")
        #expect(start.settings.hidden == ["system:6", "bundle:com.example.new"])
        #expect(!start.settings.showInMenuBar, "other settings stay")
        #expect(start.olderSave == ProfileStorage.OlderSave(storesAddedApps: true, removedApps: [:]))
        expectSettled(start)
    }

    @Test func line5SaysWhichAddedAppsTheOlderVersionRemoved() {
        upgradedToWork(Settings332Fixture.addedApps)
        save332 { settings in
            // Vault is removed. Clock is now a helper of Studio, so it is still there.
            settings.addedApps["com.example.vault"] = nil
            settings.addedApps["com.example.clock"] = nil
            settings.addedApps["com.example.studio"]?.helpers.append("com.example.clock")
        }

        let start = load()

        #expect(Set(start.book.addedApps.keys) == ["com.example.studio"])
        #expect(start.olderSave?.removedApps == [
            "com.example.vault": AddedApp(path: "/Applications/Example Vault.app", helpers: ["com.example.vault.helper"]),
        ])
        expectSettled(start)
    }

    @Test(arguments: 0...2)
    func line5StoppedAnywhereWhatVersion332SavedIsKept(_ writes: Int) {
        upgradedToWork(Settings332Fixture.hiddenAndInvisible)
        save332 { $0.hidden = ["system:6"] }
        storage(stoppingAfter: writes).finish(load())

        let start = load()

        #expect(start.book.profile("work")?.set.hidden == ["system:6"])
        #expect(start.book.profile(normal)?.set == fixtureSet)
        #expect(start.settings.hidden == ["system:6"])
        expectSettled(start)
    }

    // MARK: Line 5 for a save that lacks fields: 3.0.0 to 3.2.0 store no added apps, no Invisible
    // items and no default for new items. A field that isn't there says nothing; one that is
    // there, even empty, is a choice.

    @Test func line5ASaveWithoutAddedAppsLeavesTheBooksAddedApps() {
        let before = upgradedToWork(Settings332Fixture.addedApps)
        save320 { _ in }

        let start = load()

        #expect(before.addedApps.count == 3)
        #expect(start.book.addedApps == before.addedApps)
        #expect(start.settings.addedApps == before.addedApps)
        #expect(start.olderSave == ProfileStorage.OlderSave(storesAddedApps: false, removedApps: [:]))
        #expect(start.book.profile(normal) == before.profile(normal))
        expectSettled(start)
    }

    @Test func line5ASaveWithoutInvisibleItemsKeepsThoseItStillHides() {
        upgradedToWork(Settings332Fixture.addedApps)
        save320 { settings in
            // Vault, Invisible until now, is shown, and its helper is still hidden. Notes is
            // hidden now, and was never Invisible.
            settings.hidden.remove("bundle:com.example.vault")
            settings.hidden.insert("bundle:com.example.notes")
        }

        let start = load()

        #expect(start.book.profile("work")?.set.invisible == ["bundle:com.example.vault.helper"])
        #expect(start.settings.visibility(of: "bundle:com.example.vault") == .show)
        #expect(start.settings.visibility(of: "bundle:com.example.notes") == .hide)
        #expect(start.book.profile(normal)?.set.invisible == ["bundle:com.example.vault", "bundle:com.example.vault.helper"])
        expectSettled(start)
    }

    @Test func line5ASaveWithoutTheDefaultForNewItemsGetsShow() {
        var settings = IceSettings()
        settings.hideNewItems = true
        storage().save(book(on: "work"), settings: settings)
        save320 { $0.order.append("bundle:com.example.new") }

        let start = load()

        #expect(!start.settings.hideNewItems)
        #expect(start.book.profile(normal)?.set == ProfileSet(
            hidden: normalSet.hidden,
            invisible: normalSet.invisible,
            order: normalSet.order + ["bundle:com.example.chat", "bundle:com.example.new"]
        ), "what is new to Normal joins it as Show")
        expectSettled(start)
    }

    /// 3.2.0 doesn't know that a helper is part of an added app and gives it a row of its own.
    @Test func line5AHelperTheOlderVersionListedGetsNoRowInAnyProfile() {
        upgradedToWork(Settings332Fixture.addedApps)
        save320 { $0.order += ["bundle:com.example.vault.helper", "bundle:com.example.new"] }

        let start = load()

        #expect(start.book.profiles.count == 2)
        for profile in start.book.profiles {
            #expect(profile.set.order.last == "bundle:com.example.new")
            #expect(!profile.set.order.contains("bundle:com.example.vault.helper"))
        }
        expectSettled(start)
    }

    @Test func line5AnEmptyFieldIsAChoice() {
        let before = upgradedToWork(Settings332Fixture.addedApps)
        save332 { settings in
            settings.addedApps = [:]
            settings.invisible = []
        }

        let start = load()

        #expect(start.book.addedApps.isEmpty)
        #expect(start.olderSave == ProfileStorage.OlderSave(storesAddedApps: true, removedApps: before.addedApps))
        #expect(start.book.profile("work")?.set.invisible == [])
        #expect(start.settings.visibility(of: "bundle:com.example.vault") == .hide)
        expectSettled(start)
    }

    // MARK: Load table, line 6: no tag, and the last export didn't finish

    @Test(arguments: 1...2)
    func line6WhatVersion332SavedIsDroppedAndTheBookIsExportedAgain(_ writes: Int) {
        var book = upgradedToWork(Settings332Fixture.hiddenAndInvisible)
        book.replaceSet(of: "work", with: workSet)
        book.revision += 1
        saved(book, writes: writes)
        save332 { settings in
            settings.hidden = ["system:0"]
            settings.addedApps = ["com.example.new": AddedApp332(path: "/Applications/New.app")]
            settings.showInMenuBar = false
        }

        let start = expectExportedAgain(book, hiding: workSet)
        #expect(start.settings.addedApps.isEmpty)
        #expect(!start.settings.showInMenuBar, "its other settings stay")
    }

    @Test(arguments: [nil, Data(), Data("not a revision".utf8)])
    func line6WithAMissingOrUnreadableMarkTheBookIsExportedAgain(_ mark: Data?) {
        let book = saved(book(on: "work"))
        defaults.set(mark, forKey: "profiles.v1.exported")
        save332 { $0.hidden = ["system:0"] }

        expectExportedAgain(book, hiding: workSet)
    }

    // MARK: Stop table: Switch

    @Test func switchStoppedBeforeTheBookChangedNothing() {
        let start = stopped(after: 0, from: book(on: normal)) { book, _ in book.choose("work") }

        #expect(start.book == book(on: normal))
        #expect(start.settings.hidden == normalSet.hidden)
        #expect(start.unwritten.isEmpty)
    }

    @Test func switchStoppedAfterTheBookTheNewProfileIsOnAndIsExported() {
        let start = stopped(after: 1, from: book(on: normal)) { book, _ in book.choose("work") }

        #expect(start.book.choice == .profile("work"))
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.book.profile(normal)?.set == normalSet)
        #expect(start.unwritten == [.liveSet, .mark])
        expectSettled(start)
    }

    @Test func switchStoppedAfterTheLiveSetIsComplete() {
        let start = stopped(after: 2, from: book(on: normal)) { book, _ in book.choose("work") }

        #expect(start.book.choice == .profile("work"))
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.unwritten == [.mark])
        expectSettled(start)
    }

    // MARK: Stop table: Edit, or Save in the sheet

    private let editedSet = ProfileSet(hidden: ["system:0"], order: ["system:0", "system:1"])

    private func edit(_ book: inout ProfileBook) {
        book.rename("work", to: "Office", reserved: [])
        book.replaceSet(of: "work", with: editedSet)
    }

    @Test func editStoppedBeforeTheBookChangedNothing() {
        let start = stopped(after: 0, from: book(on: "work")) { book, _ in edit(&book) }

        #expect(start.book == book(on: "work"))
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.unwritten.isEmpty)
    }

    @Test func editStoppedAfterTheBookTheEditAndTheNameAreKeptAndExported() {
        let start = stopped(after: 1, from: book(on: "work")) { book, _ in edit(&book) }

        #expect(start.book.profile("work")?.name == "Office")
        #expect(start.book.profile("work")?.set == editedSet)
        #expect(start.settings.hidden == editedSet.hidden)
        #expect(start.settings.order == editedSet.order)
        #expect(start.unwritten == [.liveSet, .mark])
        expectSettled(start)
    }

    @Test func editStoppedAfterTheLiveSetIsComplete() {
        let start = stopped(after: 2, from: book(on: "work")) { book, _ in edit(&book) }

        #expect(start.book.profile("work")?.name == "Office")
        #expect(start.settings.hidden == editedSet.hidden)
        #expect(start.unwritten == [.mark])
        expectSettled(start)
    }

    // MARK: Stop table: Delete

    @Test func deleteStoppedBeforeTheBookChangedNothing() {
        let start = stopped(after: 0, from: book(on: "work")) { book, _ in book.delete("work") }

        #expect(start.book == book(on: "work"))
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.unwritten.isEmpty)
    }

    @Test func deleteStoppedAfterTheBookTheNextProfileIsOnAndNormalIsUntouched() {
        let start = stopped(after: 1, from: book(on: "work")) { book, _ in book.delete("work") }

        #expect(start.book.profiles.map(\.id) == [normal, "travel"])
        #expect(start.book.active == normal)
        #expect(start.book.profile(normal)?.set == normalSet)
        #expect(start.settings.hidden == normalSet.hidden)
        #expect(start.unwritten == [.liveSet, .mark])
        expectSettled(start)
    }

    @Test func deleteStoppedAfterTheBookTheNextProfileMayBeAnotherOne() {
        let rules = [
            ProfileRule(id: "r1", profile: "work", conditions: [.powerSource(.battery)]),
            ProfileRule(id: "r2", profile: "travel", conditions: [.powerSource(.adapter)]),
        ]
        let start = stopped(after: 1, from: book(on: "work", rules: rules)) { book, _ in
            book.delete("work", automaticProfile: "travel")
        }

        #expect(start.book.choice == .automatic)
        #expect(start.book.active == "travel")
        #expect(start.settings.hidden == travelSet.hidden)
        #expect(start.book.profile(normal)?.set == normalSet)
        expectSettled(start)
    }

    @Test func deleteStoppedAfterTheLiveSetIsComplete() {
        let start = stopped(after: 2, from: book(on: "work")) { book, _ in book.delete("work") }

        #expect(start.book.profiles.map(\.id) == [normal, "travel"])
        #expect(start.book.profile(normal)?.set == normalSet)
        #expect(start.settings.hidden == normalSet.hidden)
        #expect(start.unwritten == [.mark])
        expectSettled(start)
    }

    // MARK: Stop table: New item, Add App, Locate, Remove

    @Test(arguments: ItemChange.allCases)
    func itemChangeStoppedBeforeTheBookChangedNothing(_ change: ItemChange) {
        let before = bookWithAnAddedApp
        let start = stopped(after: 0, from: before, change.apply(to:_:))

        #expect(start.book == before)
        #expect(start.settings.hidden == before.profile("work")?.set.hidden)
        #expect(start.settings.addedApps == before.addedApps)
        #expect(start.unwritten.isEmpty)
    }

    @Test(arguments: ItemChange.allCases)
    func itemChangeStoppedAfterTheBookEveryProfileHasItAndItIsExported(_ change: ItemChange) {
        let start = stopped(after: 1, from: bookWithAnAddedApp, change.apply(to:_:))

        expectDone(change, in: start)
        #expect(start.unwritten == [.liveSet, .mark])
        expectSettled(start)
    }

    @Test(arguments: ItemChange.allCases)
    func itemChangeStoppedAfterTheLiveSetIsComplete(_ change: ItemChange) {
        let start = stopped(after: 2, from: bookWithAnAddedApp, change.apply(to:_:))

        expectDone(change, in: start)
        #expect(start.unwritten == [.mark])
        expectSettled(start)
    }

    // MARK: Stop table: Restore

    @Test func restoringABackupFromBeforeProfilesMakesItsChoicesNormal() {
        saved(book(on: "work"))
        restore(["settings.v1": Data(Settings332Fixture.hiddenAndInvisible.utf8)])

        let start = load()

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.settings.hidden == fixtureSet.hidden)
        expectSettled(start)
    }

    @Test(arguments: 1...3)
    func restoringABackupMadeAnywhereInAChangeBringsThatChangeBack(_ writes: Int) throws {
        saved(book(on: normal, revision: 4))
        let book = saved(book(on: "work", revision: 5), writes: writes)
        let backup = try #require(defaults.persistentDomain(forName: suite))
        var later = book
        later.delete("work")
        later.revision = 6
        saved(later)
        restore(backup)

        let start = load()

        #expect(start.book == book)
        #expect(start.settings.hidden == workSet.hidden)
        expectSettled(start)
    }

    /// Revision 0 is what the book reads for one that was never written or can't be raised.
    @Test(arguments: [0, -3, Int.max])
    func aRestoredBookWithAnUnusableRevisionIsExportedAgainWithANewOne(_ revision: Int) throws {
        for hasTag in [true, false] {
            let book = book(on: "work", revision: revision)
            try defaults.set(book.encoded(), forKey: "profiles.v1")
            defaults.set(revision, forKey: "profiles.v1.exported")
            tagLiveSet(profile: "work", revision: revision, hidden: ["system:0"])
            if !hasTag {
                save332 { $0.hidden = ["system:0"] }
            }

            let start = load()

            #expect(start.book.revision > 0)
            #expect(start.book.profiles == book.profiles)
            #expect(start.settings.hidden == workSet.hidden)
            expectSettled(start)
        }
    }

    /// A mark left in the suite must not make a new revision look exported before it is: the live
    /// set would then be taken in as an older version's save.
    @Test func aNewRevisionIsNeverOneTheMarkAlreadyHolds() throws {
        let book = book(on: "work", revision: 0)
        try defaults.set(book.encoded(), forKey: "profiles.v1")
        defaults.set(1, forKey: "profiles.v1.exported")
        save332 { $0.hidden = ["system:0"] }
        storage(stoppingAfter: 1).finish(load())

        let start = load()

        #expect(start.book.profiles == book.profiles)
        #expect(start.settings.hidden == workSet.hidden)
        expectSettled(start)
    }

    // MARK: Writing

    @Test func aChangeWritesTheBookThenTheLiveSetThenTheMark() {
        var keys = [String]()
        let storage = ProfileStorage(suiteName: suite) { _, key in keys.append(key) }

        storage.save(book(on: "work"), settings: IceSettings())

        #expect(keys == ["profiles.v1", "settings.v1", "profiles.v1.exported"])
    }

    @Test func savingReturnsTheLiveSetOfTheProfileThatIsOnWithTheOtherSettings() {
        var settings = IceSettings()
        settings.names = ["system:1": "One"]
        settings.hidden = ["system:0"]

        let live = storage().save(book(on: "work"), settings: settings)

        #expect(live.hidden == workSet.hidden)
        #expect(live.order == workSet.order)
        #expect(live.names == ["system:1": "One"])
        #expect(live.exportedFor == ProfileTag(profile: "work", revision: 7))
        #expect(live == load().settings)
    }

    @Test func version332LoadsTheLiveSetAndDropsTheTagOnItsNextSave() {
        saved(book(on: "work"))
        #expect(load().settings.exportedFor == ProfileTag(profile: "work", revision: 7))

        #expect(IceSettings332.store(suiteName: suite).load().hidden == workSet.hidden)
        save332 { _ in }

        #expect(DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).load().exportedFor == nil)
    }

    // MARK: A first launch, which may take over what 2.x had

    @Test func aSuiteWithNothingInItMayImport2xSettings() {
        #expect(storage().mayImportLegacySettings)
    }

    @Test func aStoredLiveSetRulesOutImporting2xSettings() {
        put("not settings", in: "settings.v1")
        #expect(!storage().mayImportLegacySettings)
    }

    @Test func aStoredBookRulesOutImporting2xSettingsWithoutALiveSet() {
        saved(book(on: "work"))
        defaults.removeObject(forKey: "settings.v1")
        #expect(!storage().mayImportLegacySettings)

        put("not a book", in: "profiles.v1")
        #expect(!storage().mayImportLegacySettings)
    }

    @Test func with2xDataPresentAndTheLiveSetMissingTheBookWins() {
        let book = saved(book(on: "work"))
        defaults.removeObject(forKey: "settings.v1")

        let start = startAfterImporting2x(["system:5": "hidden"])

        #expect(start.book == book)
        #expect(start.settings.hidden == workSet.hidden)
        #expect(start.book.profile(normal)?.set == normalSet)
    }

    @Test func onAFirstLaunchThe2xChoicesBecomeNormal() {
        let start = startAfterImporting2x(["system:5": "hidden"])

        #expect(start.book.profiles.map(\.id) == [normal])
        #expect(start.settings.hidden == ["system:5"])
        expectSettled(start)
    }

    // MARK: Fixtures

    private let normal = Profile.normalID
    private let normalSet = ProfileSet(hidden: ["system:1", "system:6"], invisible: ["system:6"], order: ["system:6", "system:1"])
    private let workSet = ProfileSet(hidden: ["bundle:com.example.chat"], order: ["bundle:com.example.chat", "system:1"])
    private let travelSet = ProfileSet(hidden: ["system:5"], order: ["system:5", "system:1"])

    /// The choices in `Settings332Fixture.hiddenAndInvisible`.
    private let fixtureSet = ProfileSet(
        hidden: ["system:0", "bundle:com.example.chat", "bundle:com.example.timer"],
        invisible: ["bundle:com.example.timer"],
        order: ["bundle:com.example.notes", "system:6", "bundle:com.example.chat", "bundle:com.example.timer", "system:0"]
    )

    /// Normal, Work and Travel, with `active` on: by hand, or by the rules when there are any.
    private func book(on active: Profile.ID, revision: Int = 7, rules: [ProfileRule] = []) -> ProfileBook {
        ProfileBook(
            revision: revision,
            profiles: [
                Profile(id: normal, name: "Normal", set: normalSet),
                Profile(id: "work", name: "Work", set: workSet),
                Profile(id: "travel", name: "Travel", set: travelSet),
            ],
            choice: rules.isEmpty ? .profile(active) : .automatic,
            active: active,
            hasChosenByHand: true,
            rules: rules
        )
    }

    /// Work is on and Example Notes, with a helper, is an added app that Work and Travel hide.
    private var bookWithAnAddedApp: ProfileBook {
        var book = book(on: "work")
        let app = ResolvedApp(
            bundle: "com.example.notes", name: "Example Notes", path: "/Applications/Notes.app", helpers: ["com.example.notes.helper"]
        )
        book.updateEverySet { settings, id in settings.add(app, as: id == Profile.normalID ? .show : .hide) }
        return book
    }

    // MARK: Helpers

    private func storage(stoppingAfter writes: Int = .max) -> ProfileStorage {
        var left = writes
        return ProfileStorage(suiteName: suite) { [defaults] value, key in
            if left > 0 {
                left -= 1
                defaults.set(value, forKey: key)
            }
        }
    }

    /// What a new launch of the app starts with.
    private func load() -> ProfileStorage.Start {
        ProfileStorage(suiteName: suite).load()
    }

    private func put(_ text: String, in key: String) {
        defaults.set(Data(text.utf8), forKey: key)
    }

    /// Saves `book` with German as the language, stopping after `writes`.
    @discardableResult
    private func saved(_ book: ProfileBook, writes: Int = 3) -> ProfileBook {
        var settings = IceSettings()
        settings.language = "de"
        storage(stoppingAfter: writes).save(book, settings: settings)
        return book
    }

    /// Loads after `change` to `before` was stopped after `writes`.
    private func stopped(
        after writes: Int, from before: ProfileBook, _ change: (inout ProfileBook, inout IceSettings) -> Void
    ) -> ProfileStorage.Start {
        saved(before)
        let start = load()
        var book = start.book
        var settings = start.settings
        change(&book, &settings)
        book.revision += 1
        storage(stoppingAfter: writes).save(book, settings: settings)
        return load()
    }

    /// Replaces the live set with one tagged as given.
    private func tagLiveSet(profile: Profile.ID, revision: Int, hidden: Set<String>) {
        var settings = IceSettings()
        settings.language = "de"
        settings.hidden = hidden
        settings.order = hidden.sorted()
        settings.exportedFor = ProfileTag(profile: profile, revision: revision)
        DragonSettingsStore(suiteName: suite, defaultValue: IceSettings()).save(settings)
    }

    /// Ice 2 3.3.2 loads the settings, someone changes them, and it saves.
    private func save332(_ change: (inout IceSettings332) -> Void) {
        let store = IceSettings332.store(suiteName: suite)
        var settings = store.load()
        change(&settings)
        store.save(settings)
    }

    /// Ice 2 3.2.0 loads the settings, someone changes them, and it saves.
    private func save320(_ change: (inout IceSettings320) -> Void) {
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings320())
        var settings = store.load()
        change(&settings)
        store.save(settings)
    }

    /// Upgrades what 3.3.2 `stored`, then turns on Work, a copy of Normal. Every write finishes.
    @discardableResult
    private func upgradedToWork(_ stored: String) -> ProfileBook {
        put(stored, in: "settings.v1")
        let start = load()
        let settings = ProfileStorage(suiteName: suite).finish(start)
        var book = ProfileBook(
            revision: start.book.revision + 1,
            profiles: start.book.profiles + [
                Profile(id: "work", name: "Work", set: start.book.profile(normal)?.set ?? ProfileSet()),
            ],
            addedApps: start.book.addedApps
        )
        book.choose("work")
        ProfileStorage(suiteName: suite).save(book, settings: settings)
        return book
    }

    /// Replaces the whole suite in one write, as `DragonBackup` does.
    private func restore(_ domain: [String: Any]) {
        defaults.setPersistentDomain(domain, forName: suite)
    }

    /// What the app starts with when 2.x left `sections`: they are imported only when the storage
    /// says that is allowed.
    private func startAfterImporting2x(_ sections: [String: String]) -> ProfileStorage.Start {
        let storage = storage()
        if storage.mayImportLegacySettings,
           let imported = LegacyMigration.settings(fromNativeSections: try? JSONEncoder().encode(sections)) {
            storage.saveSettings(imported)
        }
        return storage.load()
    }

    /// Finishing the start leaves nothing for the next one to do, and changes nothing more.
    private func expectSettled(_ start: ProfileStorage.Start, sourceLocation: SourceLocation = #_sourceLocation) {
        let live = ProfileStorage(suiteName: suite).finish(start)
        let next = load()
        #expect(live == start.settings, sourceLocation: sourceLocation)
        #expect(next.book == start.book, sourceLocation: sourceLocation)
        #expect(next.settings == start.settings, sourceLocation: sourceLocation)
        #expect(next.unwritten.isEmpty, sourceLocation: sourceLocation)
        #expect(next.olderSave == nil, sourceLocation: sourceLocation)
        #expect(next.settings.exportedFor == ProfileTag(profile: start.book.active, revision: start.book.revision), sourceLocation: sourceLocation)
    }

    /// The book is as it was, and only the live set and the mark are written from it.
    @discardableResult
    private func expectExportedAgain(
        _ book: ProfileBook, hiding set: ProfileSet, sourceLocation: SourceLocation = #_sourceLocation
    ) -> ProfileStorage.Start {
        let start = load()
        #expect(start.book == book, sourceLocation: sourceLocation)
        #expect(ProfileSet(liveSet: start.settings) == set, sourceLocation: sourceLocation)
        #expect(start.unwritten == [.liveSet, .mark], sourceLocation: sourceLocation)
        #expect(start.olderSave == nil, sourceLocation: sourceLocation)
        expectSettled(start, sourceLocation: sourceLocation)
        return start
    }

    private func expectDone(_ change: ItemChange, in start: ProfileStorage.Start) {
        let sets = start.book.profiles.map(\.set)
        #expect(sets.count == 3)
        #expect(ProfileSet(liveSet: start.settings) == start.book.profile("work")?.set)
        #expect(start.settings.addedApps == start.book.addedApps)
        switch change {
        case .newItem:
            #expect(sets.allSatisfy { $0.order.last == "bundle:com.example.new" && $0.hidden.contains("bundle:com.example.new") })
        case .addApp:
            #expect(start.settings.addedApps.keys.sorted() == ["com.example.new", "com.example.notes"])
            #expect(sets.allSatisfy { $0.order.last == "bundle:com.example.new" })
        case .locate:
            #expect(start.settings.addedApps["com.example.notes"]?.path == "/Volumes/Apps/Notes.app")
            #expect(sets.map { $0.hidden.contains("bundle:com.example.notes") } == [false, true, true])
        case .remove:
            #expect(start.settings.addedApps.isEmpty)
            #expect(sets.allSatisfy { $0.hidden.isDisjoint(with: ["bundle:com.example.notes", "bundle:com.example.notes.helper"]) })
        }
    }
}

/// The fields 3.1.3 to 3.2.0 store, as listed in their `IceSettings`. 3.0.0 to 3.1.2 lack the last
/// two as well.
private struct IceSettings320: Codable {
    var launchAtLogin = false
    var language: String?
    var showInMenuBar = true
    var hidden: Set<String> = []
    var order: [String] = []
    var names: [String: String] = [:]
    var pausesHidingForAppsMacOSHides = true
    var appsMacOSHides: [String: String] = [:]
}

/// The changes that reach every profile and the added apps.
enum ItemChange: CaseIterable {
    case newItem
    case addApp
    case locate
    case remove

    fileprivate func apply(to book: inout ProfileBook, _ settings: inout IceSettings) {
        switch self {
        case .newItem:
            book.join(["bundle:com.example.new"], hidden: true)
            settings.names["bundle:com.example.new"] = "Example New"
        case .addApp:
            let app = ResolvedApp(bundle: "com.example.new", name: "Example New", path: "/Applications/New.app", helpers: [])
            book.updateEverySet { settings, _ in settings.add(app, as: .hide) }
        case .locate:
            let app = ResolvedApp(bundle: "com.example.notes", name: "Example Notes", path: "/Volumes/Apps/Notes.app", helpers: [])
            book.updateEverySet { settings, _ in settings.relocate("com.example.notes", to: app) }
        case .remove:
            book.updateEverySet { settings, _ in settings.removeAddedApp("com.example.notes") }
        }
    }
}

private extension ProfileBook {
    /// Runs `update` on each profile's choices with the book's added apps.
    mutating func updateEverySet(_ update: (inout IceSettings, Profile.ID) -> Void) {
        var apps = addedApps
        for profile in profiles {
            var settings = IceSettings()
            settings.hidden = profile.set.hidden
            settings.invisible = profile.set.invisible
            settings.order = profile.set.order
            settings.addedApps = addedApps
            update(&settings, profile.id)
            replaceSet(of: profile.id, with: ProfileSet(liveSet: settings))
            apps = settings.addedApps
        }
        addedApps = apps
    }
}
