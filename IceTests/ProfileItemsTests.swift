//
//  ProfileItemsTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// Changes to the items reach every profile: what each one shows, hides and lists after it, also
/// a profile that was never on.
struct ProfileItemsTests {
    private static let everyProfile = [Profile.normalID, "work", "travel"]

    private let chat = MenuBarItem(id: "bundle:com.example.chat", name: "Chat")!
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let notes = ResolvedApp(
        bundle: "com.example.notes",
        name: "Notes",
        path: "/Applications/Notes.app",
        helpers: ["com.example.notes.agent"]
    )
    private let notesID = "bundle:com.example.notes"
    private let agentID = "bundle:com.example.notes.agent"
    private let agent = MenuBarItem(id: "bundle:com.example.notes.agent", name: "NotesAgent")!

    /// A book and the settings beside it, as the app holds them.
    private struct State: Equatable {
        var book: ProfileBook
        var settings: IceSettings

        /// The settings the menu bar and Settings would read with `profile` on.
        func live(_ profile: Profile.ID) -> IceSettings {
            var book = book
            book.choose(profile)
            return book.exported(into: settings)
        }

        /// What Settings shows for `id` in Normal, Work and Travel.
        func choices(_ id: String) -> [ItemVisibility] {
            everyProfile.map { live($0).visibility(of: id) }
        }

        func orders() -> [[String]] {
            everyProfile.map { live($0).order }
        }

        /// The rows Settings lists in Normal, Work and Travel.
        func rows(discovered: [MenuBarItem] = []) -> [[String]] {
            everyProfile.map { live($0).listedItems(discovered: discovered).map(\.id) }
        }
    }

    /// Chat is shown in Normal, hidden in Work and invisible in Travel. Only `active` was ever on.
    private func start(active: Profile.ID = Profile.normalID, hideNewItems: Bool = false) -> State {
        var settings = IceSettings()
        settings.hideNewItems = hideNewItems
        let book = ProfileBook(
            profiles: [
                Profile(id: Profile.normalID, name: "Normal", set: ProfileSet(order: [chat.id, sound.id])),
                Profile(id: "work", name: "Work", set: ProfileSet(hidden: [chat.id], order: [sound.id, chat.id])),
                Profile(id: "travel", name: "Travel", set: ProfileSet(hidden: [chat.id], invisible: [chat.id], order: [chat.id])),
            ],
            choice: .profile(active),
            active: active
        )
        return State(book: book, settings: book.exported(into: settings))
    }

    /// ``start(active:hideNewItems:)`` with Notes added: shown in Normal, hidden in Work and
    /// invisible in Travel.
    private func startWithNotes(active: Profile.ID = Profile.normalID) -> State {
        var state = start()
        for (profile, visibility) in zip(Self.everyProfile, [ItemVisibility.show, .hide, .invisible]) {
            state.book.choose(profile)
            state.book.add(notes, as: visibility, settings: &state.settings)
        }
        state.book.choose(active)
        state.settings = state.book.exported(into: state.settings)
        return state
    }

    private func resolved(_ bundle: String, name: String, helpers: [String] = []) -> ResolvedApp {
        ResolvedApp(bundle: bundle, name: name, path: "/Applications/\(name).app", helpers: helpers)
    }

    // MARK: I1: a new item

    @Test(arguments: everyProfile)
    func i1ANewItemJoinsTheEndOfEveryProfileShownByDefault(active: Profile.ID) {
        var state = start(active: active)
        let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!

        state.book.merge(discovered: [clock, chat], settings: &state.settings)

        #expect(state.orders() == [[chat.id, sound.id, clock.id], [sound.id, chat.id, clock.id], [chat.id, clock.id]])
        #expect(state.choices(clock.id) == [.show, .show, .show])
        #expect(state.choices(chat.id) == [.show, .hide, .invisible])
        #expect(state.settings.names[clock.id] == "Clock")
        #expect(state.settings == state.live(active), "the settings given back are those of the profile that is on")
    }

