//
//  StripsContent.swift
//  Ice
//

import Foundation

/// The three strips, from top to bottom.
enum StripPlace: String, CaseIterable, Codable, Sendable {
    case shown
    case hidden
    case invisible

    init(_ visibility: ItemVisibility) {
        switch visibility {
        case .show: self = .shown
        case .hide: self = .hidden
        case .invisible: self = .invisible
        }
    }

    var visibility: ItemVisibility {
        switch self {
        case .shown: .show
        case .hidden: .hide
        case .invisible: .invisible
        }
    }
}

/// A button an item has besides its choice, such as Remove or Hide Again. The owner of the strips
/// names it, and gets its id back in ``StripsActions/press``.
struct StripButton: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    var help: String?
    /// The Delete key presses it, too.
    var isRemove = false
}

/// What is said about an item that needs attention.
enum StripMark: Equatable, Sendable {
    /// macOS didn't move it. The name of the icon it is right of now; nil when that isn't known.
    case didNotMove(rightOf: String?)
}

/// One icon in a strip, or one row in the list.
struct StripItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case item(MenuBarItem)
        /// Ice's own icon. It moves within Shown and never leaves it.
        case iceIcon
        case controlCenter
        case clock
    }

    let id: String
    let kind: Kind
    /// Empty for the clock and Control Center, which the view names.
    var name: String
    var place: StripPlace
    var notes: [String] = []
    var buttons: [StripButton] = []
    /// Drawn pale: it isn't in the menu bar, because it is turned off in System Settings.
    var isFaded = false
    /// False for an icon whose place in the menu bar Ice can't set. It stays in its place in Shown.
    var canBeOrdered = true
    var mark: StripMark?

    init(
        _ item: MenuBarItem,
        name: String,
        place: StripPlace,
        notes: [String] = [],
        buttons: [StripButton] = [],
        isFaded: Bool = false,
        canBeOrdered: Bool = true,
        mark: StripMark? = nil
    ) {
        id = item.id
        kind = .item(item)
        self.name = name
        self.place = place
        self.notes = notes
        self.buttons = buttons
        self.isFaded = isFaded
        self.canBeOrdered = canBeOrdered
        self.mark = mark
    }

    private init(id: String, kind: Kind, name: String) {
        self.id = id
        self.kind = kind
        self.name = name
        place = .shown
    }

    /// Ice's own icon. `id` is the one the profile's order and the order engine have for it.
    static func iceIcon(id: String, name: String, canBeOrdered: Bool = true, mark: StripMark? = nil) -> StripItem {
        var item = StripItem(id: id, kind: .iceIcon, name: name)
        item.canBeOrdered = canBeOrdered
        item.mark = mark
        return item
    }

    /// Control Center and the clock, which macOS keeps at the right end.
    static let fixedItems = [
        StripItem(id: "fixed:controlCenter", kind: .controlCenter, name: ""),
        StripItem(id: "fixed:clock", kind: .clock, name: ""),
    ]

    /// Whether macOS keeps it at the right end.
    var isFixed: Bool { kind == .controlCenter || kind == .clock }

    /// Whether it can go to another strip.
    var canChangePlace: Bool {
        if case .item = kind { true } else { false }
    }

    var menuBarItem: MenuBarItem? {
        if case let .item(item) = kind { item } else { nil }
    }
}

/// What is said above the strips. At most one at a time.
enum StripsNotice: Equatable, Sendable {
    /// The order file isn't chosen: "Change the order in the menu bar too", with Allow….
    case orderNotAllowed
    /// The menu bar has another order now. `profile` is the name of the profile that is on.
    case movedElsewhere(profile: String)
    case menuBarFull
    case iceIconOff
}

/// One change made in the strips or the list. It names items, never positions, so it still means
/// the same when the list changed before it is applied.
struct StripsChange: Equatable, Sendable {
    let profile: Profile.ID
    let item: String
    /// The item's new choice; nil when it stays in its strip.
    var place: StripPlace?
    /// Its new place in the profile's order; nil when the order stays.
    var move: ProfileMove?
}

/// What the strips and the list show, for one profile. A value: each change gives new content.
struct StripsContent: Equatable, Sendable {
    let profile: Profile.ID
    /// Every item but the clock and Control Center, in the profile's order.
    private(set) var items: [StripItem]
    /// Without the order file: the ids in the order the menu bar really has. Shown follows it and
    /// can't be rearranged. Nil when the order can be changed.
    let lockedOrder: [String]?
    var notice: StripsNotice?

    init(profile: Profile.ID, items: [StripItem], lockedOrder: [String]? = nil, notice: StripsNotice? = nil) {
        self.profile = profile
        var seen = Set<String>()
        self.items = items.filter { !$0.isFixed && seen.insert($0.id).inserted }
        self.lockedOrder = lockedOrder
        self.notice = notice
    }

    var isOrderLocked: Bool { lockedOrder != nil }

