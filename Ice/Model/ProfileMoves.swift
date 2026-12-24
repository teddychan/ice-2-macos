//
//  ProfileMoves.swift
//  Ice
//

import DragonKit
import SwiftUI

/// One item's move in a profile's list. It names the profile, the item and the item's new
/// neighbour as they were on screen, never a position: the list, or the profile that is on, may
/// change before the move is applied.
struct ProfileMove: Equatable, Sendable {
    /// Where the item goes. The neighbour is an item id.
    enum Place: Equatable, Sendable {
        case before(String)
        case after(String)
        case end
    }

    let profile: Profile.ID
    let item: String
    let place: Place

    init(profile: Profile.ID, item: String, place: Place) {
        self.profile = profile
        self.item = item
        self.place = place
    }

    /// A drop onto `target` in the Ice Bar or a list in Settings, which showed `rows`: the item
    /// takes the target's place, and the items between them shift toward where it was.
    init?(dropping item: String, onto target: String, rows: [String], profile: Profile.ID) {
        guard item != target, let from = rows.firstIndex(of: item), let to = rows.firstIndex(of: target) else {
            return nil
        }
        self.init(profile: profile, item: item, place: from < to ? .after(target) : .before(target))
    }

    /// `rows` with the item moved, or nil when the item or its neighbour isn't among them.
    func applied(to rows: [String]) -> [String]? {
        guard let from = rows.firstIndex(of: item) else {
            return nil
        }
        var rest = rows
        rest.remove(at: from)
        let index: Int?
        switch place {
        case let .before(neighbour):
            index = rest.firstIndex(of: neighbour)
        case let .after(neighbour):
            index = rest.firstIndex(of: neighbour).map { $0 + 1 }
        case .end:
            index = rest.endIndex
        }
        guard let index else {
            return nil
        }
        rest.insert(item, at: index)
        return rest
    }
}

extension ProfileBook {
    /// Applies a move to the profile it names. `rows` are the ids that profile's list holds now;
    /// every item that isn't among them keeps its place. Nothing changes when the profile, the
    /// item or the neighbour is gone.
    mutating func move(_ move: ProfileMove, within rows: [String]) {
        guard let set = profile(move.profile)?.set, let arrangement = move.applied(to: rows) else {
            return
        }
        replaceSet(of: move.profile, with: set.reordered(arrangement))
    }
}

extension ProfileBook {
    /// Gives the Ice icon a place in the profile's order, at the right end, if it has none.
    mutating func placeIceIcon(in id: Profile.ID) {
        guard var set = profile(id)?.set, !set.order.contains(SettingsModel.iceIconID) else {
            return
        }
        set.order.append(SettingsModel.iceIconID)
        replaceSet(of: id, with: set)
    }
}

extension [String] {
    /// `rows`, which are in this order, with the Ice icon at its place in it, or last without one.
    func placingIceIcon(among rows: [String]) -> [String] {
        let ice = SettingsModel.iceIconID
        guard let place = firstIndex(of: ice) else {
            return rows + [ice]
        }
        let before = Set(self[..<place])
        let index = rows.lastIndex(where: before.contains).map { $0 + 1 } ?? 0
        var rows = rows
        rows.insert(ice, at: index)
        return rows
    }
}

extension ProfileSet {
    /// The set with part of its order rearranged (see ``IceSettings/reorder(_:)``).
    func reordered(_ arrangement: [String]) -> ProfileSet {
        var settings = IceSettings()
        settings.order = order
        settings.reorder(arrangement)
        var set = self
        set.order = settings.order
        return set
    }
}

/// What Move Up and Move Down do for one row. Nil means the command is disabled: the row is at
/// that end of the list.
struct RowMoves: Equatable, Sendable {
    enum Direction: Equatable, Sendable {
        case up
        case down

        /// Option-Command-Up or Option-Command-Down. Nil for any other key.
        init?(key: KeyEquivalent, modifiers: EventModifiers) {
            guard modifiers.intersection([.command, .option, .control, .shift]) == [.command, .option] else {
                return nil
            }
            switch key {
            case .upArrow: self = .up
            case .downArrow: self = .down
            default: return nil
            }
        }
    }

    let up: ProfileMove?
    let down: ProfileMove?

    init(of item: String, in rows: [String], profile: Profile.ID) {
        guard let index = rows.firstIndex(of: item) else {
            up = nil
            down = nil
            return
        }
        up = index == 0
            ? nil
            : ProfileMove(profile: profile, item: item, place: .before(rows[index - 1]))
        down = index == rows.count - 1
            ? nil
            : ProfileMove(profile: profile, item: item, place: .after(rows[index + 1]))
    }

    subscript(direction: Direction) -> ProfileMove? {
        direction == .up ? up : down
    }
}

/// A row's place in its list, counted from 1, spoken after a move.
struct RowPosition: Equatable, Sendable {
    let place: Int
    let count: Int

    init(place: Int, count: Int) {
        self.place = place
        self.count = count
    }

    /// Where `item` is now. Nil when it didn't move.
    init?(of item: String, movedFrom before: [String], to after: [String]) {
        guard let index = after.firstIndex(of: item), index != before.firstIndex(of: item) else {
            return nil
        }
        self.init(place: index + 1, count: after.count)
    }

    /// What VoiceOver says, such as "Wi-Fi, 3 of 8". `name` is the item's.
    @MainActor
    func announcement(for name: String) -> String {
        String(format: L("app.profiles.moved"), name, place, count)
    }
}