    @Test(arguments: everyProfile)
    func i1ANewItemIsHiddenInEveryProfileWhenThatIsTheDefaultThen(active: Profile.ID) {
        var state = start(active: active, hideNewItems: true)
        let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!
        state.book.merge(discovered: [clock], settings: &state.settings)
        state.settings.hideNewItems = false

        state.book.merge(discovered: [clock, chat], settings: &state.settings)

        #expect(state.choices(clock.id) == [.hide, .hide, .hide])
        #expect(state.choices(chat.id) == [.show, .hide, .invisible], "Chat isn't new, so the default doesn't touch it")
    }

    @Test(arguments: everyProfile)
    func i1AnItemOneProfileHoldsJoinsOnlyTheOthers(active: Profile.ID) {
        var state = start(active: active, hideNewItems: true)

        state.book.merge(discovered: [sound], settings: &state.settings)

        #expect(state.orders() == [[chat.id, sound.id], [sound.id, chat.id], [chat.id, sound.id]])
        #expect(state.choices(sound.id) == [.show, .show, .hide], "Normal and Work already showed Sound")
    }

    @Test(arguments: everyProfile)
    func i1ALearnedAppJoinsEveryProfileWithTheDefault(active: Profile.ID) {
        var state = start(active: active, hideNewItems: true)
        let learned = ["com.example.clock": "1", "com.example.chat": "7"]

        state.book.recordAppsMacOSHides(learned: learned, settings: &state.settings)

        #expect(state.choices("bundle:com.example.clock") == [.hide, .hide, .hide])
        #expect(state.orders().map(\.last) == Array(repeating: "bundle:com.example.clock", count: 3))
        #expect(state.choices(chat.id) == [.show, .hide, .invisible])
        #expect(state.settings.appsMacOSHides == learned)

        state.book.recordAppsMacOSHides(learned: [:], forgotten: ["com.example.clock"], settings: &state.settings)
        #expect(state.settings.appsMacOSHides == ["com.example.chat": "7"])
    }

    @Test(arguments: everyProfile)
    func aLearnedHelperIsNotANewItem(active: Profile.ID) {
        var state = startWithNotes(active: active)
        state.settings.hideNewItems = true
        let orders = state.orders()

        state.book.recordAppsMacOSHides(learned: ["com.example.notes.agent": "1"], settings: &state.settings)

        #expect(state.orders() == orders)
        #expect(state.choices(agentID) == [.show, .hide, .invisible], "it follows Notes, not the default for new items")
        #expect(state.settings.appsMacOSHides == ["com.example.notes.agent": "1"])
    }

    // MARK: I2: Add App

    @Test(arguments: everyProfile)
    func i2AddAppAppliesTheChosenVisibilityOnlyToTheProfileThatIsOn(active: Profile.ID) {
        var state = start(active: active)

        state.book.add(notes, as: .invisible, settings: &state.settings)

        let expected = Self.everyProfile.map { $0 == active ? ItemVisibility.invisible : .show }
        #expect(state.choices(notesID) == expected)
        #expect(state.choices(agentID) == expected)
        #expect(state.orders() == [[chat.id, sound.id, notesID], [sound.id, chat.id, notesID], [chat.id, notesID]])
        #expect(state.rows().allSatisfy { $0.contains(notesID) }, "listed in every profile while it isn't running")
        #expect(state.settings.names[notesID] == "Notes")
        #expect(state.settings == state.live(active))
    }

    @Test(arguments: everyProfile)
    func i2InTheOtherProfilesANewAppTakesTheDefault(active: Profile.ID) {
        var state = start(active: active, hideNewItems: true)

        state.book.add(notes, as: .show, settings: &state.settings)

        let expected = Self.everyProfile.map { $0 == active ? ItemVisibility.show : .hide }
        #expect(state.choices(notesID) == expected)
        #expect(state.choices(agentID) == expected)
    }

    @Test func i2InTheOtherProfilesAnAppAlreadyListedKeepsItsChoiceAndPlace() {
        var state = start(hideNewItems: true)
        let app = resolved("com.example.chat", name: "Chat", helpers: ["com.example.chat.helper"])

        state.book.add(app, as: .hide, settings: &state.settings)

        #expect(state.choices(chat.id) == [.hide, .hide, .invisible])
        #expect(state.choices("bundle:com.example.chat.helper") == [.hide, .hide, .invisible])
        #expect(state.orders() == start().orders())
    }

