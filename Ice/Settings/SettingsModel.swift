//
//  SettingsModel.swift
//  Ice
//

import DragonKit
import AppKit
import SwiftUI

/// The observable owner of ``IceSettings``: every change is saved to the settings suite and its
/// side effect applied.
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
        }
    }

    /// The items on screen at the last discovery. Not saved.
    private(set) var discovered: [MenuBarItem] = []

    /// Whether a read has come back yet, so an added app isn't called iconless before one has.
    @ObservationIgnored private(set) var hasDiscovered = false

    /// Watches app launches for helpers of added apps (see ``watchLaunches()``).
    @ObservationIgnored private var launchObserver: NSObjectProtocol?

    /// Called when the hidden set or the apps that pause hiding change, so the menu bar follows.
    @ObservationIgnored var onHiddenChange: () -> Void = {}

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
    func isAppMacOSHides(_ item: MenuBarItem) -> Bool {
        item.bundleIdentifier.map { settings.rememberedAppsMacOSHides[$0] != nil } ?? false
    }

    /// Whether `item` shows only because hiding is paused for it.
    func isPausingHiding(_ item: MenuBarItem) -> Bool {
        item.bundleIdentifier.map(pausedFor.contains) ?? false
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

    /// Whether `item`'s row gives the cause: macOS hides its icon now, or would if hiding weren't
    /// paused for it, or Ice remembers that it does.
    func isHiddenByMacOS(_ item: MenuBarItem) -> Bool {
        macOSHidesItemIDs.contains(item.id) && !isHidden(item)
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
        settings.isKeyedByName(item)
    }

    /// Applies a drop in the Ice Bar: `item` takes `target`'s place.
    func move(_ item: MenuBarItem, onto target: MenuBarItem) {
        settings.move(item.id, onto: target.id, within: hiddenItems.map(\.id))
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
            let installed = FileManager.default.fileExists(atPath: app.path)
                || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
            return installed ? .notRunning : .notFound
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
        settings.add(app, as: visibility)
    }

    /// Remove on an added row: the app leaves the list and hiding.
    func removeAddedApp(_ item: MenuBarItem) {
        guard let bundle = item.bundleIdentifier else {
            return
        }
        pendingShown[item.id] = nil
        settings.removeAddedApp(bundle)
    }

    /// Locate… on an "App not found" row.
    func relocate(_ item: MenuBarItem, to app: ResolvedApp) {
        guard let bundle = item.bundleIdentifier else {
            return
        }
        settings.relocate(bundle, to: app)
    }

    /// The running apps the Add App sheet lists.
    func addAppCandidates() -> [AddAppCandidate] {
        let seen = Set((settings.order + discovered.map(\.id)).compactMap { MenuBarItem(id: $0, name: "")?.bundleIdentifier })
        return AddAppCandidate.list(running: Self.runningApps(), seenWithIcon: seen, added: Set(settings.addedApps.keys))
    }

    /// Resolves an app picked in the sheet or in Finder, with the running apps inside it.
    func resolve(_ url: URL) -> ResolvedApp? {
        AppResolver.resolve(url, running: Self.runningApps())
    }

    /// Adopts helpers of added apps as they launch, before the menu bar controller's debounced
    /// look at the running apps, so a helper launched later is hidden from its first frame.
    func watchLaunches() {
        guard launchObserver == nil else {
            return
        }
        settings.adoptHelpers(running: Self.runningApps())
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let launched = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
                .flatMap(Self.runningApp)
            MainActor.assumeIsolated {
                guard let self, let launched, !self.settings.addedApps.isEmpty else {
                    return
                }
                self.settings.adoptHelpers(running: [launched])
            }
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