    /// The items of a strip from left to right, without the clock and Control Center.
    func items(in place: StripPlace) -> [StripItem] {
        let strip = items.filter { $0.place == place }
        guard place == .shown, let lockedOrder else {
            return strip
        }
        // Icons that aren't in the menu bar now come first, in the profile's order.
        let ranks = Dictionary(lockedOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return strip.enumerated()
            .sorted { (ranks[$0.element.id] ?? -1, $0.offset) < (ranks[$1.element.id] ?? -1, $1.offset) }
            .map(\.element)
    }

    /// Everything drawn in a strip: in Shown, Control Center and the clock end it.
    func drawnItems(in place: StripPlace) -> [StripItem] {
        items(in: place) + (place == .shown ? StripItem.fixedItems : [])
    }

    subscript(id: String) -> StripItem? {
        items.first { $0.id == id } ?? StripItem.fixedItems.first { $0.id == id }
    }

    /// An item's place in its strip, counted from 1. Nil for the clock and Control Center.
    func position(of id: String) -> RowPosition? {
        guard let item = items.first(where: { $0.id == id }) else {
            return nil
        }
        let strip = items(in: item.place)
        return strip.firstIndex { $0.id == id }.map { RowPosition(place: $0 + 1, count: strip.count) }
    }
}

extension StripsContent {
    /// The icon an arrow key goes to from the selected one, the clock and Control Center
    /// included. From outside the strip: its first or last icon. Nil at the end of the strip.
    func neighbour(of id: String?, in place: StripPlace, _ step: Step) -> String? {
        let ids = drawnItems(in: place).map(\.id)
        guard let index = id.flatMap({ ids.firstIndex(of: $0) }) else {
            return step == .forward ? ids.first : ids.last
        }
        let next = step == .forward ? index + 1 : index - 1
        return ids.indices.contains(next) ? ids[next] : nil
    }
}

// MARK: Changes

extension StripsContent {
    enum Step: Equatable, Sendable {
        /// Left in a strip, up in the list.
        case back
        /// Right in a strip, down in the list.
        case forward
    }

    /// Whether the item can be rearranged within the strip it is in.
    func canRearrange(_ id: String) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else {
            return false
        }
        return item.place != .shown || (!isOrderLocked && item.canBeOrdered)
    }

    /// Dropping an item into a strip. `index` counts that strip's items without the dropped one,
    /// and without the clock and Control Center: nothing lands right of those. Nil when the item
    /// may not go there, or is there already.
    func dropping(_ id: String, in place: StripPlace, at index: Int) -> StripsChange? {
        guard let item = items.first(where: { $0.id == id }) else {
            return nil
        }
        let changesPlace = item.place != place
        guard changesPlace ? item.canChangePlace : canRearrange(id) else {
            return nil
        }
        var change = StripsChange(profile: profile, item: id, place: changesPlace ? place : nil)
        // In a locked Shown the menu bar decides where it goes.
        if place != .shown || !isOrderLocked {
            let others = items(in: place).filter { $0.id != id }
            let index = min(max(index, 0), others.count)
            if !changesPlace, position(of: id)?.place == index + 1 {
                return nil
            }
            if index < others.count {
                change.move = ProfileMove(profile: profile, item: id, place: .before(others[index].id))
            } else if let last = others.last {
                change.move = ProfileMove(profile: profile, item: id, place: .after(last.id))
            }
        }
        return change
    }

    /// Where an item dropped at `index` stands afterwards, counted from 0: where the gap opens
    /// while it is dragged. Nil when it may not go there.
    func landing(of id: String, in place: StripPlace, at index: Int) -> Int? {
        guard let item = items.first(where: { $0.id == id }) else {
            return nil
        }
        guard item.place == place ? canRearrange(id) : item.canChangePlace else {
            return nil
        }
        let after = dropping(id, in: place, at: index).map(applying) ?? self
        return after.position(of: id).map { $0.place - 1 }
    }

    /// Dropping an item onto another one: it takes that one's place.
    func dropping(_ id: String, onto target: String) -> StripsChange? {
        guard id != target, let item = items.first(where: { $0.id == id }), let other = self[target] else {
            return nil
        }
        let strip = items(in: other.place)
        // The clock and Control Center end the strip.
        guard let to = strip.firstIndex(where: { $0.id == target }) else {
            return dropping(id, in: other.place, at: strip.count)
        }
        // Without the item, everything after it is one place further left, so its old index means
        // "after the target" when it comes from the left, and "before it" otherwise.
        return dropping(item.id, in: other.place, at: to)
    }

    /// Move Left and Move Right, or Move Up and Move Down in the list. Nil at that end.
    func stepping(_ id: String, _ step: Step) -> StripsChange? {
        guard let item = self[id], let position = position(of: id) else {
            return nil
        }
        let index = position.place - 1 + (step == .back ? -1 : 1)
        guard (0..<position.count).contains(index) else {
            return nil
        }
        return dropping(id, in: item.place, at: index)
    }

    /// Show, Hide or Invisible: the item changes strips and keeps its place in the order.
    func choosing(_ place: StripPlace, for id: String) -> StripsChange? {
        guard let item = self[id], item.canChangePlace, item.place != place else {
            return nil
        }
        return StripsChange(profile: profile, item: id, place: place)
    }

    /// The content after a change. The same content when it doesn't fit any more.
    func applying(_ change: StripsChange) -> StripsContent {
        guard change.profile == profile, let index = items.firstIndex(where: { $0.id == change.item }) else {
            return self
        }
        var content = self
        if let place = change.place {
            content.items[index].place = place
        }
        if let order = change.move?.applied(to: items.map(\.id)) {
            let byID = Dictionary(content.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            content.items = order.compactMap { byID[$0] }
        }
        return content
    }
}

/// What the strips ask of the pane or sheet they are in.
@MainActor
struct StripsActions {
    /// Applies a change: in General at once, in the sheet to its draft.
    var change: (StripsChange) -> Void
    /// A button of an item: the button's id, then the item's.
    var press: (_ button: String, _ item: String) -> Void = { _, _ in }
    /// Allow…, for the order file. Nil leaves the button out.
    var allow: (() -> Void)?
    /// Try Again, for an icon macOS didn't move. Nil leaves the button out.
    var tryAgain: (() -> Void)?
    var keepNewOrder: () -> Void = {}
    var useProfileOrder: () -> Void = {}
}
