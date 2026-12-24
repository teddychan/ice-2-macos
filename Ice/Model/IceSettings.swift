//
//  IceSettings.swift
//  Ice
//

import DragonKit
import Foundation

/// Every setting Ice 2 has, stored as one value in a `DragonSettingsStore` suite so that
/// Backup & Restore captures all of it.
struct IceSettings: Codable, Equatable, Sendable {
    /// Whether Ice opens at login. Applied to the system login item on launch and on change.
    var launchAtLogin = false

    /// The language chosen in Settings (a `DragonLanguage` raw value), or nil to follow the Mac.
    /// DragonKit keeps the live choice outside this suite; this copy is what a backup carries.
    var language: String?

    /// Whether the Ice icon is in the menu bar. With it hidden, Settings is the way back in.
    var showInMenuBar = true

    /// Whether an item Ice finds for the first time starts as Hide ("Default for new items").
    /// Show by default. Changing it leaves the items already ordered as they are.
    var hideNewItems = false

    /// The ids of concealed items (see ``MenuBarItem/id``): every item set to Hide or Invisible.
    /// Every other item is shown in the menu bar.
    var hidden: Set<String> = []

    /// The ids of invisible items: hidden items the Ice Bar leaves out. An id here counts only
    /// while it is also in ``hidden``. A 3.x build before this setting treats every hidden item
    /// as Hide, because an absent key takes its default (an empty set).
    var invisible: Set<String> = []

    /// One order of item ids, shared by the Ice Bar and the Settings list.
    var order: [String] = []

    var spacers: [MenuBarSpacer] = []

    /// The apps added in Settings so they hide even before Ice sees them (see ``AddedApp``):
    /// bundle identifier → the app. An older 3.x build ignores it and still hides them, because
    /// their helpers' visibility is kept in ``hidden`` too.
    var addedApps: [String: AddedApp] = [:]

    /// The last name seen for each item, so an app that isn't running stays readable.
    var names: [String: String] = [:]

    /// Whether Ice stops hiding while an app in ``appsMacOSHides`` is running, so that app's
    /// icon shows (and every hidden item with it). On by default: an icon macOS drops is
    /// worse than hidden items showing for a while.
    var pausesHidingForAppsMacOSHides = true

    /// The apps whose icons macOS was seen to drop while Ice hid other items (see
    /// ``MacOSHiddenApps``): bundle identifier → the build that showed it (versions and code
    /// signature, see `MenuBarController.build(of:)`). Remembered across launches, because once
    /// Ice hides it can no longer see a newly launched one; forgotten when the build changes.
    var appsMacOSHides: [String: String] = [:]

    var allowsMenuBarReordering = false

    var profiles: [IceProfile] = []

    var triggers: [ProfileTrigger] = []

    var defaultProfileID: UUID?

    var triggerCheckInterval: TriggerCheckInterval = .thirtySeconds

    var fallbackBehavior: NoMatchBehavior = .defaultProfile
}

// MARK: Language

extension IceSettings {
    /// Settles the stored language with DragonKit's current one at launch, returning the
    /// language to switch to, if any. A stored choice wins, so a restored backup brings its
    /// language back. With none stored, the current choice (one made in 2.x, say) is kept.
    mutating func settleLanguage(current: DragonLanguage) -> DragonLanguage? {
        if let stored = language.flatMap(DragonLanguage.init(rawValue:)) {
            return stored == current ? nil : stored
        }
        language = current == .system ? nil : current.rawValue
        return nil
    }
}

// MARK: Items

extension IceSettings {
    /// Adds newly discovered items to the end of the order (see ``addNew(_:)``) and records
    /// each app's current name.
    mutating func merge(discovered: [MenuBarItem]) {
        recordIconBundles(discovered: discovered)
        var known = Set(order)
        // A helper's item is its added app's, which keeps the name it was added with.
        let owners = helperOwners
        for original in discovered {
            let item = canonical(original)
            if known.insert(item.id).inserted {
                addNew(item.id)
            }
            if let bundle = original.bundleIdentifier, owners[bundle] == nil, !item.name.isEmpty, names[item.id] != item.name {
                names[item.id] = item.name
            }
        }
    }

