//
//  SettingsModel.swift
//  Ice
//

import DragonKit
import AppKit
import SwiftUI

/// The observable owner of the profiles and the settings: every change is saved to the settings
/// suite and its side effect applied.
///
/// The ``book`` is the truth for every profile's choices and the added apps. ``settings`` is the
/// live set the menu bar follows: the choices of the profile that is on, and every setting outside
/// the book. Both change only in ``change(_:)``.
@MainActor
@Observable
final class SettingsModel {
    /// A dedicated suite, distinct from the app's own defaults domain, so a backup holds the
    /// settings and nothing else.
    nonisolated static var suiteName: String { DragonSettingsSuite.standardName(for: Constants.bundleIdentifier) }

    /// The suite this process opens. While it hosts a unit test run that is one of the tests' own,
    /// because opening the settings writes to them.
    nonisolated static var openedSuiteName: String {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return "IceTests.Host.\(UUID().uuidString)"
        }
        #endif
        return suiteName
    }

    @ObservationIgnored private let storage: ProfileStorage

    /// Every profile and which one is on.
    private(set) var book: ProfileBook

    private(set) var settings: IceSettings {
        didSet {
            guard settings != oldValue else {
                return
            }
            // Not on an Invisible-only change: hiding follows `hidden` alone, and the Ice Bar
            // observes the settings itself.
            if settings.hidden != oldValue.hidden {
                onHiddenChange()
            }
            if settings.showInMenuBar != oldValue.showInMenuBar {
                onShowInMenuBarChange()
            }
            if settings.menuBarIcon != oldValue.menuBarIcon {
                onMenuBarIconChange()
            }
        }
    }

    /// The items on screen at the last discovery. Not saved.
    private(set) var discovered: [MenuBarItem] = []

    /// Whether a read has come back yet, so an added app isn't called iconless before one has.
    @ObservationIgnored private(set) var hasDiscovered = false

    /// Watches app launches for helpers of added apps (see ``watchLaunches()``).
    @ObservationIgnored private var launchObserver: NSObjectProtocol?

    /// The added apps not found on this Mac at the last disk check (see
    /// ``checkAddedAppsOnDisk()``). Not saved.
    private(set) var missingAddedApps: Set<String> = []
    /// The saved paths the last disk check found holding their added app. Not saved.
    private(set) var presentAddedPaths: Set<String> = []
    @ObservationIgnored private var isCheckingDisk = false
    @ObservationIgnored private var needsDiskCheck = false

    /// Each added row's generation: Add, Locate… and Remove take a new one, and pending work
    /// from an older one is dropped (see ``AddedRowClaim``). Not saved.
    @ObservationIgnored private var rowGenerations: [String: Int] = [:]
    @ObservationIgnored private var lastGeneration = 0

    /// The running apps now; tests pass a fixed list.
    @ObservationIgnored var currentRunningApps: () -> [RunningApp] = { SettingsModel.runningApps() }

    /// The Add App sheet's parent app names, by the parent's path.
    @ObservationIgnored private var parentNames: [String: String] = [:]

    /// The apps that are one row now, and what the switches say about the rows (see
    /// ``follow(_:)``). Tests give their own.
    @ObservationIgnored var currentGroups: () -> ItemGroups = { .none }
    @ObservationIgnored var currentNotes: () -> [String: ItemSwitchNote] = { [:] }

    /// Called when the hidden set changes, so the menu bar follows.
    @ObservationIgnored var onHiddenChange: () -> Void = {}

    /// Called with an item's id when the user sets it to Show by hand in the profile that is on,
    /// before the change. Only that turns on a switch the user turned off in System Settings.
    @ObservationIgnored var onShowByHand: (String) -> Void = { _ in }

    /// Called when the user changes the order of the shown items by hand, or turns another profile
    /// on. Not when an item is only hidden, or moved among the hidden ones: the whole order would be
    /// written, and undo what the user moved in the menu bar. Never for what Ice finds by itself.
    /// It comes before ``settings`` changes, and so before ``onHiddenChange``: an icon gets its
    /// place before its switch goes on.
    @ObservationIgnored var onOrderChange: () -> Void = {}

    /// Called in place of ``onOrderChange``, at the same moment, when items only come to Shown by
    /// hand: just these get a place.
    @ObservationIgnored var onIconsArrive: (Set<String>) -> Void = { _ in }

    /// Called when "Show in menu bar" changes, so the Ice icon follows.
    @ObservationIgnored var onShowInMenuBarChange: () -> Void = {}

    /// Called when the Ice icon's image changes.
    @ObservationIgnored var onMenuBarIconChange: () -> Void = {}

    /// Called before a profile chosen by hand is turned on, so the Ice Bar closes (H6).
    @ObservationIgnored var onHandChoice: () -> Void = {}

    /// - Parameter legacyDefaults: where 2.x kept its settings, read once on a first launch.
    init(suiteName: String = SettingsModel.openedSuiteName, legacyDefaults: UserDefaults = .standard) {
        let storage = ProfileStorage(suiteName: suiteName)
        if storage.mayImportLegacySettings, let migrated = LegacyMigration.settings(
            fromNativeSections: legacyDefaults.data(forKey: LegacyMigration.nativeSectionsKey),
            showIceIcon: LegacyMigration.showIceIcon(in: legacyDefaults)
        ) {
            storage.saveSettings(migrated)
        }
        var start = storage.load()
        // Choices that came from another version: it may have removed an added app that other
        // profiles still hide, or shown or hidden one without its helpers. Written with the rest
        // of the start as one change, so a stop can't leave half of it.
        if start.unwritten.contains(.book) {
            if let olderSave = start.olderSave {
                start.book.showApps(removedSince: olderSave.removedApps, settings: &start.settings)
            }
            start.book.syncAddedApps(settings: &start.settings)
        }
        self.storage = storage
        self.settings = storage.finish(start)
        self.book = start.book
    }

    // MARK: Changes

    /// The one way anything changes. `change` gets the newest book and live set, and applies one
    /// change to them, so work that finishes late must hand in what it found, never settings it
    /// read before.
    ///
    /// A change to the book is saved with a new revision. A change to a setting outside the book
    /// leaves the book as it is. The menu bar hears of a change once, after it is saved, and only
    /// if it hides or shows something.
    private func change(_ change: (_ book: inout ProfileBook, _ settings: inout IceSettings) -> Void) {
        // Only this change is by hand, not one made in answer to it.
        let isByHand = isByHand
        self.isByHand = false
        var changedBook = book
        var live = settings
        change(&changedBook, &live)
        live = changedBook.exported(into: live)
        let active = book.active
        let changesBook = changedBook != book
        guard changesBook || live != settings else {
            return
        }
        if changesBook {
            changedBook.revision += 1
        }
        if isRestoring {
            hasUnsavedChange = true
        } else if changesBook {
            live = storage.save(changedBook, settings: live)
        } else {
            storage.saveSettings(live)
        }
        if changesBook {
            book = changedBook
        }
        // Before the live set changes, which calls onHiddenChange: no row may leave the list.
        markShown(in: live)
        if isByHand {
            reportOrder(of: live, turnsOnAnotherProfile: changedBook.active != active)
        }
        settings = live
    }

    /// ``change(_:)`` for what the user did by hand, which the order of the menu bar follows.
    private func changeByHand(_ update: (_ book: inout ProfileBook, _ settings: inout IceSettings) -> Void) {
        isByHand = true
        change(update)
    }

    @ObservationIgnored private var isByHand = false

    /// Tells what a change made by hand means for the order in the menu bar.
    private func reportOrder(of live: IceSettings, turnsOnAnotherProfile: Bool) {
        let before = shownOrder(of: settings)
        let after = shownOrder(of: live)
        let old = Set(before)
        let new = Set(after)
        if turnsOnAnotherProfile || before.filter(new.contains) != after.filter(old.contains) {
            onOrderChange()
        } else if !new.isSubset(of: old) {
            onIconsArrive(new.subtracting(old))
        }
    }

    /// The rows in Shown, in order. The Ice icon without a place is at the right end.
    private func shownOrder(of settings: IceSettings) -> [String] {
        let groups = currentGroups()
        let hidden = settings.grouped(by: groups).hidden
        var seen = Set<String>()
        return (settings.order + [Self.iceIconID]).filter {
            groups.row(of: $0) == $0 && !hidden.contains($0) && seen.insert($0).inserted
        }
    }

    /// Marks every item that is hidden now and shown in `live` as pending, and lets go of those
    /// that `live` hides.
    ///
    /// Not an added app's helpers, which have no rows, nor an app that stopped being an added one
    /// (Remove, or Locate… to another app), whose row goes at once.
    private func markShown(in live: IceSettings) {
        let removed = Self.addedBundles(in: settings).subtracting(Self.addedBundles(in: live))
        let withoutRow = Set(removed.union(live.helperOwners.keys).map { "bundle:\($0)" })
        pendingShown = pendingShown.filter { !live.hidden.contains($0.key) && !withoutRow.contains($0.key) }
        let shown = settings.hidden.subtracting(live.hidden).subtracting(withoutRow)
        guard !shown.isEmpty else {
            return
        }
        shownCount += 1
        for id in shown {
            pendingShown[id] = shownCount
        }
    }

    /// The added apps and their helpers.
    private static func addedBundles(in settings: IceSettings) -> Set<String> {
        settings.addedApps.reduce(into: []) { $0.formUnion($1.value.bundles(of: $1.key)) }
    }

    // MARK: Restoring a backup

    /// How many restores have begun and not failed. One that worked counts for good: the new copy
    /// of the app opens before this one quits, so this one may never save again.
    @ObservationIgnored private var restores = 0

    /// Whether a change was made that ``isRestoring`` kept from being saved.
    @ObservationIgnored private var hasUnsavedChange = false

    /// While true nothing is saved. Changes still apply on screen.
    private var isRestoring: Bool {
        restores > 0
    }

    /// Runs `restore`, which replaces the stored settings. Nothing is saved from before it begins,
    /// and after it worked never again. If it throws, it must have replaced nothing: saving resumes,
    /// with what was changed meanwhile.
    func restoreSettings(_ restore: () async throws -> Void) async throws {
        restores += 1
        do {
            try await restore()
        } catch {
            restores -= 1
            if !isRestoring, hasUnsavedChange {
                hasUnsavedChange = false
                settings = storage.save(book, settings: settings)
            }
            throw error
        }
    }

    // MARK: Profiles

    /// Turns a profile on by hand. Every hand choice comes through here, and closes the Ice Bar.
    /// Nothing happens when the profile is gone.
    func choose(_ profile: Profile.ID) {
        guard book.profile(profile) != nil else {
            return
        }
        onHandChoice()
        changeByHand { book, _ in book.choose(profile) }
    }

    /// Saves what was changed in the profile sheet, as one change. Returns the profile's id, or nil
    /// when the name is empty or the profile is gone. A new profile isn't turned on.
    @discardableResult
    func save(_ draft: ProfileDraft) -> Profile.ID? {
        if !draft.isNew, draft.id == book.active {
            draft.setToShow.forEach(onShowByHand)
        }
        var id: Profile.ID?
        changeByHand { book, _ in id = draft.save(to: &book, reserved: ProfileDraft.reservedNames) }
        return id
    }

    /// Deletes a profile and its rules. `automaticProfile` is as for
    /// ``ProfileBook/delete(_:automaticProfile:)``.
    func deleteProfile(_ profile: Profile.ID, automaticProfile: Profile.ID? = nil) {
        // Deleting the one that is on turns another on, whose order the menu bar takes.
        changeByHand { book, _ in book.delete(profile, automaticProfile: automaticProfile) }
    }

    /// Applies the stored login item preference to the system, so a restored backup or a
    /// login item removed in System Settings comes back in line.
    ///
    /// A request still waiting for approval counts as on: with the setting off it is cancelled,
    /// so approving it later in System Settings cannot start Ice 2 at login, and with the
    /// setting on it is left alone rather than registered again at every launch.
    /// - Parameters:
    ///   - status: where the registration stands; tests pass a fake.
    ///   - setEnabled: how the registration is changed; tests pass a recorder.
    func reconcileLoginItem(
        status: LoginItem.Status = LoginItem.status,
        setEnabled: (Bool) -> Void = LoginItem.setEnabled
    ) {
        let isOn = status == .enabled || status == .requiresApproval
        if settings.launchAtLogin {
            if !isOn { setEnabled(true) }
        } else if isOn {
            setEnabled(false)
        }
    }

    /// Items just set to Show, each stamped with the ``showMark`` it was shown at. They stay
    /// listed until a read that began after that stamp says whether they are on screen. Not saved.
    private var pendingShown: [String: Int] = [:]
    private var shownCount = 0

    /// Counts the Show changes so far; a read takes it before it starts (see ``update``).
    var showMark: Int { shownCount }

    /// Whether a just-shown item still waits for a read to confirm it.
    var hasPendingShown: Bool { !pendingShown.isEmpty }

    /// Records the items discovered on screen; new ones join the order with the default for
    /// new items.
    /// - Parameter readMark: ``showMark`` from before the read began; items shown after it
    ///   stay pending, since that read saw them hidden. Defaults to now.
    func update(discovered items: [MenuBarItem], readMark: Int? = nil) {
        discovered = items
        hasDiscovered = true
        let mark = readMark ?? shownCount
        pendingShown = pendingShown.filter { $0.value > mark }
        let groups = currentGroups()
        noteIcons(of: items, in: groups)
        let switchedOff = switchedOffItems
        change { $0.merge(discovered: items, switchedOff: switchedOff, groups: groups, settings: &$1) }
        checkAddedAppsOnDisk()
    }

    /// Row id → the app of that row last seen with an icon, for the Ice Bar to open. Only for rows
    /// that stand for more than one app. Not saved.
    @ObservationIgnored private var iconApps: [String: String] = [:]

    private func noteIcons(of items: [MenuBarItem], in groups: ItemGroups) {
        let owners = Set(groups.owners)
        iconApps = iconApps.filter { owners.contains($0.key) }
        for item in items where owners.contains(groups.row(of: item.id)) {
            iconApps[groups.row(of: item.id)] = item.id
        }
    }

    /// The items set to Show that the user turned off in System Settings and that get a row for
    /// it: the running apps, and what has a place in the list.
    private var switchedOffItems: Set<String> {
        let off = currentNotes().filter { $0.value == .offInSystemSettings }.keys
        guard !off.isEmpty else {
            return []
        }
        let running = Set(currentRunningApps().map(\.bundle))
        let places = Set(settings.order)
        return Set(off.filter { id in
            guard let item = MenuBarItem(id: id, name: "") else {
                return false
            }
            return places.contains(id) || item.bundleIdentifier.map(running.contains) ?? false
        })
    }

    /// The items Settings lists, in order.
    var listedItems: [MenuBarItem] {
        settings.listedItems(
            discovered: discovered,
            switchedOff: switchedOffItems,
            pendingShown: Set(pendingShown.keys),
            groups: currentGroups()
        )
    }

    /// The items Settings lists for any profile, in its order.
    ///
    /// What the menu bar hides now is missing from every read, so a profile that shows such an item
    /// lists it as if it was just shown.
    func listedItems(in profile: Profile.ID) -> [MenuBarItem] {
        book.listedItems(
            in: profile,
            settings: settings,
            discovered: discovered,
            switchedOff: switchedOffItems,
            pendingShown: settings.hidden.union(pendingShown.keys),
            groups: currentGroups()
        )
    }

    func isHidden(_ item: MenuBarItem) -> Bool {
        visibility(of: item) != .show
    }

    func visibility(of item: MenuBarItem) -> ItemVisibility {
        settings.grouped(by: currentGroups()).visibility(of: item.id)
    }

    /// Every Show, Hide and Invisible choice comes through here. `profile` is the one whose rows
    /// were on screen, which may not be on any more; no other profile changes. Nothing changes when
    /// the profile is gone, or when the item became an added app's helper: it has no row then to
    /// show it again.
    func setVisibility(_ visibility: ItemVisibility, for item: MenuBarItem, in profile: Profile.ID) {
        setVisibility(visibility, for: item.id, movingBy: nil, in: profile)
    }

    /// Applies a change made in the strips or the list as one change: a new choice, a new place,
    /// or both.
    func apply(_ change: StripsChange) {
        guard let place = change.place else {
            if let move = change.move {
                self.move(move)
            }
            return
        }
        setVisibility(place.visibility, for: change.item, movingBy: change.move, in: change.profile)
    }

    private func setVisibility(_ visibility: ItemVisibility, for id: String, movingBy move: ProfileMove?, in profile: Profile.ID) {
        let isHelper = MenuBarItem(id: id, name: "")?.bundleIdentifier.map { settings.helperOwners[$0] != nil } ?? false
        guard !isHelper, book.profile(profile) != nil else {
            return
        }
        let rows = stripIDs(in: profile)
        // A drop next to an item that is gone: nothing happens, not half of it.
        if let move, move.applied(to: rows) == nil {
            return
        }
        if visibility == .show, profile == book.active {
            onShowByHand(id)
        }
        let groups = currentGroups()
        changeByHand { book, _ in
            guard let set = book.profile(profile)?.set else {
                return
            }
            let choices = set.stored([id: visibility], in: groups)
            book.replaceSet(of: profile, with: set.setting(choices, addedApps: book.addedApps))
            if let move {
                book.placeIceIcon(in: profile)
                book.move(move, within: rows)
            }
        }
    }

    /// Applies a move in a profile's Settings list. Nothing changes when the profile, the item or
    /// its new neighbour is gone.
    func move(_ move: ProfileMove) {
        let ids = stripIDs(in: move.profile)
        let namesIceIcon = move.item == Self.iceIconID || move.place == .before(Self.iceIconID)
            || move.place == .after(Self.iceIconID)
        // The Ice icon counts only once it has a place, or when the move is about it.
        let hasPlace = book.profile(move.profile)?.set.order.contains(Self.iceIconID) ?? false
        let rows = namesIceIcon || hasPlace ? ids : ids.filter { $0 != Self.iceIconID }
        changeByHand { book, _ in
            if namesIceIcon {
                book.placeIceIcon(in: move.profile)
            }
            book.move(move, within: rows)
        }
    }

    /// The id the Ice icon has in a profile's order. It is no item: it has no row and no choice,
    /// and older versions pass over it.
    nonisolated static let iceIconID = "bundle:\(Constants.bundleIdentifier)"

    /// The ids of a profile's rows with the Ice icon among them, in the profile's order. Without a
    /// place of its own yet, the Ice icon comes last, at the right end.
    func stripIDs(in profile: Profile.ID) -> [String] {
        let order = book.profile(profile)?.set.order ?? []
        return order.placingIceIcon(among: listedItems(in: profile).map(\.id))
    }

    /// The shown items of the profile that is on take the order of `realOrder`, the ids from left
    /// to right as they are in the menu bar. Hidden items, and what isn't in it, stay behind their left
    /// neighbours and keep their order among themselves (see ``OrderCheck/following(_:in:moved:)``).
    /// `moved` are the ones the user moved, when that is known. Only hidden items in `placing` take
    /// their place from `realOrder` too.
    func takeOrder(_ realOrder: [String], moved: Set<String> = [], placing: Set<String> = []) {
        let groups = currentGroups()
        change { book, _ in
            let active = book.active
            if realOrder.contains(Self.iceIconID) {
                book.placeIceIcon(in: active)
            }
            guard var set = book.profile(active)?.set else {
                return
            }
            let hidden = set.grouped(by: groups).hidden.subtracting(placing)
            let places = Set(set.order)
            var seen = Set<String>()
            let arrangement = realOrder.map(groups.row).filter {
                places.contains($0) && !hidden.contains($0) && seen.insert($0).inserted
            }
            set.order = OrderCheck.following(arrangement, in: set.order, moved: moved)
            book.replaceSet(of: active, with: set)
        }
    }

    /// Applies a move in the Ice Bar, which shows only part of the list: every other item keeps its
    /// place. Nothing changes when the profile, the item or its new neighbour is gone.
    func moveInIceBar(_ move: ProfileMove) {
        let rows = iceBarItems(in: move.profile).map(\.id)
        changeByHand { book, _ in book.move(move, within: rows) }
    }

    /// What the Ice Bar shows: the hidden items, in order, whose app is running.
    var hiddenItems: [MenuBarItem] {
        iceBarItems(in: book.active)
    }

    /// What the Ice Bar shows while `profile` is on.
    private func iceBarItems(in profile: Profile.ID) -> [MenuBarItem] {
        book.settings(settings, showing: profile)?
            .iceBarItems(discovered: discovered, runningBundles: Self.runningBundles(), groups: currentGroups()) ?? []
    }

    /// The item the Ice Bar opens for `item` (a row's icon may come from a helper).
    func revealTarget(for item: MenuBarItem) -> MenuBarItem {
        let running = Self.runningBundles()
        let target = settings.revealTarget(for: item, runningBundles: running)
        let members = currentGroups().members(of: item.id)
        guard target == item, members.count > 1 else {
            return target
        }
        let open = members.filter { member in
            MenuBarItem(id: member, name: "")?.bundleIdentifier.map(running.contains) ?? false
        }
        guard let app = iconApps[item.id].flatMap({ open.contains($0) ? $0 : nil }) ?? open.first else {
            return item
        }
        return MenuBarItem(id: app, name: item.name) ?? item
    }

    /// Brings DragonKit's language in line with the stored one. Called at launch, before any
    /// window shows.
    func settleLanguage() {
        var stored: DragonLanguage?
        change { stored = $1.settleLanguage(current: LocalizationManager.shared.language) }
        if let stored {
            LocalizationManager.shared.setLanguage(stored)
        }
    }

    /// Records a choice made in the language picker, which has already applied it.
    func languageChanged(to language: DragonLanguage) {
        change { $1.language = language == .system ? nil : language.rawValue }
    }

    var showInMenuBar: Bool {
        get { settings.showInMenuBar }
        set { change { $1.showInMenuBar = newValue } }
    }

    var menuBarIcon: MenuBarIcon {
        get { settings.menuBarIcon }
        set { change { $1.menuBarIcon = newValue } }
    }

    var hideNewItems: Bool {
        get { settings.hideNewItems }
        set { change { $1.hideNewItems = newValue } }
    }

    var launchAtLogin: Bool {
        get { settings.launchAtLogin }
        set {
            change { $1.launchAtLogin = newValue }
            LoginItem.setEnabled(newValue)
        }
    }

    // MARK: Added apps

    /// What an added app's row says under its name.
    enum AddedAppStatus: Equatable {
        /// Neither the app nor a copy Launch Services knows is on this Mac.
        case notFound
        /// Nothing of the app runs; it is hidden or shown when it opens.
        case notRunning
        /// It runs and is set to Show, yet no bundle of it has an icon on screen.
        case iconNotFound
    }

    /// Whether `item` is an app added in Settings, so its row offers Remove.
    func isAdded(_ item: MenuBarItem) -> Bool {
        settings.addedApp(for: item.id) != nil
    }

    func addedAppStatus(_ item: MenuBarItem) -> AddedAppStatus? {
        guard let bundle = item.bundleIdentifier, let app = settings.addedApps[bundle] else {
            return nil
        }
        guard settings.isRunning(item, runningBundles: Self.runningBundles()) else {
            // From the last check off the main actor (see ``checkAddedAppsOnDisk()``); until
            // it has run, an app counts as found.
            return missingAddedApps.contains(bundle) ? .notFound : .notRunning
        }
        let onScreen = Set(discovered.compactMap(\.bundleIdentifier))
        guard
            hasDiscovered, !isHidden(item), switchNote(of: item) != .offInSystemSettings, pendingShown[item.id] == nil,
            app.bundles(of: bundle).isDisjoint(with: onScreen)
        else {
            return nil
        }
        return .iconNotFound
    }

    /// Adds an app picked in the Add App sheet. `visibility` is for the profile that is on.
    func add(_ app: ResolvedApp, as visibility: ItemVisibility) {
        // A new row: work that began on an earlier row for this app no longer applies.
        bumpGeneration(app.bundle)
        change { $0.add(app, as: visibility, discovered: discovered, settings: &$1) }
        checkAddedAppsOnDisk()
        // A helper may have launched while the app was resolving, after its running-apps
        // snapshot and where the launch observer found no added app yet.
        adoptHelpers(running: currentRunningApps())
    }

    /// Remove on an added row: the app leaves the list and hiding in every profile, and pending
    /// work for the row (Locate…, adopting a helper) is dropped.
    func removeAddedApp(_ item: MenuBarItem) {
        guard isAdded(item), let bundle = item.bundleIdentifier else {
            return
        }
        bumpGeneration(bundle)
        change { $0.removeAddedApp(bundle, settings: &$1) }
    }

    /// Pending work's hold on one added row: the row's generation and path when it began.
    struct AddedRowClaim: Equatable, Sendable {
        let bundle: String
        let generation: Int
        let path: String
    }

    /// What an adoption began with: each added app with its generation then.
    struct AdoptionSnapshot: Sendable {
        let apps: [String: AddedApp]
        let generations: [String: Int]
    }

    /// Starts Locate… on an added row. It takes a new generation, so an earlier Locate still
    /// resolving is dropped, and Remove or a later Locate drops this one.
    func beginLocate(_ item: MenuBarItem) -> AddedRowClaim? {
        guard let bundle = item.bundleIdentifier, let app = settings.addedApps[bundle] else {
            return nil
        }
        return AddedRowClaim(bundle: bundle, generation: bumpGeneration(bundle), path: app.path)
    }

    /// Finishes Locate…: applies only while the row is still the one the claim began on.
    func finishLocate(_ claim: AddedRowClaim, with app: ResolvedApp) {
        guard isCurrent(claim) else {
            return
        }
        bumpGeneration(claim.bundle)
        bumpGeneration(app.bundle)
        change { $0.relocate(claim.bundle, to: app, discovered: discovered, settings: &$1) }
        checkAddedAppsOnDisk()
        // As for add(_:as:): a helper launched at the new place while Locate… resolved.
        adoptHelpers(running: currentRunningApps())
    }

    /// The added apps and their generations, taken when an adoption begins.
    func adoptionSnapshot() -> AdoptionSnapshot {
        let apps = settings.addedApps
        return AdoptionSnapshot(apps: apps, generations: apps.keys.reduce(into: [:]) { $0[$1] = generation(of: $1) })
    }

    /// Applies helpers found from `snapshot`, only to rows unchanged since: the same generation
    /// (no Locate or Remove since) and the same path.
    func applyAdoptions(_ adoptions: [String: [String]], from snapshot: AdoptionSnapshot) {
        let current = adoptions.filter { owner, _ in
            guard let then = snapshot.apps[owner], let now = settings.addedApps[owner] else {
                return false
            }
            return snapshot.generations[owner] == generation(of: owner) && then.path == now.path
        }
        if !current.isEmpty {
            change { $0.adopt(current, discovered: discovered, settings: &$1) }
        }
    }

    private func isCurrent(_ claim: AddedRowClaim) -> Bool {
        generation(of: claim.bundle) == claim.generation && settings.addedApps[claim.bundle]?.path == claim.path
    }

    private func generation(of bundle: String) -> Int {
        rowGenerations[bundle] ?? 0
    }

    @discardableResult
    private func bumpGeneration(_ bundle: String) -> Int {
        lastGeneration += 1
        rowGenerations[bundle] = lastGeneration
        return lastGeneration
    }

    /// The running apps the Add App sheet lists. Reading their parents' names touches the disk,
    /// so it runs off the main actor; the names are cached by path.
    func addAppCandidates() async -> [AddAppCandidate] {
        let seen = Set((settings.order + discovered.map(\.id)).compactMap { MenuBarItem(id: $0, name: "")?.bundleIdentifier })
        let added = Set(settings.addedApps.keys).union(settings.helperOwners.keys)
        let running = Self.runningApps()
        let cached = parentNames
        let (list, names) = await Task.detached(priority: .userInitiated) {
            var names = cached
            let list = AddAppCandidate.list(running: running, seenWithIcon: seen, added: added) { path in
                guard let parent = AppResolver.parentApp(of: path) else {
                    return nil
                }
                if let name = names[parent] {
                    return name
                }
                let name = AppResolver.name(of: parent)
                names[parent] = name
                return name
            }
            return (list, names)
        }.value
        parentNames = names
        return list
    }

    /// Resolves an app picked in the sheet or in Finder, with the running apps inside it, off the
    /// main actor.
    func resolve(_ url: URL) async -> ResolvedApp? {
        let running = Self.runningApps()
        return await Task.detached(priority: .userInitiated) {
            AppResolver.resolve(url, running: running)
        }.value
    }

    /// Checks off the main actor which added apps are on this Mac: the same app still at its
    /// saved path, or a copy Launch Services knows. The result is kept in ``missingAddedApps``;
    /// one check runs at a time, and a request during one runs again after it.
    func checkAddedAppsOnDisk() {
        guard !isCheckingDisk else {
            needsDiskCheck = true
            return
        }
        let apps = settings.addedApps
        guard !apps.isEmpty else {
            if !missingAddedApps.isEmpty {
                missingAddedApps = []
            }
            return
        }
        isCheckingDisk = true
        Task {
            let (missing, present) = await Task.detached(priority: .utility) {
                var missing = Set<String>()
                var present = Set<String>()
                for (bundle, app) in apps {
                    if AppResolver.isSameApp(at: app.path, bundle: bundle) {
                        present.insert(app.path)
                    } else if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) == nil {
                        missing.insert(bundle)
                    }
                }
                return (missing, present)
            }.value
            if present != presentAddedPaths {
                presentAddedPaths = present
            }
            ItemAppearance.confirmedAddedPaths = present
            if missing != missingAddedApps {
                missingAddedApps = missing
            }
            isCheckingDisk = false
            if needsDiskCheck {
                needsDiskCheck = false
                checkAddedAppsOnDisk()
            }
        }
    }

    /// Adopts helpers of added apps as they launch (see ``AppResolver/adoptions(running:addedApps:)``),
    /// so a helper launched later hides with its app. The disk is read off the main actor, which
    /// usually finishes before the menu bar controller's debounced look at the running apps.
    func watchLaunches() {
        guard launchObserver == nil else {
            return
        }
        adoptHelpers(running: Self.runningApps())
        checkAddedAppsOnDisk()
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let launched = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
                .flatMap(Self.runningApp)
            MainActor.assumeIsolated {
                guard let self, let launched else {
                    return
                }
                self.adoptHelpers(running: [launched])
            }
        }
    }

    /// Finds, off the main actor, which of `running` belong inside added apps, and adds them.
    func adoptHelpers(running: [RunningApp]) {
        let snapshot = adoptionSnapshot()
        guard !snapshot.apps.isEmpty, !running.isEmpty else {
            return
        }
        Task {
            let adoptions = await Task.detached(priority: .userInitiated) {
                AppResolver.adoptions(running: running, addedApps: snapshot.apps)
            }.value
            applyAdoptions(adoptions, from: snapshot)
        }
    }

    private static func runningBundles() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private static func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap(runningApp)
    }

    private nonisolated static func runningApp(_ app: NSRunningApplication) -> RunningApp? {
        guard let bundle = app.bundleIdentifier, let url = app.bundleURL else {
            return nil
        }
        return RunningApp(
            bundle: bundle,
            path: url.path,
            name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
            hasDockIcon: app.activationPolicy == .regular
        )
    }
}