    @Test func addingAnAppWhoseHelperIsListedTakesTheHelpersPlaceAndChoice() {
        var state = start()
        // The agent's row is hidden in Work and unknown in Travel, which holds it nowhere.
        state.book.replaceSet(of: Profile.normalID, with: ProfileSet(order: [agentID, chat.id]))
        state.book.replaceSet(of: "work", with: ProfileSet(hidden: [agentID], order: [sound.id, agentID, chat.id]))

        state.book.add(notes, as: .invisible, discovered: [agent], settings: &state.settings)

        #expect(state.orders() == [[notesID, chat.id], [sound.id, notesID, chat.id], [chat.id, notesID]])
        #expect(state.choices(notesID) == [.invisible, .hide, .show], "the icon hidden in Work stays hidden there")
        #expect(state.choices(agentID) == [.invisible, .hide, .show])
        #expect(state.book.addedApps["com.example.notes"]?.iconBundle == "com.example.notes.agent")
    }

    @Test func withSeveralHelpersListedTheAppTakesThePlaceAndChoiceOfTheFirstOne() {
        var state = start()
        let updaterID = "bundle:com.example.notes.updater"
        let app = resolved(notes.bundle, name: "Notes", helpers: ["com.example.notes.agent", "com.example.notes.updater"])
        state.book.replaceSet(of: "work", with: ProfileSet(hidden: [agentID], order: [updaterID, sound.id, agentID]))
        state.book.replaceSet(of: "travel", with: ProfileSet(
            hidden: [agentID, updaterID],
            invisible: [agentID],
            order: [chat.id, agentID, sound.id, updaterID]
        ))

        state.book.add(app, as: .hide, settings: &state.settings)

        #expect(state.orders() == [[chat.id, sound.id, notesID], [notesID, sound.id], [chat.id, notesID, sound.id]])
        for id in [notesID, agentID, updaterID] {
            #expect(state.choices(id) == [.hide, .show, .invisible])
        }
    }

    @Test func aListedHelpersChoiceWinsOverTheDefaultForNewItems() {
        var state = start(hideNewItems: true)
        state.book.replaceSet(of: "work", with: ProfileSet(order: [agentID, sound.id]))

        state.book.add(notes, as: .invisible, settings: &state.settings)

        #expect(state.choices(notesID) == [.invisible, .show, .hide], "shown in Work, and new to Travel")
    }

    @Test func addingAHelperOfAnAddedAppSetsTheAppOnlyInTheProfileThatIsOn() {
        var state = startWithNotes()
        let orders = state.orders()

        state.book.add(resolved("com.example.notes.agent", name: "NotesAgent"), as: .hide, settings: &state.settings)

        #expect(state.choices(notesID) == [.hide, .hide, .invisible])
        #expect(state.choices(agentID) == [.hide, .hide, .invisible])
        #expect(state.orders() == orders)
        #expect(state.book.addedApps.keys.sorted() == ["com.example.notes"])
    }

    @Test func addingAnAppThatHoldsAnAddedAppKeepsEachProfilesChoice() {
        var state = startWithNotes()
        let suite = resolved("com.example.suite", name: "Suite", helpers: ["com.example.notes"])

        state.book.add(suite, as: .show, settings: &state.settings)

        #expect(state.book.addedApps.keys.sorted() == ["com.example.suite"])
        for id in ["bundle:com.example.suite", notesID, agentID] {
            #expect(state.choices(id) == [.show, .hide, .invisible])
        }
        #expect(state.rows().allSatisfy { !$0.contains(notesID) && !$0.contains(agentID) })
    }

    @Test func anAppThatCannotBeAddedChangesNoProfile() {
        var state = start()
        let before = state
        state.book.add(resolved("com.apple.Safari", name: "Safari"), as: .hide, settings: &state.settings)
        #expect(state == before)
    }