    /// Adds an item Ice hasn't ordered before to the end of the order, set to Hide when
    /// ``hideNewItems`` is on. Every way an item first joins the order comes through here, so
    /// the default applies once, and an item already ordered keeps the choice it has.
    private mutating func addNew(_ id: String) {
        order.append(id)
        if hideNewItems {
            hidden.insert(id)
        }
    }

    /// The items Settings lists, in order: everything on screen now, plus hidden items whose
    /// app isn't running so they can still be shown again, plus the items macOS hides on its
    /// own (`hiddenByMacOS`, see ``MacOSHiddenApps``). A shown app that quit drops out of the
    /// list but keeps its place in the order for when it returns. An id in `pendingShown` (just
    /// set to Show, so no longer hidden and absent from the last read, which began while it was
    /// hidden) stays listed until a later read confirms or rejects it.
    func listedItems(
        discovered: [MenuBarItem],
        hiddenByMacOS: Set<String> = [],
        pendingShown: Set<String> = []
    ) -> [MenuBarItem] {
        let present = Dictionary(discovered.map(canonical).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // An app macOS hides may never have been on screen for Ice to order it.
        let unordered = hiddenByMacOS.subtracting(order).sorted()
        // A helper of an added app is listed as that app, never as a row of its own.
        let helpers = Set(helperOwners.keys.map { "bundle:\($0)" })
        var listed = Set<String>()
        return (order + unordered).compactMap { id in
            guard !helpers.contains(id), listed.insert(id).inserted else {
                return nil
            }
            if let item = present[id] {
                return item
            }
            // An added app stays listed, running or not, until it is removed.
            guard hidden.contains(id) || hiddenByMacOS.contains(id) || pendingShown.contains(id)
                || addedApp(for: id) != nil
            else {
                return nil
            }
            return MenuBarItem(id: id, name: names[id] ?? "").map(withAddedPath)
        }
    }

    /// What the Ice Bar shows: the hidden items, in order, that still have something to open.
    /// Hidden items are absent from MenuBarAgent's tree, so for an app the sign is that it is
    /// running; a system item is always there.
    func iceBarItems(discovered: [MenuBarItem], runningBundles: Set<String>) -> [MenuBarItem] {
        listedItems(discovered: discovered).filter { item in
            hidden.contains(item.id) && !invisible.contains(item.id)
                && isRunning(item, runningBundles: runningBundles)
        }
    }

    /// What Settings shows for one item.
    func visibility(of id: String) -> ItemVisibility {
        guard hidden.contains(id) else {
            return .show
        }
        return invisible.contains(id) ? .invisible : .hide
    }

    /// Whether the item is concealed from the menu bar (Hide or Invisible).
    func isHidden(_ id: String) -> Bool {
        hidden.contains(id)
    }

    /// Sets Hide (`true`) or Show (`false`). Kept for the two-way callers and tests.
    mutating func setHidden(_ isHidden: Bool, for id: String) {
        setVisibility(isHidden ? .hide : .show, for: id)
    }
}

// MARK: Apps macOS hides

extension IceSettings {
    /// Applies one read's verdict: `learned` maps each newly proven app to its build, and
    /// `forgotten` lists apps to drop.
    mutating func recordAppsMacOSHides(learned: [String: String], forgotten: Set<String> = []) {
        // A learned app joins the order (if it isn't there yet) so Settings can list and move it.
        // It may be learned before discovery ever ordered it, so it takes the new-item default
        // here; set to Hide, it is hidden rather than pausing hiding (see appsThatPauseHiding).
        // Ice itself is never kept, also when an older build saved it or a caller passes it.
        let learned = learned.filter { !MacOSHiddenApps.isIce($0.key) }
        for bundle in learned.keys.sorted() where !order.contains("bundle:\(bundle)") {
            addNew("bundle:\(bundle)")
        }
        var updated = appsMacOSHides.merging(learned) { _, new in new }.filter { !MacOSHiddenApps.isIce($0.key) }
        for bundle in forgotten {
            updated[bundle] = nil
        }
        if updated != appsMacOSHides {
            appsMacOSHides = updated
        }
    }

