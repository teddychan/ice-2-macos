//
//  ItemGroups.swift
//  Ice
//

import Foundation

/// Which items are one row because one macOS switch turns them all: an app and its helper programs
/// (see ``MenuBarSwitches/groups``). It is worked out from macOS's list each time and never stored.
struct ItemGroups: Equatable, Sendable {
    /// Helper app's item id → the id of the row it belongs to.
    let rows: [String: String]
    /// Row id → the ids of its helper apps, in a fixed order.
    private let helpers: [String: [String]]

    static let none = ItemGroups([:])

    init(_ rows: [String: String]) {
        let rows = rows.filter { $0.key != $0.value && rows[$0.value] == nil }
        self.rows = rows
        helpers = Dictionary(grouping: rows.keys.sorted()) { rows[$0] ?? $0 }
    }

    var isEmpty: Bool { rows.isEmpty }

    /// The rows that stand for more than one app.
    var owners: [String] { helpers.keys.sorted() }

    /// The row `id` belongs to: its own when no other app's switch turns it.
    func row(of id: String) -> String {
        rows[id] ?? id
    }

    /// The rows of a profile's `order`. A row stands at its own app's place, and at its helper's only when it
    /// has none: a move changes the row's own place, and the helper's stays behind.
    func rows(in order: [String]) -> [String] {
        let places = Set(order)
        return OrderCheck.unique(order.compactMap { id in
            let row = row(of: id)
            return row == id || !places.contains(row) ? row : nil
        })
    }

    /// Every item that shares the choice of the row `id`, the row's own first.
    func members(of id: String) -> [String] {
        [id] + (helpers[id] ?? [])
    }
}

extension ItemVisibility {
    /// The choice of a row whose apps had different ones: Show wins over Hide, and Hide over
    /// Invisible. Nil when there is none.
    static func shared(by choices: [ItemVisibility]) -> ItemVisibility? {
        [.show, .hide, .invisible].first(where: choices.contains)
    }
}

extension IceSettings {
    /// The settings with one choice for all the apps of a row. An app without a place in the order
    /// that isn't hidden either was never chosen for, so it has no say.
    func grouped(by groups: ItemGroups) -> IceSettings {
        guard !groups.isEmpty else {
            return self
        }
        let known = hidden.union(order)
        var settings = self
        for owner in groups.owners {
            let members = groups.members(of: owner)
            guard let choice = ItemVisibility.shared(by: members.filter(known.contains).map(visibility)) else {
                continue
            }
            for member in members {
                settings.setVisibility(choice, for: member)
            }
        }
        return settings
    }

    /// The items a choice for the row `id` is stored for: the row's own, and each of its helpers
    /// that has a choice already.
    func stored(for id: String, in groups: ItemGroups) -> [String] {
        [id] + groups.members(of: id).dropFirst().filter { hidden.contains($0) || order.contains($0) }
    }

    /// Gives each row whose own app has no place the place and the choice of its helpers, so the
    /// row can be moved and isn't taken for a new item.
    mutating func placeRows(of groups: ItemGroups) {
        for owner in groups.owners where !order.contains(owner) && !hidden.contains(owner) {
            let helpers = Set(groups.members(of: owner).dropFirst())
            guard
                let slot = order.firstIndex(where: helpers.contains),
                let choice = ItemVisibility.shared(by: helpers.filter { hidden.contains($0) || order.contains($0) }.map(visibility))
            else {
                continue
            }
            order.insert(owner, at: slot)
            setVisibility(choice, for: owner)
        }
    }
}

extension ProfileSet {
    /// The set with one choice for all the apps of a row (see ``IceSettings/grouped(by:)``).
    func grouped(by groups: ItemGroups) -> ProfileSet {
        ProfileSet(liveSet: settings(addedApps: [:]).grouped(by: groups))
    }

    /// `choices` with each row's helpers, as they are stored.
    func stored(_ choices: [String: ItemVisibility], in groups: ItemGroups) -> [String: ItemVisibility] {
        let settings = settings(addedApps: [:])
        return choices.reduce(into: [:]) { stored, choice in
            for id in settings.stored(for: choice.key, in: groups) {
                stored[id] = choice.value
            }
        }
    }
}
