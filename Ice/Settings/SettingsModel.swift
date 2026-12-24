//
//  SettingsModel.swift
//  Ice
//

import DragonKit
import AppKit
import SwiftUI

/// The observable owner of ``IceSettings``: every change is saved to the settings suite and its
/// side effect applied.
struct ProfileOrderChange {
    let order: [String]
    let oldHidden: Set<String>
    let oldInvisible: Set<String>
    let newHidden: Set<String>
    let newInvisible: Set<String>
}

@MainActor
@Observable
final class SettingsModel {
    /// A dedicated suite, distinct from the app's own defaults domain, so a backup holds the
    /// settings and nothing else.
    nonisolated static var suiteName: String { DragonSettingsSuite.standardName(for: Constants.bundleIdentifier) }

    @ObservationIgnored private let store: DragonSettingsStore<IceSettings>

    private(set) var settings: IceSettings {
        didSet {
            guard settings != oldValue else {
                return
            }
            store.save(settings)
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
            if settings.spacers != oldValue.spacers {
                onSpacersChange()
            }
            if settings.profiles != oldValue.profiles
                || settings.triggers != oldValue.triggers
                || settings.defaultProfileID != oldValue.defaultProfileID
                || settings.triggerCheckInterval != oldValue.triggerCheckInterval
                || settings.fallbackBehavior != oldValue.fallbackBehavior {
                onAutomationChange()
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

    private(set) var activeProfileID: UUID?

    private(set) var manualProfileID: UUID?

    /// Called when the hidden set or the apps that pause hiding change, so the menu bar follows.
    @ObservationIgnored var onHiddenChange: () -> Void = {}

    /// Called when an applied profile changes the item order, so the menu bar follows.
    @ObservationIgnored var onProfileOrderChange: (ProfileOrderChange) -> Void = { _ in }

    @ObservationIgnored var onSpacersChange: () -> Void = {}

    @ObservationIgnored var onAutomationChange: () -> Void = {}

    /// Called when "Show in menu bar" changes, so the Ice icon follows.
    @ObservationIgnored var onShowInMenuBarChange: () -> Void = {}

    /// - Parameter legacyDefaults: where 2.x kept its settings, read once on a first launch.
    init(suiteName: String = SettingsModel.suiteName, legacyDefaults: UserDefaults = .standard) {
        let store = DragonSettingsStore(suiteName: suiteName, defaultValue: IceSettings(), key: Self.storeKey)
        self.store = store
        let isFirstLaunch = UserDefaults(suiteName: suiteName)?.object(forKey: Self.storeKey) == nil
        if isFirstLaunch, let migrated = LegacyMigration.settings(
            fromNativeSections: legacyDefaults.data(forKey: LegacyMigration.nativeSectionsKey),
            showIceIcon: LegacyMigration.showIceIcon(in: legacyDefaults)
        ) {
            self.settings = migrated
            store.save(migrated)
        } else {
            var loaded = store.load()
            // An older build may have shown or hidden an added app without its helpers.
            loaded.syncAddedApps()
            self.settings = loaded
        }
    }

    /// The key the settings are saved under in the suite.
    private static let storeKey = "settings.v1"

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
        settings.merge(discovered: items)
        checkAddedAppsOnDisk()
    }

    /// Remembers which apps' icons macOS drops while Ice hides (see ``MacOSHiddenApps``).
    func recordAppsMacOSHides(learned: [String: String], forgotten: Set<String>) {
        settings.recordAppsMacOSHides(learned: learned, forgotten: forgotten)
    }

    /// Forgets that macOS drops `bundle`'s icon (Forget in Settings).
    func forgetAppMacOSHides(_ bundle: String) {
        settings.recordAppsMacOSHides(learned: [:], forgotten: [bundle])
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
        set { settings.pausesHidingForAppsMacOSHides = newValue }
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

    /// Sets Hide (`true`) or Show (`false`).
    func setHidden(_ isHidden: Bool, for item: MenuBarItem) {
        setVisibility(isHidden ? .hide : .show, for: item)
    }

    func visibility(of item: MenuBarItem) -> ItemVisibility {
        settings.visibility(of: item.id)
    }

    /// Every Show, Hide and Invisible choice comes through here.
    func setVisibility(_ visibility: ItemVisibility, for item: MenuBarItem) {
        // Before the change, which calls onHiddenChange: the row must never leave the list.
        if visibility != .show {
            pendingShown[item.id] = nil
        } else if settings.isHidden(item.id) {
            shownCount += 1
            pendingShown[item.id] = shownCount
        }
        settings.setVisibility(visibility, for: item.id)
    }

    /// Applies a drag in the Settings list.
    func moveListed(fromOffsets source: IndexSet, toOffset destination: Int) {
        var arrangement = listedItems.map(\.id)
        arrangement.move(fromOffsets: source, toOffset: destination)
        settings.reorder(arrangement)
    }

    /// What the Ice Bar shows: the hidden items, in order, whose app is running.
    var hiddenItems: [MenuBarItem] {
        settings.iceBarItems(
            discovered: discovered,
            runningBundles: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        )
    }

    /// The item the Ice Bar opens for `item` (an added app's icon may come from a helper).
    func revealTarget(for item: MenuBarItem) -> MenuBarItem {
        settings.revealTarget(for: item, runningBundles: Self.runningBundles())
    }

    /// Whether macOS keys `item`'s app by name, so the Ice Bar can't show it and says so.
    func isKeyedByName(_ item: MenuBarItem) -> Bool {
        settings.isKeyedByName(item, runningBundles: Self.runningBundles())
    }

    /// Applies a drop in the Ice Bar: `item` takes `target`'s place.
    func move(_ item: MenuBarItem, onto target: MenuBarItem) {
        settings.move(item.id, onto: target.id, within: hiddenItems.map(\.id))
    }

    var profiles: [IceProfile] {
        settings.profiles
    }

    var triggers: [ProfileTrigger] {
        settings.triggers
    }

    func triggers(for profileID: UUID) -> [ProfileTrigger] {
        settings.triggers.filter { $0.profileID == profileID }
    }

    var defaultProfileID: UUID? {
        settings.defaultProfileID
    }

    var triggerCheckInterval: TriggerCheckInterval {
        get { settings.triggerCheckInterval }
        set { settings.triggerCheckInterval = newValue }
    }

    var fallbackBehavior: NoMatchBehavior {
        get { settings.fallbackBehavior }
        set { settings.fallbackBehavior = newValue }
    }

    var activeProfile: IceProfile? {
        profiles.first { $0.id == activeProfileID }
    }

    var manualProfile: IceProfile? {
        profiles.first { $0.id == manualProfileID }
    }

    var profileItemIDs: [String] {
        var seen = Set<String>()
        var ids: [String] = []
        for id in settings.order where seen.insert(id).inserted {
            ids.append(id)
        }
        for item in listedItems where seen.insert(item.id).inserted {
            ids.append(item.id)
        }
        return ids
    }

    func apply(_ profile: IceProfile, manual: Bool = false) {
        let oldHidden = settings.hidden
        let oldInvisible = settings.invisible
        let shown = settings.hidden.subtracting(profile.hidden)
        var next = settings
        if settings.hidden != profile.hidden || settings.invisible != profile.invisible {
            for id in profile.hidden {
                pendingShown[id] = nil
            }
            for id in shown {
                shownCount += 1
                pendingShown[id] = shownCount
            }
            next.hidden = profile.hidden
            next.invisible = profile.invisible.intersection(profile.hidden)
        }
        if profile.managesSpacers {
            let visibility = Dictionary(uniqueKeysWithValues: profile.spacers.map { ($0.id, $0.visibility) })
            for index in next.spacers.indices {
                next.spacers[index].visibility = visibility[next.spacers[index].id] ?? .hide
            }
        }
        if settings.allowsMenuBarReordering, !profile.order.isEmpty {
            let ordered = Set(profile.order)
            next.order = profile.order + next.order.filter { !ordered.contains($0) }
        }
        if profile.managesSpacers {
            let known = Set(next.spacers.map(\.itemID))
            next.order.removeAll { $0.hasPrefix(MenuBarSpacer.itemIDPrefix) && !known.contains($0) }
            for spacer in next.spacers where !next.order.contains(spacer.itemID) {
                next.order.append(spacer.itemID)
            }
        }
        let orderChanged = next.order != settings.order
        let isNewProfile = activeProfileID != profile.id
        let shouldArrange = orderChanged
            || (settings.allowsMenuBarReordering && !profile.order.isEmpty && (manual || isNewProfile))
        if shouldArrange {
            onProfileOrderChange(ProfileOrderChange(
                order: next.order,
                oldHidden: oldHidden,
                oldInvisible: oldInvisible,
                newHidden: next.hidden,
                newInvisible: next.invisible
            ))
        }
        if next != settings {
            settings = next
        }
        activeProfileID = profile.id
        if manual {
            manualProfileID = profile.id
        }
    }

    func applyManually(_ profile: IceProfile) {
        apply(profile, manual: true)
    }

    func clearManualProfile() {
        manualProfileID = nil
    }

    func clearActiveProfile() {
        activeProfileID = nil
    }

    func addProfile(_ profile: IceProfile) {
        settings.profiles.append(profile)
    }

    func updateProfile(_ profile: IceProfile) {
        if let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) {
            settings.profiles[index] = profile
        } else {
            settings.profiles.append(profile)
        }
    }

    func deleteProfile(_ profile: IceProfile) {
        settings.profiles.removeAll { $0.id == profile.id }
        settings.triggers.removeAll { $0.profileID == profile.id }
        if settings.defaultProfileID == profile.id {
            settings.defaultProfileID = nil
        }
        if manualProfileID == profile.id {
            manualProfileID = nil
        }
        if activeProfileID == profile.id {
            activeProfileID = nil
        }
    }

    func setAllowsMenuBarReordering(_ allows: Bool) {
        settings.allowsMenuBarReordering = allows
    }

    var spacers: [MenuBarSpacer] {
        settings.spacers
    }

    func addSpacer() {
        let spacer = Self.makeSpacer(existing: settings.spacers)
        settings.spacers.append(spacer)
        if !settings.order.contains(spacer.itemID) {
            settings.order.append(spacer.itemID)
        }
    }

    static func makeSpacer(existing: [MenuBarSpacer]) -> MenuBarSpacer {
        var number = existing.count + 1
        let names = Set(existing.map(\.name))
        while names.contains(String(format: L("app.general.spacers.name"), number)) {
            number += 1
        }
        return MenuBarSpacer(
            id: UUID(),
            name: String(format: L("app.general.spacers.name"), number),
            width: 25
        )
    }

    func deleteSpacer(_ spacer: MenuBarSpacer) {
        settings.spacers.removeAll { $0.id == spacer.id }
        settings.order.removeAll { $0 == spacer.itemID }
        for index in settings.profiles.indices {
            settings.profiles[index].spacers.removeAll { $0.id == spacer.id }
            settings.profiles[index].order.removeAll { $0 == spacer.itemID }
        }
    }

    func setSpacerName(_ name: String, for spacer: MenuBarSpacer) {
        guard let index = settings.spacers.firstIndex(where: { $0.id == spacer.id }) else {
            return
        }
        guard settings.spacers[index].name != name else {
            return
        }
        settings.spacers[index].name = name
    }

    func setSpacerWidth(_ width: Double, for spacer: MenuBarSpacer) {
        guard let index = settings.spacers.firstIndex(where: { $0.id == spacer.id }) else {
            return
        }
        let clamped = min(max((width / 5).rounded() * 5, 0), 80)
        guard settings.spacers[index].width != clamped else {
            return
        }
        settings.spacers[index].width = clamped
    }

    func setSpacerVisibility(_ visibility: ItemVisibility, for spacer: MenuBarSpacer) {
        guard let index = settings.spacers.firstIndex(where: { $0.id == spacer.id }) else {
            return
        }
        guard settings.spacers[index].visibility != visibility else {
            return
        }
        settings.spacers[index].visibility = visibility
    }

    func setDefaultProfile(_ id: UUID?) {
        settings.defaultProfileID = id
    }

    func moveProfile(_ profile: IceProfile, onto target: IceProfile) {
        guard
            profile.id != target.id,
            let from = settings.profiles.firstIndex(where: { $0.id == profile.id }),
            let to = settings.profiles.firstIndex(where: { $0.id == target.id })
        else {
            return
        }
        var profiles = settings.profiles
        profiles.remove(at: from)
        profiles.insert(profile, at: to)
        settings.profiles = profiles
    }

    func addTrigger(_ trigger: ProfileTrigger) {
        settings.triggers.append(trigger)
    }

    func updateTrigger(_ trigger: ProfileTrigger) {
        if let index = settings.triggers.firstIndex(where: { $0.id == trigger.id }) {
            settings.triggers[index] = trigger
        } else {
            settings.triggers.append(trigger)
        }
    }

    func deleteTrigger(_ trigger: ProfileTrigger) {
        settings.triggers.removeAll { $0.id == trigger.id }
    }

    func moveTrigger(_ trigger: ProfileTrigger, onto target: ProfileTrigger) {
        guard
            trigger.id != target.id,
            let from = settings.triggers.firstIndex(where: { $0.id == trigger.id }),
            let to = settings.triggers.firstIndex(where: { $0.id == target.id })
        else {
            return
        }
        var triggers = settings.triggers
        triggers.remove(at: from)
        triggers.insert(trigger, at: to)
        settings.triggers = triggers
    }

    func newTrigger() -> ProfileTrigger? {
        let target = settings.defaultProfileID.flatMap { id in
            settings.profiles.first { $0.id == id }
        } ?? settings.profiles.first
        guard let target else {
            return nil
        }
        return ProfileTrigger(
            name: String(format: L("app.triggers.defaultName"), settings.triggers.count + 1),
            profileID: target.id
        )
    }

    func newProfile() -> IceProfile {
        var order = profileItemIDs
        for spacer in settings.spacers where !order.contains(spacer.itemID) {
            order.append(spacer.itemID)
        }
        return IceProfile(
            name: String(format: L("app.profiles.defaultName"), settings.profiles.count + 1),
            hidden: settings.hidden,
            invisible: settings.invisible,
            order: order,
            spacers: settings.spacers.map { ProfileSpacer(id: $0.id, visibility: $0.visibility) }
        )
    }

    /// Brings DragonKit's language in line with the stored one. Called at launch, before any
    /// window shows.
    func settleLanguage() {
        if let language = settings.settleLanguage(current: LocalizationManager.shared.language) {
            LocalizationManager.shared.setLanguage(language)
        }
    }

    /// Records a choice made in the language picker, which has already applied it.
    func languageChanged(to language: DragonLanguage) {
        settings.language = language == .system ? nil : language.rawValue
    }

    var showInMenuBar: Bool {
        get { settings.showInMenuBar }
        set { settings.showInMenuBar = newValue }
    }

    var hideNewItems: Bool {
        get { settings.hideNewItems }
        set { settings.hideNewItems = newValue }
    }

    var launchAtLogin: Bool {
        get { settings.launchAtLogin }
        set {
            settings.launchAtLogin = newValue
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

    /// Adds an app picked in the Add App sheet.
    func add(_ app: ResolvedApp, as visibility: ItemVisibility) {
        // A new row: work that began on an earlier row for this app no longer applies.
        bumpGeneration(app.bundle)
        settings.add(app, as: visibility, discovered: discovered)
        checkAddedAppsOnDisk()
        // A helper may have launched while the app was resolving, after its running-apps
        // snapshot and where the launch observer found no added app yet.
        adoptHelpers(running: currentRunningApps())
    }

    /// Remove on an added row: the app leaves the list and hiding, and pending work for the row
    /// (Locate…, adopting a helper) is dropped.
    func removeAddedApp(_ item: MenuBarItem) {
        guard isAdded(item), let bundle = item.bundleIdentifier else {
            return
        }
        bumpGeneration(bundle)
        pendingShown[item.id] = nil
        settings.removeAddedApp(bundle)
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
        settings.relocate(claim.bundle, to: app, discovered: discovered)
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
            settings.adopt(current, discovered: discovered)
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
