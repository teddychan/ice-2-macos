//
//  ProfileModelTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// Every change to the profiles through the settings model: which profile is on, what each one
/// holds, what is stored, and what the menu bar is asked to hide.
@MainActor
final class ProfileModelTests {
    private let normal = Profile.normalID
    private let battery = MenuBarItem(id: "system:0", name: "Battery")!
    private let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!

    private let defaults: UserDefaults
    private let suite: String

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfileModel")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    /// Normal hides Bluetooth and Wi-Fi, Work hides Sound, and Travel hides what Normal does in
    /// another order, with Wi-Fi invisible.
    private func model(on active: Profile.ID = Profile.normalID) -> SettingsModel {
        let order = [battery.id, bluetooth.id, sound.id, wifi.id]
        let book = ProfileBook(
            revision: 1,
            profiles: [
                Profile(id: normal, name: "Normal", set: ProfileSet(hidden: [bluetooth.id, wifi.id], order: order)),
                Profile(id: "work", name: "Work", set: ProfileSet(hidden: [sound.id], order: order)),
                Profile(id: "travel", name: "Travel", set: ProfileSet(
                    hidden: [bluetooth.id, wifi.id], invisible: [wifi.id], order: order.reversed()
                )),
            ],
            choice: .profile(active),
            active: active
        )
        ProfileStorage(suiteName: suite).save(book, settings: IceSettings())
        return nextLaunch()
    }