    // MARK: I3: Locate

    @Test(arguments: everyProfile)
    func i3LocatingTheSameAppKeepsEachProfilesChoice(active: Profile.ID) {
        var state = startWithNotes(active: active)
        let orders = state.orders()
        let moved = ResolvedApp(bundle: notes.bundle, name: "Notes", path: "/Users/me/Notes.app", helpers: ["com.example.notes.updater"])

        state.book.relocate(notes.bundle, to: moved, settings: &state.settings)

        for id in [notesID, agentID, "bundle:com.example.notes.updater"] {
            #expect(state.choices(id) == [.show, .hide, .invisible])
        }
        #expect(state.orders() == orders)
        #expect(state.book.addedApps[notes.bundle]?.path == "/Users/me/Notes.app")
        #expect(state.settings == state.live(active))
    }

    @Test(arguments: everyProfile)
    func i3LocatingAnotherAppKeepsEachProfilesChoiceAndPlace(active: Profile.ID) {
        var state = startWithNotes(active: active)
        let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!
        state.book.merge(discovered: [clock], settings: &state.settings)
        let memo = resolved("com.example.memo", name: "Memo", helpers: ["com.example.memo.agent"])

        state.book.relocate(notes.bundle, to: memo, settings: &state.settings)

        #expect(state.choices("bundle:com.example.memo") == [.show, .hide, .invisible])
        #expect(state.choices("bundle:com.example.memo.agent") == [.show, .hide, .invisible])
        #expect(state.choices(notesID) == [.show, .show, .show], "the old app is out of hiding everywhere")
        #expect(state.choices(agentID) == [.show, .show, .show])
        #expect(state.rows() == [
            ["bundle:com.example.memo"],
            [chat.id, "bundle:com.example.memo"],
            [chat.id, "bundle:com.example.memo"],
        ])
        #expect(state.rows(discovered: [clock]).allSatisfy { $0.suffix(2) == ["bundle:com.example.memo", clock.id] })
        #expect(state.settings.names["bundle:com.example.memo"] == "Memo")
    }

    @Test func locatingAHelperOfAnotherAddedAppGivesItNoRow() {
        var state = startWithNotes()
        state.book.add(resolved("com.example.memo", name: "Memo"), as: .hide, settings: &state.settings)

        state.book.relocate("com.example.memo", to: resolved("com.example.notes.agent", name: "NotesAgent"), settings: &state.settings)

        #expect(state.orders().allSatisfy { !$0.contains(agentID) })
        #expect(state.book.addedApps.keys.sorted() == ["com.example.notes"])
    }

    @Test(arguments: everyProfile)
    func locatingAHelperOfAnotherAddedAppSetsThatAppOnlyInTheProfileThatIsOn(active: Profile.ID) {
        var state = startWithNotes(active: active)
        // Shown in the other profiles.
        state.book.add(resolved("com.example.memo", name: "Memo"), as: .invisible, settings: &state.settings)
        var expected = state.choices(notesID)
        expected[Self.everyProfile.firstIndex(of: active)!] = .invisible

        state.book.relocate("com.example.memo", to: resolved("com.example.notes.agent", name: "NotesAgent"), settings: &state.settings)

        #expect(state.choices(notesID) == expected)
        #expect(state.choices(agentID) == expected)
        #expect(state.settings == state.live(active))
    }

    // MARK: I3: Remove

    @Test(arguments: everyProfile)
    func i3RemoveShowsTheAppAndItsHelpersInEveryProfile(active: Profile.ID) {
        var state = startWithNotes(active: active)

        state.book.removeAddedApp(notes.bundle, settings: &state.settings)

        #expect(state.choices(notesID) == [.show, .show, .show])
        #expect(state.choices(agentID) == [.show, .show, .show])
        #expect(state.book.addedApps.isEmpty)
        #expect(state.settings == state.live(active))
        #expect(state.rows() == [[], [chat.id], [chat.id]], "Notes left the list")
        #expect(state.orders() == [
            [chat.id, sound.id, notesID, agentID],
            [sound.id, chat.id, notesID, agentID],
            [chat.id, notesID, agentID],
        ], "and keeps its place for when it shows an icon, its helper right after it")
    }

    /// ``startWithNotes(active:)`` with Clock listed after Notes, and with Notes' helper learned.
    private func startWithALearnedHelper(active: Profile.ID) -> State {
        var state = startWithNotes(active: active)
        let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!
        state.book.merge(discovered: [clock], settings: &state.settings)
        state.book.recordAppsMacOSHides(learned: ["com.example.notes.agent": "1"], settings: &state.settings)
        return state
    }

    /// The learned helper is a row of its own now, and a row without a place can't be moved.
    @Test(arguments: everyProfile)
    func i3ALearnedHelperThatRemoveFreesIsPlacedAfterTheAppInEveryProfile(active: Profile.ID) {
        var state = startWithALearnedHelper(active: active)
        let clockID = "bundle:com.example.clock"

        state.book.removeAddedApp(notes.bundle, settings: &state.settings)

        #expect(state.orders() == [
            [chat.id, sound.id, notesID, agentID, clockID],
            [sound.id, chat.id, notesID, agentID, clockID],
            [chat.id, notesID, agentID, clockID],
        ])
        #expect(state.choices(agentID) == [.show, .show, .show])
        #expect(state.settings == state.live(active))
    }

    @Test func i3AFreedHelperThatHasAPlaceKeepsIt() {
        var state = startWithALearnedHelper(active: Profile.normalID)
        state.book.replaceSet(of: "work", with: ProfileSet(order: [agentID, sound.id, notesID]))

        state.book.removeAddedApp(notes.bundle, settings: &state.settings)

        #expect(state.orders()[1] == [agentID, sound.id, notesID])
    }

    @Test(arguments: everyProfile)
    func i3ALearnedHelperThatLocateFreesIsPlacedAfterItsAppInEveryProfile(active: Profile.ID) {
        var state = startWithALearnedHelper(active: active)
        let memoID = "bundle:com.example.memo"
        let clockID = "bundle:com.example.clock"

        state.book.relocate(notes.bundle, to: resolved("com.example.memo", name: "Memo"), settings: &state.settings)

        #expect(state.orders() == [
            [chat.id, sound.id, memoID, notesID, agentID, clockID],
            [sound.id, chat.id, memoID, notesID, agentID, clockID],
            [chat.id, memoID, notesID, agentID, clockID],
        ])
    }

    @Test func i3AFreedHelperWhoseAppHasNoPlaceAnyMoreIsPlacedAfterTheLocatedApp() {
        var state = startWithALearnedHelper(active: Profile.normalID)
        let suite = resolved("com.example.suite", name: "Suite", helpers: [notes.bundle])

        state.book.relocate(notes.bundle, to: suite, settings: &state.settings)

        #expect(state.orders().allSatisfy { $0.suffix(3) == ["bundle:com.example.suite", agentID, "bundle:com.example.clock"] })
    }

    // MARK: I3: helpers

    @Test(arguments: everyProfile)
    func i3AnAdoptedHelperFollowsItsAppInEveryProfile(active: Profile.ID) {
        var state = startWithNotes(active: active)
        let updater = MenuBarItem(id: "bundle:com.example.notes.updater", name: "Updater")!
        let orders = state.orders()
        // It was on screen, with a row of its own, before Ice knew whose it is.
        state.book.merge(discovered: [updater], settings: &state.settings)

        let adopted = state.book.adopt([notes.bundle: ["com.example.notes.updater"]], discovered: [updater], settings: &state.settings)

        #expect(adopted)
        #expect(state.choices(updater.id) == [.show, .hide, .invisible])
        #expect(state.orders() == orders, "the helper has no row any more")
        #expect(state.book.addedApps[notes.bundle]?.helpers == ["com.example.notes.agent", "com.example.notes.updater"])
        #expect(state.book.addedApps[notes.bundle]?.iconBundle == "com.example.notes.updater")
        #expect(state.settings == state.live(active))

        let again = state.book.adopt([notes.bundle: ["com.example.notes.updater"]], settings: &state.settings)
        #expect(!again)
    }

    @Test(arguments: everyProfile)
    func aHelperOnScreenIsNoNewItemInAnyProfile(active: Profile.ID) {
        var state = startWithNotes(active: active)
        state.settings.hideNewItems = true
        let orders = state.orders()

        state.book.merge(discovered: [agent], settings: &state.settings)

        #expect(state.orders() == orders)
        #expect(state.choices(agentID) == [.show, .hide, .invisible])
        #expect(state.book.addedApps[notes.bundle]?.iconBundle == "com.example.notes.agent")
        #expect(state.settings.names[notesID] == "Notes")
    }

    @Test(arguments: everyProfile)
    func i3TheHelperSyncBringsHelpersInLineInEveryProfile(active: Profile.ID) {
        var state = startWithNotes(active: active)
        // The app alone was changed: hidden in Normal, shown in Work and Travel.
        for (profile, visibility) in zip(Self.everyProfile, [ItemVisibility.hide, .show, .show]) {
            var live = state.live(profile)
            live.setBaseVisibility(visibility, for: notesID)
            state.book.replaceSet(of: profile, with: ProfileSet(liveSet: live))
        }

        state.book.syncAddedApps(settings: &state.settings)

        #expect(state.choices(agentID) == [.hide, .show, .show])
        #expect(state.settings == state.live(active))
    }

    // MARK: I4: apps that aren't running

    @Test func i4AnAppThatIsNotRunningKeepsItsChoiceAndPlace() {
        var state = start(hideNewItems: true)
        let before = state.orders()

        state.book.merge(discovered: [], settings: &state.settings)
        #expect(state.rows() == [[], [chat.id], [chat.id]], "hidden, it stays listed; shown, it leaves the list")

        state.book.merge(discovered: [chat, sound], settings: &state.settings)
        #expect(state.choices(chat.id) == [.show, .hide, .invisible])
        #expect(Array(state.orders().prefix(2)) == Array(before.prefix(2)))
        #expect(state.rows(discovered: [chat, sound]).map(\.first) == [chat.id, sound.id, chat.id])
    }

    @Test func i4ARemovedAppThatComesBackIsWhereItWasAndNotNew() {
        var state = startWithNotes()
        let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!
        state.book.merge(discovered: [clock], settings: &state.settings)
        state.book.removeAddedApp(notes.bundle, settings: &state.settings)
        state.settings.hideNewItems = true
        let main = MenuBarItem(id: notesID, name: "Notes")!

        state.book.merge(discovered: [clock, main], settings: &state.settings)

        #expect(state.choices(notesID) == [.show, .show, .show])
        #expect(state.rows(discovered: [clock, main]).allSatisfy { $0.suffix(2) == [notesID, clock.id] })
    }

    // MARK: After an older version's save

    /// What an older version left after `change`, starting from the live set, taken into the book.
    private func afterOlderVersion(_ state: State, _ change: (inout IceSettings) -> Void) -> State {
        var state = state
        let former = state.book.addedApps
        change(&state.settings)
        state.book.takeIn(olderSave: state.settings)
        state.book.showApps(removedSince: former, settings: &state.settings)
        state.book.syncAddedApps(settings: &state.settings)
        return state
    }

    @Test(arguments: everyProfile)
    func anAppAnOlderVersionRemovedIsShownInEveryProfile(active: Profile.ID) {
        let state = afterOlderVersion(startWithNotes(active: active)) { $0.removeAddedApp(notes.bundle) }

        #expect(state.book.addedApps.isEmpty)
        #expect(state.choices(notesID) == [.show, .show, .show])
        #expect(state.choices(agentID) == [.show, .show, .show])
        #expect(state.choices(chat.id) == [.show, .hide, .invisible])
    }

    @Test func aChoiceMadeAfterAnOlderVersionRemovedTheAppIsKept() {
        let state = afterOlderVersion(startWithNotes(active: "work")) { settings in
            settings.removeAddedApp(notes.bundle)
            settings.setVisibility(.hide, for: notesID)
        }
        #expect(state.choices(notesID) == [.show, .hide, .show])
    }

    @Test func aHelperTheAppNoLongerHasIsShownInEveryProfile() {
        let state = afterOlderVersion(startWithNotes(active: "work")) { settings in
            settings.removeAddedApp(notes.bundle)
            settings.add(resolved(notes.bundle, name: "Notes"), as: .hide)
        }
        #expect(state.choices(agentID) == [.show, .show, .show], "no row could show it again")
        #expect(state.choices(notesID) == [.show, .hide, .invisible])
    }

    @Test(arguments: everyProfile)
    func aHelperAnOlderVersionAdoptedFollowsItsAppInEveryProfile(active: Profile.ID) {
        let state = afterOlderVersion(startWithNotes(active: active)) { settings in
            settings.adopt([notes.bundle: ["com.example.notes.updater"]])
        }
        #expect(state.choices("bundle:com.example.notes.updater") == [.show, .hide, .invisible])
        #expect(state.choices(notesID) == [.show, .hide, .invisible])
    }

    @Test func anAppAnOlderVersionMadePartOfAnotherFollowsIt() {
        let state = afterOlderVersion(startWithNotes()) { settings in
            settings.add(resolved("com.example.suite", name: "Suite", helpers: [notes.bundle]), as: .hide)
        }
        #expect(state.choices(notesID) == state.choices("bundle:com.example.suite"))
        #expect(state.choices(agentID) == state.choices("bundle:com.example.suite"))
    }

    // MARK: A place for everything hidden or remembered

    /// How an id can come to be hidden or remembered with no place.
    enum Unplaced: CaseIterable {
        case hiddenInOneProfile
        case hiddenInEveryProfile
        case invisibleInOneProfile
        case remembered
        case rememberedAndHidden
        case hiddenByMacOS
        case freedByRemove
        case helperOfAnAddedApp
    }

    /// The rule: after a merge every id that is hidden or remembered, and no added app's helper, has
    /// a place in every profile. A place changes no choice.
    @Test(arguments: Unplaced.allCases, everyProfile)
    func afterAMergeEverythingHiddenOrRememberedHasAPlaceInEveryProfile(_ unplaced: Unplaced, active: Profile.ID) {
        var state = startWithNotes(active: active)
        let radio = "com.example.radio"
        let radioID = "bundle:com.example.radio"
        func hide(in profiles: [Profile.ID], of state: inout State, invisible: Bool = false) {
            for id in profiles {
                var set = state.book.profile(id)!.set
                set.hidden.insert(radioID)
                if invisible {
                    set.invisible.insert(radioID)
                }
                state.book.replaceSet(of: id, with: set)
            }
            state.settings = state.book.exported(into: state.settings)
        }
        var id = radioID
        var hiddenByMacOS: Set<String> = []
        switch unplaced {
        case .hiddenInOneProfile: hide(in: ["work"], of: &state)
        case .hiddenInEveryProfile: hide(in: Self.everyProfile, of: &state)
        case .invisibleInOneProfile: hide(in: ["work"], of: &state, invisible: true)
        case .remembered: state.settings.appsMacOSHides = [radio: "1"]
        case .rememberedAndHidden:
            hide(in: ["work"], of: &state)
            state.settings.appsMacOSHides = [radio: "1"]
        case .hiddenByMacOS: hiddenByMacOS = [radioID]
        case .freedByRemove:
            state.book.removeAddedApp(notes.bundle, settings: &state.settings)
            state.settings.appsMacOSHides = ["com.example.notes.agent": "1"]
            id = agentID
        case .helperOfAnAddedApp:
            state.settings.appsMacOSHides = ["com.example.notes.agent": "1"]
            hiddenByMacOS = [agentID]
            id = agentID
        }
        let choices = state.choices(id)

        state.book.merge(discovered: [sound], hiddenByMacOS: hiddenByMacOS, settings: &state.settings)

        let helpers = Set(state.settings.helperOwners.keys.map { "bundle:\($0)" })
        let remembered = state.settings.appsMacOSHides.keys.map { "bundle:\($0)" }
        let needsAPlace = state.book.profiles.reduce(into: Set(remembered)) { $0.formUnion($1.set.hidden) }.subtracting(helpers)
        for order in state.orders() {
            #expect(needsAPlace.subtracting(order) == [])
            #expect(order.filter { $0 == id }.count == (unplaced == .helperOfAnAddedApp ? 0 : 1))
        }
        #expect(state.choices(id) == choices)
        #expect(state.settings == state.live(active))

        let merged = state
        state.book.merge(discovered: [sound], hiddenByMacOS: hiddenByMacOS, settings: &state.settings)
        #expect(state == merged, "the next read changes nothing")
    }

    /// A profile that already hides it keeps that. In the others it is new.
    @Test func i1AnItemHiddenInOneProfileWithoutAPlaceJoinsTheOthersWithTheDefault() {
        var state = start(hideNewItems: true)
        let radioID = "bundle:com.example.radio"
        state.book.replaceSet(of: "work", with: ProfileSet(hidden: [radioID], invisible: [radioID], order: [sound.id]))

        state.book.merge(discovered: [], settings: &state.settings)

        #expect(state.choices(radioID) == [.hide, .invisible, .hide])
        #expect(state.orders().allSatisfy { $0.last == radioID })
    }

    // MARK: Many profiles

    /// A small backup can hold this. Timed as below.
    @Test func aReadWithVeryManyAddedAppsIsQuick() {
        let apps = (0..<1000).map { "com.example.added\($0)" }
        var book = ProfileBook(
            profiles: (1..<ProfileBook.maxProfiles).map { number in
                Profile(id: "p\(number)", name: "Profile \(number)", set: ProfileSet(order: [chat.id]))
            },
            addedApps: Dictionary(uniqueKeysWithValues: apps.map { ($0, AddedApp(path: "/nowhere/A.app", helpers: ["\($0).agent"])) })
        )
        var settings = book.exported(into: IceSettings())
        let items = (0..<30).compactMap { MenuBarItem(id: "bundle:com.example.item\($0)", name: "Item \($0)") }

        let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        book.merge(discovered: items, settings: &settings)
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9

        #expect(book.profiles.allSatisfy { $0.set.order.last == items.last?.id })
        // GitHub's runner needs 1.9. Working the owners out again for each item took 11 here.
        #expect(seconds < 5)
    }

    /// Timed by the processor time of this thread, so other work on the Mac doesn't count.
    @Test func aFullBookIsUpdatedInWellUnderASecond() {
        let order = (0..<50).map { "bundle:com.example.app\($0)" }
        var book = ProfileBook(profiles: (1..<ProfileBook.maxProfiles).map { number in
            Profile(id: "p\(number)", name: "Profile \(number)", set: ProfileSet(order: order))
        })
        #expect(book.profiles.count == ProfileBook.maxProfiles)
        var settings = book.exported(into: IceSettings())

        let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        book.merge(discovered: [chat], settings: &settings)
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9

        #expect(book.profiles.allSatisfy { $0.set.order.last == chat.id })
        #expect(seconds < 0.5)
    }

    // MARK: Whichever profile is on

    @Test func theResultIsTheSameWhicheverProfileIsOn() {
        let results = Self.everyProfile.map { active in
            var state = startWithNotes(active: active)
            state.settings.hideNewItems = true
            let clock = MenuBarItem(id: "bundle:com.example.clock", name: "Clock")!
            state.book.merge(discovered: [clock, agent, sound], settings: &state.settings)
            state.book.recordAppsMacOSHides(learned: ["com.example.draw": "1"], settings: &state.settings)
            state.book.adopt([notes.bundle: ["com.example.notes.updater"]], settings: &state.settings)
            state.book.relocate(notes.bundle, to: resolved("com.example.memo", name: "Memo"), settings: &state.settings)
            state.book.syncAddedApps(settings: &state.settings)
            state.book.choose(Profile.normalID)
            state.settings = state.book.exported(into: state.settings)
            return state
        }
        #expect(results[1] == results[0])
        #expect(results[2] == results[0])
    }
}