    /// The remembered apps Ice acts on: ``appsMacOSHides`` without Ice itself, which an older
    /// build may have saved.
    var rememberedAppsMacOSHides: [String: String] {
        appsMacOSHides.filter { !MacOSHiddenApps.isIce($0.key) }
    }

    /// The learned apps whose running build differs from the one that showed the bug: that
    /// evidence says nothing about the new build. `runningBuilds` maps a running app to its build.
    func staleAppsMacOSHides(runningBuilds: [String: String]) -> Set<String> {
        Set(rememberedAppsMacOSHides.compactMap { bundle, build in
            runningBuilds[bundle].flatMap { $0 == build ? nil : bundle }
        })
    }

    /// The running apps that pause hiding: none unless the setting is on, only learned apps
    /// running the build that showed the bug, and never an app set to Hide, since hiding that
    /// one is what the user asked for. `suspects` (see ``MacOSHiddenApps/suspects``) pause too,
    /// so Ice can check that their icon comes back.
    func appsThatPauseHiding(runningBuilds: [String: String], suspects: Set<String> = []) -> Set<String> {
        guard pausesHidingForAppsMacOSHides else {
            return []
        }
        let learned = rememberedAppsMacOSHides.compactMap { bundle, build in runningBuilds[bundle] == build ? bundle : nil }
        return Set(learned).union(suspects.intersection(runningBuilds.keys))
            .filter { !hidden.contains("bundle:\($0)") && !MacOSHiddenApps.isIce($0) }
    }
}

/// The three states Settings offers for one menu bar item.
enum ItemVisibility: String, Codable, Hashable, Sendable {
    /// In the menu bar.
    case show
    /// Hidden from the menu bar and waiting in the Ice Bar.
    case hide
    /// Hidden from the menu bar and never shown in the Ice Bar.
    case invisible
}

// MARK: Order

extension IceSettings {
    /// Applies a new arrangement of part of the order (the Settings list or the Ice Bar's
    /// hidden items): the part's items are rearranged within the places they already hold, and
    /// every other item stays where it was. Ignored unless `arrangement` rearranges exactly the
    /// items of a part.
    mutating func reorder(_ arrangement: [String]) {
        let part = Set(arrangement)
        let slots = order.indices.filter { part.contains(order[$0]) }
        guard part.count == arrangement.count, slots.count == arrangement.count else {
            return
        }
        for (slot, id) in zip(slots, arrangement) {
            order[slot] = id
        }
    }

    /// Moves `id` into `target`'s place within the part `visible` (in its current order), as a
    /// drop onto `target` does: items between them shift one place toward where `id` was.
    mutating func move(_ id: String, onto target: String, within visible: [String]) {
        guard
            id != target,
            let from = visible.firstIndex(of: id),
            let to = visible.firstIndex(of: target)
        else {
            return
        }
        var arrangement = visible
        arrangement.remove(at: from)
        arrangement.insert(id, at: to)
        reorder(arrangement)
    }
}

// MARK: Backup

extension IceSettings {
    /// What a backup holds, one line per stored setting, listed in Backup & Restore under
    /// "A backup saves". A test keeps this in step with the stored properties.
    static let backupContentKeys: [(property: String, key: String)] = [
        ("launchAtLogin", "app.backup.contents.launchAtLogin"),
        ("language", "app.backup.contents.language"),
        ("showInMenuBar", "app.backup.contents.showInMenuBar"),
        ("hideNewItems", "app.backup.contents.hideNewItems"),
        ("hidden", "app.backup.contents.hidden"),
        ("invisible", "app.backup.contents.invisible"),
        ("order", "app.backup.contents.order"),
        ("spacers", "app.backup.contents.spacers"),
        ("addedApps", "app.backup.contents.addedApps"),
        ("pausesHidingForAppsMacOSHides", "app.backup.contents.pausesHidingForAppsMacOSHides"),
        ("allowsMenuBarReordering", "app.backup.contents.reordering"),
        ("profiles", "app.backup.contents.profiles"),
        ("triggers", "app.backup.contents.triggers"),
        ("defaultProfileID", "app.backup.contents.defaultProfile"),
        ("triggerCheckInterval", "app.backup.contents.triggerCheckInterval"),
        ("fallbackBehavior", "app.backup.contents.fallbackBehavior"),
    ]
}