    /// What a new launch of the app starts with.
    private func nextLaunch() -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        return model
    }

    private func set(_ profile: Profile.ID, in model: SettingsModel) -> ProfileSet? {
        model.book.profile(profile)?.set
    }

    /// The live set is that of the profile that is on, and the next launch finds the same.
    private func expectSaved(_ model: SettingsModel, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(ProfileSet(liveSet: model.settings) == set(model.book.active, in: model), sourceLocation: sourceLocation)
        #expect(model.settings.addedApps == model.book.addedApps, sourceLocation: sourceLocation)
        let start = ProfileStorage(suiteName: suite).load()
        #expect(start.book == model.book, sourceLocation: sourceLocation)
        #expect(start.settings == model.settings, sourceLocation: sourceLocation)
        #expect(start.unwritten.isEmpty, sourceLocation: sourceLocation)
    }

    /// A minute, though what these tests wait for takes milliseconds: it runs on the main actor,
    /// which the tests running beside them can hold for seconds on a loaded Mac.
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Switching

    @Test func choosingAProfileTurnsItOnAndIsSaved() {
        let model = model()

        model.choose("work")

        #expect(model.book.active == "work")
        #expect(model.book.choice == .profile("work"))
        #expect(model.settings.hidden == [sound.id])
        expectSaved(model)
    }

    @Test func c4ChoosingTheProfileThatIsOnChangesNoChoice() {
        let model = model()
        let before = model.book.profiles
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.choose(normal)

        #expect(model.book.profiles == before)
        #expect(model.book.hasChosenByHand)
        #expect(changes == 0)
        expectSaved(model)
    }

    @Test func choosingAProfileThatIsGoneChangesNothing() {
        let model = model()
        let before = model.book

        model.choose("gone")

        #expect(model.book == before)
        #expect(model.settings.hidden == [bluetooth.id, wifi.id])
    }

    /// The app closes the Ice Bar then. The Ice menu, and Use in the Profiles pane with VoiceOver or
    /// without, both choose through this function.
    @Test func h6AHandChoiceClosesTheIceBarBeforeItSwitches() {
        let model = model()
        var active: [Profile.ID] = []
        model.onHandChoice = { active.append(model.book.active) }

        model.choose("work")
        #expect(active == [normal])
        model.choose("work")
        #expect(active == [normal, "work"], "also when the profile was on already")

        model.choose("gone")
        model.deleteProfile("travel")
        model.setVisibility(.hide, for: battery)
        #expect(active == [normal, "work"], "none of these is a choice")
    }

    @Test func h1TheMenuBarHearsOfASwitchOnceAndFindsAllOfIt() {
        let model = model()
        var seen: [ProfileSet] = []
        var stored: [ProfileSet] = []
        model.onHiddenChange = { [suite] in
            seen.append(ProfileSet(liveSet: model.settings))
            stored.append(ProfileSet(liveSet: ProfileStorage(suiteName: suite).load().settings))
            #expect(model.book.active == "work")
            #expect(model.hasPendingShown)
        }

        model.choose("work")

        let work = ProfileSet(hidden: [sound.id], order: [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(seen == [work])
        #expect(stored == [work], "it was saved before the menu bar heard")
    }

    @Test func h1ASwitchBetweenProfilesThatHideTheSameIsNotReported() {
        let model = model()
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.choose("travel")

        #expect(model.settings.order == [wifi.id, sound.id, bluetooth.id, battery.id])
        #expect(model.visibility(of: wifi) == .invisible)
        #expect(changes == 0)
        expectSaved(model)
    }

    @Test func h1ASwitchTakesOneNewAssertionAndNoneWhenBothHideTheSame() async {
        let model = model()
        let agent = CountingAgent()
        let controller = MenuBarController(model: model, client: agent.client())
        controller.start()
        defer { controller.quit() }
        await waitUntil { agent.requests.count == 1 && controller.isHidingSettled }
        #expect(agent.requests == [[1, 6]])

        model.choose("travel")
        #expect(agent.requests == [[1, 6]], "Travel hides what Normal does")

        model.choose("work")
        #expect(agent.requests == [[1, 6], [5]])
        await waitUntil { !model.hasPendingShown }
        #expect(agent.requests == [[1, 6], [5]])
        #expect(!agent.wasEverReleased, "the old assertion stays until the new one is confirmed")
    }

    /// Hiding forgets a stale app while it answers a change, which is a change within a change.
    @Test func aChangeMadeWhileTheMenuBarAnswersASwitchKeepsBoth() {
        let model = model()
        model.recordAppsMacOSHides(learned: ["com.example.radio": "1"], forgotten: [])
        model.onHiddenChange = { model.recordAppsMacOSHides(learned: [:], forgotten: ["com.example.radio"]) }

        model.choose("work")

        #expect(model.book.active == "work")
        #expect(model.settings.hidden == [sound.id])
        #expect(model.settings.appsMacOSHides.isEmpty)
        expectSaved(model)
    }

    // MARK: H2: what a change shows is pending

    /// The changes that can show several items at once. Each starts with Bluetooth and Wi-Fi
    /// hidden by the profile that is on, and shows both.
    enum Showing: CaseIterable {
        case choosing
        case deleting
        case saving
    }

    private func show(_ change: Showing, in model: SettingsModel) throws {
        switch change {
        case .choosing:
            model.choose("work")
        case .deleting:
            model.deleteProfile("travel")
        case .saving:
            var draft = try #require(ProfileDraft(editing: normal, in: model.book, rows: model.listedItems))
            draft.setVisibility(.show, for: bluetooth.id)
            draft.setVisibility(.show, for: wifi.id)
            model.save(draft)
        }
    }

    @Test(arguments: Showing.allCases)
    func h2WhatAChangeShowsStaysListedUntilAReadConfirmsIt(_ change: Showing) throws {
        let model = model(on: change == .deleting ? "travel" : normal)
        if change == .deleting {
            // Normal is on after Travel, and shows both here.
            for item in [bluetooth, wifi] {
                model.setVisibility(.show, for: item, in: normal)
            }
        }
        model.update(discovered: [battery, sound])
        let rows = Set(model.listedItems.map(\.id))
        #expect(rows == [battery.id, bluetooth.id, sound.id, wifi.id])
        let readBefore = model.showMark

        try show(change, in: model)

        #expect(!model.isHidden(bluetooth) && !model.isHidden(wifi))
        #expect(model.hasPendingShown)
        #expect(Set(model.listedItems.map(\.id)) == rows)

        // A read that began before the change saw both hidden, so it settles neither.
        model.update(discovered: [battery, sound], readMark: readBefore)
        #expect(model.hasPendingShown)
        #expect(Set(model.listedItems.map(\.id)) == rows)

        // One that began after it does: Bluetooth is back, and Wi-Fi has no icon.
        model.update(discovered: [battery, sound, bluetooth])
        #expect(!model.hasPendingShown)
        #expect(Set(model.listedItems.map(\.id)) == [battery.id, bluetooth.id, sound.id])
    }

    @Test func h2ASwitchThatHidesAPendingItemAgainEndsItsWait() {
        let model = model()
        model.choose("work")
        #expect(model.hasPendingShown)

        model.choose(normal)

        // Sound is what Normal shows and Work hid.
        model.update(discovered: [battery, sound])
        #expect(!model.hasPendingShown)
        #expect(model.listedItems.map(\.id) == [battery.id, bluetooth.id, sound.id, wifi.id])
    }

    @Test func h2AnAddedAppsHelpersGetNoRowWhenASwitchShowsThem() {
        let model = model()
        model.add(notes, as: .hide)
        model.setVisibility(.show, for: notesItem, in: "work")

        model.choose("work")

        #expect(!model.settings.isHidden(notesHelperID))
        #expect(model.listedItems.map(\.id).filter { $0.hasPrefix("bundle:") } == [notesItem.id])
        model.removeAddedApp(notesItem)
        #expect(model.listedItems.map(\.id).filter { $0.hasPrefix("bundle:") }.isEmpty, "Remove takes the row away at once")
    }

    // MARK: E1: a change is for the profile whose rows were on screen

    @Test func e1AChoiceMadeInTheProfileThatWasOnIsSavedThereAlone() {
        let model = model(on: "work")
        let shown = model.book.active
        model.choose(normal)
        let live = model.settings
        let others = [set(normal, in: model), set("travel", in: model)]
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.setVisibility(.invisible, for: battery, in: shown)

        #expect(set("work", in: model)?.hidden == [sound.id, battery.id])
        #expect(set("work", in: model)?.invisible == [battery.id])
        #expect([set(normal, in: model), set("travel", in: model)] == others)
        #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: live))
        #expect(changes == 0)
        expectSaved(model)
    }

    @Test func e1AChoiceForAnAddedAppTakesItsHelpersAlongInThatProfileAlone() {
        let model = model()
        model.add(notes, as: .show)

        model.setVisibility(.hide, for: notesItem, in: "work")

        #expect(set("work", in: model)?.hidden == [sound.id, notesItem.id, notesHelperID])
        #expect(!model.settings.isHidden(notesItem.id))
        expectSaved(model)
    }

    /// It has no row any more, so nothing could show it again.
    @Test func e1AChoiceForAnItemThatBecameAHelperMeanwhileChangesNothing() throws {
        let model = model()
        let helper = try #require(MenuBarItem(id: notesHelperID, name: "NotesAgent"))
        model.update(discovered: [helper])
        model.add(notes, as: .show)
        let before = model.book

        model.setVisibility(.hide, for: helper, in: normal)
        model.setVisibility(.hide, for: helper, in: "work")

        #expect(model.book == before)
    }

    @Test func e1AMoveInTheProfileThatWasOnIsSavedThereAlone() {
        let model = model(on: "work")
        model.update(discovered: [battery, bluetooth, sound, wifi])
        let move = ProfileMove(profile: "work", item: wifi.id, place: .before(battery.id))
        model.choose(normal)
        // By now the menu bar has settled, and Bluetooth and Wi-Fi, which Normal hides, are gone.
        model.update(discovered: [battery, sound])
        let live = model.settings

        model.move(move)

        #expect(set("work", in: model)?.order == [wifi.id, battery.id, bluetooth.id, sound.id])
        #expect(set(normal, in: model)?.order == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(ProfileSet(liveSet: model.settings) == ProfileSet(liveSet: live))
        expectSaved(model)
    }

    @Test func e1ADropInTheIceBarIsSavedInTheProfileItShowed() {
        let model = model()
        model.setVisibility(.hide, for: battery, in: normal)
        // The Ice Bar showed Battery, Bluetooth and Wi-Fi, not Sound.
        let move = ProfileMove(profile: normal, item: wifi.id, place: .before(battery.id))
        model.choose("work")

        model.moveInIceBar(move)

        #expect(set(normal, in: model)?.order == [wifi.id, battery.id, sound.id, bluetooth.id], "Sound keeps its place")
        #expect(set("work", in: model)?.order == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(model.settings.order == set("work", in: model)?.order)
        expectSaved(model)
    }

    @Test func e1AMoveWhoseProfileItemOrNeighbourIsGoneChangesNothing() {
        let model = model()
        model.update(discovered: [battery, sound])
        let before = model.book

        model.move(ProfileMove(profile: "gone", item: wifi.id, place: .end))
        model.move(ProfileMove(profile: normal, item: "bundle:com.example.gone", place: .end))
        model.move(ProfileMove(profile: normal, item: wifi.id, place: .before("bundle:com.example.gone")))
        // The Ice Bar doesn't show Sound, so nothing was dropped onto it.
        model.moveInIceBar(ProfileMove(profile: normal, item: wifi.id, place: .before(sound.id)))
        model.setVisibility(.hide, for: sound, in: "gone")

        #expect(model.book == before)
    }

    /// Reads can't see what the menu bar hides now, so a profile that shows it lists it all the same.
    @Test func aProfileThatIsNotOnListsWhatItShowsAndTheMenuBarHides() {
        let model = model()
        model.update(discovered: [battery, sound])

        #expect(model.listedItems(in: "work").map(\.id) == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(model.listedItems(in: normal) == model.listedItems)
        #expect(model.listedItems(in: "gone").isEmpty)
    }

    // MARK: Changes in the profile that is on

    @Test func choicesAndMovesInTheProfileThatIsOnLeaveTheOthersAlone() {
        let model = model(on: "work")
        model.update(discovered: [battery, bluetooth, sound, wifi])
        let normalSet = set(normal, in: model)

        model.setVisibility(.hide, for: battery)
        model.setHidden(true, for: wifi)
        model.move(ProfileMove(profile: "work", item: wifi.id, place: .before(battery.id)))
        #expect(set("work", in: model)?.order == [wifi.id, battery.id, bluetooth.id, sound.id])
        model.moveInIceBar(ProfileMove(profile: "work", item: wifi.id, place: .after(sound.id)))

        #expect(set("work", in: model)?.order == [battery.id, sound.id, bluetooth.id, wifi.id], "Bluetooth isn't in the Ice Bar")
        #expect(set("work", in: model)?.hidden == [battery.id, sound.id, wifi.id])
        #expect(set(normal, in: model) == normalSet)
        expectSaved(model)
    }

    // MARK: New, edit, delete

    @Test func c6ANewProfileIsACopyOfTheChoicesOnNowAndIsNotTurnedOn() throws {
        let model = model(on: "work")
        var changes = 0
        model.onHiddenChange = { changes += 1 }
        var draft = ProfileDraft(newIn: model.book, rows: model.listedItems)
        draft.name = "Evening"

        let id = try #require(model.save(draft))

        #expect(model.book.profile(id)?.name == "Evening")
        #expect(set(id, in: model) == set("work", in: model))
        #expect(model.book.active == "work")
        #expect(changes == 0)
        expectSaved(model)
    }

    @Test func e2SavingTheProfileThatIsOnAppliesAsOneChangeAndKeepsAnItemFoundMeanwhile() throws {
        let model = model()
        model.update(discovered: [battery, sound])
        var draft = try #require(ProfileDraft(editing: normal, in: model.book, rows: model.listedItems))
        draft.setVisibility(.hide, for: battery.id)
        draft.setVisibility(.hide, for: sound.id)
        draft.move(ProfileMove(profile: normal, item: wifi.id, place: .before(battery.id)))
        let chat = try #require(MenuBarItem(id: "bundle:com.example.chat", name: "Chat"))
        model.update(discovered: [battery, sound, chat])
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        #expect(model.save(draft) == normal)

        #expect(changes == 1)
        #expect(model.settings.hidden == [battery.id, bluetooth.id, sound.id, wifi.id])
        #expect(model.settings.order == [wifi.id, battery.id, bluetooth.id, sound.id, chat.id])
        expectSaved(model)
    }

    @Test func e2SavingAnotherProfileChangesNothingOnScreen() throws {
        let model = model()
        model.update(discovered: [battery, sound])
        let live = ProfileSet(liveSet: model.settings)
        var changes = 0
        model.onHiddenChange = { changes += 1 }
        var draft = try #require(ProfileDraft(editing: "work", in: model.book, rows: model.listedItems(in: "work")))
        draft.name = "Office"
        draft.setVisibility(.hide, for: battery.id)

        model.save(draft)

        #expect(model.book.profile("work")?.name == "Office")
        #expect(set("work", in: model)?.hidden == [battery.id, sound.id])
        #expect(ProfileSet(liveSet: model.settings) == live)
        #expect(changes == 0)
        #expect(!model.hasPendingShown)
        expectSaved(model)
    }

    @Test func savingAProfileDeletedMeanwhileChangesNothing() throws {
        let model = model()
        let draft = try #require(ProfileDraft(editing: "work", in: model.book, rows: model.listedItems(in: "work")))
        model.deleteProfile("work")
        let before = model.book

        #expect(model.save(draft) == nil)
        #expect(model.book == before)
    }

    @Test func deletingTheProfileThatIsOnTurnsNormalOnAndLeavesItsChoicesAlone() {
        let model = model(on: "work")
        let normalSet = set(normal, in: model)
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.deleteProfile("work")

        #expect(model.book.profiles.map(\.id) == [normal, "travel"])
        #expect(model.book.active == normal)
        #expect(set(normal, in: model) == normalSet)
        #expect(model.settings.hidden == [bluetooth.id, wifi.id])
        #expect(changes == 1)
        expectSaved(model)
    }

    @Test func normalCantBeDeleted() {
        let model = model()
        let before = model.book
        model.deleteProfile(normal)
        #expect(model.book == before)
    }

    // MARK: Settings outside the book

    @Test func aSettingOutsideTheBookLeavesTheBookAndTheTagAlone() {
        let model = model(on: "work")
        let book = defaults.data(forKey: "profiles.v1")
        let tag = model.settings.exportedFor
        #expect(tag == ProfileTag(profile: "work", revision: model.book.revision))

        model.languageChanged(to: .ru)
        model.showInMenuBar = false
        model.hideNewItems = true
        model.pausesHidingForAppsMacOSHides = false

        #expect(defaults.data(forKey: "profiles.v1") == book)
        #expect(model.settings.exportedFor == tag)
        let next = nextLaunch()
        #expect(next.settings.language == "ru")
        #expect(!next.showInMenuBar && next.hideNewItems && !next.pausesHidingForAppsMacOSHides)
        #expect(next.book == model.book)
        expectSaved(model)
    }

    @Test func aReadThatFindsNothingNewWritesNothing() {
        let model = model()
        model.update(discovered: [battery, sound])
        let revision = model.book.revision

        model.update(discovered: [battery, sound])

        #expect(model.book.revision == revision)
        expectSaved(model)
    }

    // MARK: Work that finishes after a switch

    private let notes = ResolvedApp(
        bundle: "com.example.notes", name: "Notes", path: "/nowhere/Notes.app", helpers: ["com.example.notes.agent"]
    )
    private let notesItem = MenuBarItem(id: "bundle:com.example.notes", name: "Notes")!
    private let notesHelperID = "bundle:com.example.notes.agent"

    /// Notes is an added app that Normal hides, Work shows and Travel makes invisible.
    private func modelWithNotes() -> SettingsModel {
        let model = model()
        model.add(notes, as: .hide)
        model.setVisibility(.show, for: notesItem, in: "work")
        model.setVisibility(.invisible, for: notesItem, in: "travel")
        return model
    }

    /// What `id` is set to in Normal, Work and Travel.
    private func choices(_ id: String, in model: SettingsModel) -> [ItemVisibility?] {
        [normal, "work", "travel"].map { set($0, in: model)?.visibility(of: id) }
    }

    @Test func aReadThatEndsAfterASwitchLeavesTheSwitchAndReachesEveryProfile() {
        let model = model()
        model.hideNewItems = true
        let mark = model.showMark
        let chat = MenuBarItem(id: "bundle:com.example.chat", name: "Chat")!
        model.choose("work")

        model.update(discovered: [battery, sound, chat], readMark: mark)

        #expect(model.book.active == "work")
        #expect(model.settings.hidden == [sound.id, chat.id])
        #expect(choices(chat.id, in: model) == [.hide, .hide, .hide])
        #expect(set(normal, in: model)?.hidden == [bluetooth.id, wifi.id, chat.id])
        expectSaved(model)
    }

    @Test func aHelperAdoptedAfterASwitchFollowsItsAppInEveryProfile() {
        let model = modelWithNotes()
        let snapshot = model.adoptionSnapshot()
        model.choose("work")

        model.applyAdoptions(["com.example.notes": ["com.example.notes.sync"]], from: snapshot)

        #expect(model.book.active == "work")
        #expect(choices("bundle:com.example.notes.sync", in: model) == [.hide, .show, .invisible])
        #expect(choices(notesItem.id, in: model) == [.hide, .show, .invisible])
        #expect(model.settings.addedApps["com.example.notes"]?.helpers == ["com.example.notes.agent", "com.example.notes.sync"])
        expectSaved(model)
    }

    @Test func aLocateThatFinishesAfterASwitchLeavesTheSwitchAndReachesEveryProfile() throws {
        let model = modelWithNotes()
        let claim = try #require(model.beginLocate(notesItem))
        model.choose("work")

        model.finishLocate(claim, with: ResolvedApp(
            bundle: "com.example.notes", name: "Notes", path: "/moved/Notes.app",
            helpers: ["com.example.notes.agent", "com.example.notes.sync"]
        ))

        #expect(model.book.active == "work")
        #expect(model.book.addedApps["com.example.notes"]?.path == "/moved/Notes.app")
        #expect(choices(notesItem.id, in: model) == [.hide, .show, .invisible])
        #expect(choices("bundle:com.example.notes.sync", in: model) == [.hide, .show, .invisible])
        expectSaved(model)
    }

    @Test func aDiskCheckThatFinishesAfterASwitchLeavesTheSwitchAndHoldsForEveryProfile() async {
        let bundle = "com.example.gone.\(UUID().uuidString)"
        let model = model()
        // Add starts the check, which can't finish before this test waits.
        model.add(ResolvedApp(bundle: bundle, name: "Gone", path: "/nowhere/Gone.app", helpers: []), as: .hide)
        model.choose("work")
        let settings = model.settings
        #expect(model.missingAddedApps.isEmpty)

        await waitUntil { model.missingAddedApps.contains(bundle) }

        #expect(model.settings == settings)
        for profile in [normal, "work", "travel"] {
            model.choose(profile)
            let row = model.listedItems.first { $0.bundleIdentifier == bundle }
            #expect(row.flatMap(model.addedAppStatus) == .notFound)
        }
    }

    @Test func removeShowsTheAppAndItsHelpersInEveryProfile() {
        let model = modelWithNotes()
        model.choose("work")

        model.removeAddedApp(notesItem)

        #expect(model.book.active == "work")
        #expect(model.book.addedApps.isEmpty)
        #expect(choices(notesItem.id, in: model) == [.show, .show, .show])
        #expect(choices(notesHelperID, in: model) == [.show, .show, .show])
        expectSaved(model)
    }

    // MARK: A learned helper after Remove

    /// Notes was added and shown, Ice learned its helper, Notes quit, and Remove freed the helper,
    /// which has a row of its own from then on. Normal is on.
    private func modelWithAFreedHelper() -> SettingsModel {
        let model = model()
        model.add(notes, as: .show)
        model.recordAppsMacOSHides(learned: ["com.example.notes.agent": "1"], forgotten: [])
        model.update(discovered: [battery, sound])
        model.removeAddedApp(notesItem)
        return model
    }

    private func rows(_ profile: Profile.ID, in model: SettingsModel) -> [String] {
        model.listedItems(in: profile).map(\.id)
    }

    @Test(arguments: [Profile.normalID, "work"])
    func afterRemoveFreedALearnedHelperTheRowsCanStillBeMoved(in profile: Profile.ID) throws {
        let model = modelWithAFreedHelper()
        let before = rows(profile, in: model)
        #expect(before.contains(notesHelperID))
        let last = try #require(before.last)

        model.move(ProfileMove(profile: profile, item: last, place: .before(before[0])))

        #expect(rows(profile, in: model) == [last] + before.dropLast())
        expectSaved(model)
    }

    @Test(arguments: [Profile.normalID, "work"])
    func aFreedHelperSetToHideAndForgottenKeepsItsRow(in profile: Profile.ID) throws {
        let model = modelWithAFreedHelper()
        let helper = try #require(MenuBarItem(id: notesHelperID, name: ""))

        model.setVisibility(.hide, for: helper, in: profile)
        model.forgetAppMacOSHides("com.example.notes.agent")

        #expect(set(profile, in: model)?.hidden.contains(notesHelperID) == true)
        let withoutRow = set(profile, in: model)?.hidden.subtracting(rows(profile, in: model))
        #expect(withoutRow == [], "nothing could show it again")
    }

    @Test(arguments: [Profile.normalID, "work"])
    func afterRemoveFreedALearnedHelperAnOrderMadeInTheSheetIsSaved(in profile: Profile.ID) throws {
        let model = modelWithAFreedHelper()
        var draft = try #require(model.profileDraft(editing: profile))
        let last = try #require(draft.rows.last)
        draft.move(ProfileMove(profile: profile, item: last.id, place: .before(draft.rows[0].id)))
        #expect(draft.rows.first == last)

        model.save(draft)

        #expect(rows(profile, in: model) == draft.rows.map(\.id))
        expectSaved(model)
    }

    /// With the pause off nothing is learned, but what macOS hides has a row all the same.
    @Test func aFreedHelperMacOSHidesWithThePauseOffHasAPlaceToo() {
        let model = model()
        model.pausesHidingForAppsMacOSHides = false
        model.add(notes, as: .show)
        model.update(discovered: [battery, sound], hiddenByMacOS: [notesHelperID])

        model.removeAddedApp(notesItem)

        #expect(model.listedItems.map(\.id).contains(notesHelperID))
        for profile in [normal, "work", "travel"] {
            #expect(set(profile, in: model)?.order.suffix(2) == [notesItem.id, notesHelperID])
        }
    }

    /// The pause is off, and Notes, with an icon drawn by its helper, is on Hide in every profile.
    /// So Ice doesn't know at Remove that macOS will drop the helper's icon. Normal is on.
    @Test(arguments: [Profile.normalID, "work"])
    func aHelperMacOSHidesOnlyAfterRemoveCanBeMovedAndHidden(in profile: Profile.ID) throws {
        let model = model()
        model.pausesHidingForAppsMacOSHides = false
        model.add(notes, as: .hide)
        model.setVisibility(.hide, for: notesItem, in: "work")
        model.update(discovered: [battery, sound])
        let helper = try #require(MenuBarItem(id: notesHelperID, name: ""))

        model.removeAddedApp(notesItem)
        model.update(discovered: [battery, sound], hiddenByMacOS: [notesHelperID])

        #expect(rows(profile, in: model).contains(notesHelperID))
        #expect(model.rowProblems(in: profile) == [])
        model.move(ProfileMove(profile: profile, item: notesHelperID, place: .before(battery.id)))
        #expect(rows(profile, in: model).first == notesHelperID)

        model.setVisibility(.hide, for: helper, in: profile)
        model.update(discovered: [battery, sound])
        #expect(rows(profile, in: model).first == notesHelperID)
        #expect(model.rowProblems(in: profile) == [])

        let next = nextLaunch()
        #expect(rows(profile, in: next).first == notesHelperID, "also after a relaunch")
        #expect(next.rowProblems(in: profile) == [])
    }

    /// It isn't new: Remove showed it.
    @Test(arguments: [Profile.normalID, "work"])
    func i3AFreedHelperSeenLaterStaysShownThoughTheDefaultIsHide(in profile: Profile.ID) throws {
        let model = model()
        model.hideNewItems = true
        model.add(notes, as: .hide)
        model.update(discovered: [battery, sound])

        model.removeAddedApp(notesItem)
        let helper = try #require(MenuBarItem(id: notesHelperID, name: "NotesAgent"))
        model.update(discovered: [battery, sound, helper])

        #expect(set(profile, in: model)?.visibility(of: notesHelperID) == .show)
        #expect(model.rowProblems(in: profile) == [])
    }

    /// Ice never saw it on screen, only that macOS hides it.
    @Test(arguments: [Profile.normalID, "work"], [true, false])
    func i1AnAppFirstSeenHiddenByMacOSJoinsAsANewItem(in profile: Profile.ID, hideNewItems: Bool) {
        let model = model()
        model.hideNewItems = hideNewItems
        let radio = "bundle:com.example.radio"

        model.update(discovered: [battery, sound], hiddenByMacOS: [radio])

        #expect(set(profile, in: model)?.order.last == radio)
        #expect(set(profile, in: model)?.visibility(of: radio) == (hideNewItems ? .hide : .show))
        #expect(model.rowProblems(in: profile) == [])
        model.hideNewItems.toggle()
        model.update(discovered: [battery, sound])
        #expect(set(profile, in: model)?.visibility(of: radio) == (hideNewItems ? .hide : .show), "as the default was then")
        #expect(model.rowProblems(in: profile) == [])
        expectSaved(model)
    }
}

/// Stands in for MenuBarAgent: confirms each assertion at once, and records the system items each
/// one was asked to hide.
private final class CountingAgent: @unchecked Sendable {
    private(set) var requests: [Set<Int>] = []
    private(set) var wasEverReleased = false
    private var held = 0

    @MainActor
    func client() -> MenuBarAgentClient {
        var client = MenuBarAgentClient(
            isAvailable: { true },
            isTrusted: { true },
            snapshot: { _ in
                MenuBarAgentClient.Snapshot(
                    rows: [["identifier": "com.apple.menuextra.clock", "name": "Clock"]], isComplete: true
                )
            },
            activate: { [self] systemItems, _, completion in
                requests.append(Set(0...8).subtracting(systemItems))
                held += 1
                completion(nil)
                return NSObject()
            },
            invalidate: { [self] assertion in
                if assertion != nil {
                    held -= 1
                    wasEverReleased = wasEverReleased || held == 0
                }
            }
        )
        client.settleTime = .zero
        client.recheckDelay = .milliseconds(20)
        client.readWindow = .seconds(30)
        client.installsEventTap = false
        client.camera = CameraHardware(
            devices: { [] }, isRunning: { _ in false }, addListener: { _, _, _ in true }, removeListener: { _, _, _ in }
        )
        client.appsWithoutDockIcon = { [] }
        client.runningApps = { [] }
        return client
    }
}
