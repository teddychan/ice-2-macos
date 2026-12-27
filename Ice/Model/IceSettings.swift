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

    /// The image shown for Ice's own menu bar item.
    var menuBarIcon = MenuBarIcon.dot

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

    /// The apps added in Settings so they hide even before Ice sees them (see ``AddedApp``):
    /// bundle identifier → the app. An older 3.x build ignores it and still hides them, because
    /// their helpers' visibility is kept in ``hidden`` too.
    var addedApps: [String: AddedApp] = [:]

    /// The last name seen for each item, so an app that isn't running stays readable.
    var names: [String: String] = [:]

    /// Not used since 3.4.0. Up to 3.3.2 it paused hiding while an app in ``appsMacOSHides`` ran.
    /// Kept and written back as it was, so an older version finds it again.
    var pausesHidingForAppsMacOSHides = true

    /// Not used since 3.4.0. Up to 3.3.2 it held the apps whose icons macOS dropped while Ice hid
    /// others: bundle identifier → build. Kept and written back as it was, too.
    var appsMacOSHides: [String: String] = [:]

    /// The export that ``hidden``, ``invisible``, ``order`` and ``addedApps`` came from (see
    /// ``ProfileStorage``). Nil in settings an older version saved, or from before profiles.
    var exportedFor: ProfileTag?

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, language, showInMenuBar, menuBarIcon, hideNewItems
        case hidden, invisible, order, addedApps, names
        case pausesHidingForAppsMacOSHides, appsMacOSHides, exportedFor
    }

    init() {}

    /// Settings saved before the menu bar icon setting existed carry no `menuBarIcon` key; they
    /// keep the dot. Every other field decodes as before.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        language = try container.decodeIfPresent(String.self, forKey: .language)
        showInMenuBar = try container.decode(Bool.self, forKey: .showInMenuBar)
        menuBarIcon = (try? container.decode(MenuBarIcon.self, forKey: .menuBarIcon)) ?? .dot
        hideNewItems = try container.decode(Bool.self, forKey: .hideNewItems)
        hidden = try container.decode(Set<String>.self, forKey: .hidden)
        invisible = try container.decode(Set<String>.self, forKey: .invisible)
        order = try container.decode([String].self, forKey: .order)
        addedApps = try container.decode([String: AddedApp].self, forKey: .addedApps)
        names = try container.decode([String: String].self, forKey: .names)
        pausesHidingForAppsMacOSHides = try container.decode(Bool.self, forKey: .pausesHidingForAppsMacOSHides)
        appsMacOSHides = try container.decode([String: String].self, forKey: .appsMacOSHides)
        exportedFor = try container.decodeIfPresent(ProfileTag.self, forKey: .exportedFor)
    }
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
    /// each app's current name. An app in `groups` joins as the row it belongs to.
    mutating func merge(discovered: [MenuBarItem], groups: ItemGroups = .none) {
        // A helper's item is its added app's, which keeps the name it was added with.
        let owners = helperOwners
        recordIconBundles(discovered: discovered, owners: owners)
        placeRows(of: groups)
        var known = Set(order)
        for original in discovered {
            let item = canonical(original, owners: owners)
            let row = groups.row(of: item.id)
            if known.insert(row).inserted {
                addNew(row)
            }
            if let bundle = original.bundleIdentifier, owners[bundle] == nil, !item.name.isEmpty, names[item.id] != item.name {
                names[item.id] = item.name
            }
        }
    }

    /// Adds an item Ice hasn't ordered before to the end of the order, set to Hide when
    /// ``hideNewItems`` is on. Every way an item first joins the order comes through here, so
    /// the default applies once, and an item already ordered keeps the choice it has.
    mutating func addNew(_ id: String) {
        order.append(id)
        if hideNewItems {
            hidden.insert(id)
        }
    }

    /// The items Settings lists, in order: everything on screen now, plus hidden items whose
    /// app isn't running so they can still be shown again, plus the items the user turned off in
    /// System Settings (`switchedOff`). A shown app that quit drops out of the list but keeps its
    /// place in the order for when it returns. An id in `pendingShown` (just set to Show, so no
    /// longer hidden and absent from the last read, which began while it was hidden) stays listed
    /// until a later read confirms or rejects it. The apps of a row in `groups` are listed once.
    func listedItems(
        discovered: [MenuBarItem],
        switchedOff: Set<String> = [],
        pendingShown: Set<String> = [],
        groups: ItemGroups = .none
    ) -> [MenuBarItem] {
        let settings = grouped(by: groups)
        let owners = helperOwners
        let present = Dictionary(
            discovered.map { canonical($0, owners: owners) }.map { row(of: $0, in: groups) }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let switchedOff = Set(switchedOff.map(groups.row))
        let pendingShown = Set(pendingShown.map(groups.row))
        // An app that is off may never have been on screen for Ice to order it.
        let unordered = switchedOff.subtracting(order).sorted()
        // A helper of an added app is listed as that app, never as a row of its own.
        let helpers = Set(owners.keys.map { "bundle:\($0)" })
        return OrderCheck.unique(groups.rows(in: order) + unordered).compactMap { id in
            guard !helpers.contains(id) else {
                return nil
            }
            if let item = present[id] {
                return item
            }
            // An added app stays listed, running or not, until it is removed.
            guard settings.hidden.contains(id) || switchedOff.contains(id) || pendingShown.contains(id)
                || addedApp(for: id) != nil
            else {
                return nil
            }
            return MenuBarItem(id: id, name: names[id] ?? "").map(withAddedPath)
        }
    }

    /// The item as the row it belongs to.
    private func row(of item: MenuBarItem, in groups: ItemGroups) -> MenuBarItem {
        let id = groups.row(of: item.id)
        guard id != item.id else {
            return item
        }
        return MenuBarItem(id: id, name: names[id] ?? item.name).map(withAddedPath) ?? item
    }

    /// What the Ice Bar shows: the hidden items, in order, that still have something to open.
    /// Hidden items are absent from MenuBarAgent's tree, so for an app the sign is that it is
    /// running; a system item is always there.
    func iceBarItems(
        discovered: [MenuBarItem],
        runningBundles: Set<String>,
        groups: ItemGroups = .none
    ) -> [MenuBarItem] {
        let settings = grouped(by: groups)
        return listedItems(discovered: discovered, groups: groups).filter { item in
            settings.visibility(of: item.id) == .hide
                && groups.members(of: item.id).contains { member in
                    MenuBarItem(id: member, name: "").map { isRunning($0, runningBundles: runningBundles) } ?? false
                }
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

/// The three states Settings offers for one menu bar item.
enum ItemVisibility: Hashable, Sendable {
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
        ("menuBarIcon", "app.backup.contents.menuBarIcon"),
        ("hideNewItems", "app.backup.contents.hideNewItems"),
        ("hidden", "app.backup.contents.hidden"),
        ("invisible", "app.backup.contents.invisible"),
        ("order", "app.backup.contents.order"),
        ("addedApps", "app.backup.contents.addedApps"),
    ]
}
