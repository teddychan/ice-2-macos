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
            if settings.hidden != oldValue.hidden
                || settings.pausesHidingForAppsMacOSHides != oldValue.pausesHidingForAppsMacOSHides
                || settings.appsMacOSHides != oldValue.appsMacOSHides {
                onHiddenChange()
            }
            if settings.showInMenuBar != oldValue.showInMenuBar {
                onShowInMenuBarChange()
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

    /// Called when the hidden set or the apps that pause hiding change, so the menu bar follows.
    @ObservationIgnored var onHiddenChange: () -> Void = {}

    /// Called when "Show in menu bar" changes, so the Ice icon follows.
    @ObservationIgnored var onShowInMenuBarChange: () -> Void = {}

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
        var changedBook = book
        var live = settings
        change(&changedBook, &live)
        live = changedBook.exported(into: live)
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
        settings = live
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

    /// Turns a profile on by hand.
    func choose(_ profile: Profile.ID) {
        change { book, _ in book.choose(profile) }
    }

    /// Saves what was changed in the profile sheet, as one change. Returns the profile's id, or nil
    /// when the name is empty or the profile is gone. A new profile isn't turned on.
    @discardableResult
    func save(_ draft: ProfileDraft) -> Profile.ID? {
        var id: Profile.ID?
        change { book, _ in id = draft.save(to: &book, reserved: ProfileDraft.reservedNames) }
        return id
    }

    /// Deletes a profile and its rules. `automaticProfile` is as for
    /// ``ProfileBook/delete(_:automaticProfile:)``.
    func deleteProfile(_ profile: Profile.ID, automaticProfile: Profile.ID? = nil) {
        change { book, _ in book.delete(profile, automaticProfile: automaticProfile) }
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

    /// The ids of shown items whose icons macOS hides while Ice hides others. Not saved.
    private(set) var hiddenByMacOS: Set<String> = []

    /// Whether the menu bar has Control Center icons (Focus, …) that macOS hides while Ice hides
    /// anything. Not saved.
    private(set) var controlCenterIconsHiddenByMacOS = false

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
    func update(
        discovered items: [MenuBarItem],
        readMark: Int? = nil,
        hiddenByMacOS: Set<String> = [],
        controlCenterIconsHiddenByMacOS: Bool = false
    ) {
        discovered = items
        hasDiscovered = true
        let mark = readMark ?? shownCount
        pendingShown = pendingShown.filter { $0.value > mark }
        self.hiddenByMacOS = hiddenByMacOS
        self.controlCenterIconsHiddenByMacOS = controlCenterIconsHiddenByMacOS
        change { $0.merge(discovered: items, settings: &$1) }
        checkAddedAppsOnDisk()
    }

    /// Remembers which apps' icons macOS drops while Ice hides (see ``MacOSHiddenApps``).
    func recordAppsMacOSHides(learned: [String: String], forgotten: Set<String>) {
        change { $0.recordAppsMacOSHides(learned: learned, forgotten: forgotten, settings: &$1) }
    }

    /// Forgets that macOS drops `bundle`'s icon (Forget in Settings).
    func forgetAppMacOSHides(_ bundle: String) {
        recordAppsMacOSHides(learned: [:], forgotten: [bundle])
    }

    /// The running apps hiding is paused for right now, as the menu bar controller last decided
    /// it: empty when Ice hides, or would have nothing to hide anyway. Not saved.
    private(set) var pausedFor: Set<String> = []

    func setPausedFor(_ bundles: Set<String>) {
        if pausedFor != bundles {
            pausedFor = bundles
        }
    }

    /// Whether Settings offers the pause: only once macOS has dropped an app's icon.
    var offersPauseForAppsMacOSHides: Bool {
        !settings.rememberedAppsMacOSHides.isEmpty
    }

    /// Whether `item` is an app Ice learned that macOS drops, so Settings offers to forget it.
    /// An added app's row stands for its helpers too, which may be the bundle Ice learned.
    func isAppMacOSHides(_ item: MenuBarItem) -> Bool {
        !settings.bundles(of: item).isDisjoint(with: settings.rememberedAppsMacOSHides.keys)
    }

    /// Whether `item` (or, for an added app, one of its helpers) shows only because hiding is
    /// paused for it.
    func isPausingHiding(_ item: MenuBarItem) -> Bool {
        !settings.bundles(of: item).isDisjoint(with: pausedFor)
    }

    /// What Forget on `item`'s row forgets: each of its bundles Ice learned or pauses for, so an
    /// added app's helper is forgotten from the app's row.
    func forgetTargets(for item: MenuBarItem) -> [MenuBarItem] {
        settings.bundles(of: item)
            .filter { settings.rememberedAppsMacOSHides[$0] != nil || pausedFor.contains($0) }
            .sorted()
            .compactMap { MenuBarItem(id: "bundle:\($0)", name: item.name) }
    }

    var pausesHidingForAppsMacOSHides: Bool {
        get { settings.pausesHidingForAppsMacOSHides }
        set { change { $1.pausesHidingForAppsMacOSHides = newValue } }
    }

    /// The items Settings lists, in order.
    /// Remembered and paused apps are listed even when not on screen, so each has its Forget.
    var listedItems: [MenuBarItem] {
        settings.listedItems(
            discovered: discovered,
            hiddenByMacOS: macOSHidesItemIDs,
            pendingShown: Set(pendingShown.keys)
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
            hiddenByMacOS: macOSHidesItemIDs,
            pendingShown: settings.hidden.union(pendingShown.keys)
        )
    }

    /// The items macOS hides now, plus the apps Ice remembers for it and the ones hiding is
    /// paused for.
    private var macOSHidesItemIDs: Set<String> {
        hiddenByMacOS
            .union(settings.rememberedAppsMacOSHides.keys.map { "bundle:\($0)" })
            .union(pausedFor.map { "bundle:\($0)" })
    }

    /// Whether `item`'s row gives the cause: Ice remembers that macOS removes its icon. While the
    /// pause is on, only the saved list says so, so the row never claims what the pause doesn't act
    /// on. While it is off nothing is learned, so what the last read saw counts too.
    func isHiddenByMacOS(_ item: MenuBarItem) -> Bool {
        guard !isHidden(item) else {
            return false
        }
        return isAppMacOSHides(item) || !settings.pausesHidingForAppsMacOSHides
            && settings.bundles(of: item).contains { hiddenByMacOS.contains("bundle:\($0)") }
    }

    func isHidden(_ item: MenuBarItem) -> Bool {
        settings.isHidden(item.id)
    }

    /// Sets Hide (`true`) or Show (`false`) in the profile that is on.
    func setHidden(_ isHidden: Bool, for item: MenuBarItem) {
        setVisibility(isHidden ? .hide : .show, for: item)
    }

    func visibility(of item: MenuBarItem) -> ItemVisibility {
        settings.visibility(of: item.id)
    }

    /// Every Show, Hide and Invisible choice comes through here. `profile` is the one whose rows
    /// were on screen, which may not be on any more; no other profile changes. Nothing changes when
    /// the profile is gone, or when the item became an added app's helper: it has no row then to
    /// show it again.
    func setVisibility(_ visibility: ItemVisibility, for item: MenuBarItem, in profile: Profile.ID) {
        change { book, settings in
            let isHelper = item.bundleIdentifier.map { settings.helperOwners[$0] != nil } ?? false
            guard !isHelper, let set = book.profile(profile)?.set else {
                return
            }
            book.replaceSet(of: profile, with: set.setting([item.id: visibility], addedApps: book.addedApps))
        }
    }

    // Task G of 3.4.0 removes this: General then says which profile's rows it showed.
    /// A choice for the profile that is on.
    func setVisibility(_ visibility: ItemVisibility, for item: MenuBarItem) {
        setVisibility(visibility, for: item, in: book.active)
    }

    /// Applies a move in a profile's Settings list. Nothing changes when the profile, the item or
    /// its new neighbour is gone.
    func move(_ move: ProfileMove) {
        let rows = listedItems(in: move.profile).map(\.id)
        change { book, _ in book.move(move, within: rows) }
    }

    /// Applies a move in the Ice Bar, which shows only part of the list: every other item keeps its
    /// place. Nothing changes when the profile, the item or its new neighbour is gone.
    func moveInIceBar(_ move: ProfileMove) {
        let rows = iceBarItems(in: move.profile).map(\.id)
        change { book, _ in book.move(move, within: rows) }
    }

    // Task G of 3.4.0 removes this: General then hands in a ProfileMove.
    /// Applies a drag in the Settings list of the profile that is on.
    func moveListed(fromOffsets source: IndexSet, toOffset destination: Int) {
        let rows = listedItems.map(\.id)
        if let move = ProfileMove(dragging: source, to: destination, rows: rows, profile: book.active) {
            self.move(move)
        }
    }

    /// What the Ice Bar shows: the hidden items, in order, whose app is running.
    var hiddenItems: [MenuBarItem] {
        iceBarItems(in: book.active)
    }

    /// What the Ice Bar shows while `profile` is on.
    private func iceBarItems(in profile: Profile.ID) -> [MenuBarItem] {
        book.settings(settings, showing: profile)?
            .iceBarItems(discovered: discovered, runningBundles: Self.runningBundles()) ?? []
    }

    /// The item the Ice Bar opens for `item` (an added app's icon may come from a helper).
    func revealTarget(for item: MenuBarItem) -> MenuBarItem {
        settings.revealTarget(for: item, runningBundles: Self.runningBundles())
    }

    /// Whether macOS keys `item`'s app by name, so the Ice Bar can't show it and says so.
    func isKeyedByName(_ item: MenuBarItem) -> Bool {
        settings.isKeyedByName(item, runningBundles: Self.runningBundles())
    }

    // Task G of 3.4.0 removes this: the Ice Bar then hands in a ProfileMove.
    /// Applies a drop in the Ice Bar: `item` takes `target`'s place.
    func move(_ item: MenuBarItem, onto target: MenuBarItem) {
        let rows = hiddenItems.map(\.id)
        if let move = ProfileMove(dropping: item.id, onto: target.id, rows: rows, profile: book.active) {
            moveInIceBar(move)
        }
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
            hasDiscovered, !settings.isHidden(item.id), pendingShown[item.id] == nil,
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
