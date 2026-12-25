//
//  ProfileDraft.swift
//  Ice
//

import DragonKit
import Foundation

/// What the profile sheet edits (New Profile, Edit Profile, Edit Normal), apart from the book
/// until ``save(to:reserved:)``.
struct ProfileDraft: Equatable, Sendable {
    /// The id a new profile's moves name; the profile gets its own when it is saved. A restored
    /// profile can have this id too, so ``isNew`` is what tells a new one.
    private static let newID = "new"

    let id: Profile.ID

    let isNew: Bool

    /// The name as typed.
    var name: String

    /// The rows, in the order the sheet shows them.
    private(set) var rows: [MenuBarItem]

    /// The ids of the rows with the Ice icon among them (see ``SettingsModel/iceIconID``).
    private(set) var places: [String]

    private var set: ProfileSet
    /// The apps that are one row, as when the sheet opened.
    private let groups: ItemGroups

    // As it was when the sheet opened, to tell what was changed in it.
    private let originalName: String
    private var originalPlaces: [String]
    private var originalSet: ProfileSet
    /// The profile the choices come from: the one edited, or the one that was on.
    private let source: Profile.ID

    /// A new profile: the choices on now, and no name. `rows` are the rows of the profile that
    /// is on (see ``ProfileBook/listedItems(in:settings:discovered:switchedOff:pendingShown:groups:)``).
    init(newIn book: ProfileBook, rows: [MenuBarItem], groups: ItemGroups = .none) {
        self.init(
            id: Self.newID,
            isNew: true,
            name: "",
            rows: rows,
            set: book.profile(book.active)?.set ?? ProfileSet(),
            source: book.active,
            groups: groups
        )
    }

    /// The profile `id`, with its own `rows`. Nil when it is gone.
    init?(editing id: Profile.ID, in book: ProfileBook, rows: [MenuBarItem], groups: ItemGroups = .none) {
        guard let profile = book.profile(id) else {
            return nil
        }
        self.init(id: id, isNew: false, name: profile.name, rows: rows, set: profile.set, source: id, groups: groups)
    }

    private init(
        id: Profile.ID,
        isNew: Bool,
        name: String,
        rows: [MenuBarItem],
        set: ProfileSet,
        source: Profile.ID,
        groups: ItemGroups
    ) {
        let set = set.grouped(by: groups)
        self.id = id
        self.isNew = isNew
        self.name = name
        self.rows = rows
        self.set = set
        self.source = source
        self.groups = groups
        originalName = name
        places = set.order.placingIceIcon(among: rows.map(\.id))
        originalPlaces = places
        originalSet = set
    }

    /// Whether the sheet has a Name field: not for Normal.
    var hasName: Bool {
        id != Profile.normalID
    }

    /// Whether the sheet has Delete Profile….
    var canDelete: Bool {
        !isNew && hasName
    }

    /// Whether Save is enabled: the name isn't empty (see ``Profile/cleaned(_:)``).
    var canSave: Bool {
        !hasName || !Profile.cleaned(name).isEmpty
    }
}

// MARK: Text

@MainActor
extension ProfileDraft {
    var title: String {
        if isNew {
            return L("app.profiles.sheet.newTitle")
        }
        return hasName ? L("app.profiles.sheet.editTitle") : L("app.profiles.sheet.editNormalTitle")
    }

    /// The names a profile can't have in the current language, for ``save(to:reserved:)``.
    static var reservedNames: [String] {
        [L("app.profiles.normal"), L("app.profiles.automatic")]
    }

    /// "%@ is on now, so changes apply when you save.", only for the profile that is on.
    func appliesOnSave(in book: ProfileBook) -> String? {
        guard !isNew, id == book.active, let profile = book.profile(id) else {
            return nil
        }
        return String(format: L("app.profiles.sheet.appliesOnSave"), profile.displayName)
    }
}

extension Profile {
    /// The name to show: Normal's in the current language.
    @MainActor var displayName: String {
        isNormal ? L("app.profiles.normal") : name
    }
}

// MARK: Editing

extension ProfileDraft {
    func visibility(of item: String) -> ItemVisibility {
        set.visibility(of: item)
    }

    mutating func setVisibility(_ visibility: ItemVisibility, for item: String) {
        set = set.setting([item: visibility], addedApps: [:])
    }

    mutating func move(_ move: ProfileMove) {
        // Without a place of its own the Ice icon stays at the right end, unless the move is about it.
        let ice = SettingsModel.iceIconID
        let staysLast = !set.order.contains(ice) && places.last == ice
            && move.item != ice && move.place != .before(ice) && move.place != .after(ice)
        let ids = staysLast ? places.dropLast() : places
        guard move.profile == id, var arrangement = move.applied(to: Array(ids)) else {
            return
        }
        if staysLast {
            arrangement.append(ice)
        }
        let items = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows = arrangement.compactMap { items[$0] }
        places = arrangement
    }

    /// Takes the order the profile has in `book` now, because an icon moved in the menu bar changes
    /// it while the sheet is open. Not when something was rearranged in the sheet: that wins.
    mutating func followOrder(in book: ProfileBook) {
        guard places == originalPlaces, let order = book.profile(source)?.set.order else {
            return
        }
        let ice = SettingsModel.iceIconID
        if order.contains(ice), !set.order.contains(ice) {
            set.order.append(ice)
            originalSet.order.append(ice)
        }
        let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // A row stands at its own app's place, and at its helper's only when it has none.
        let rank = { [groups] (id: String) in ranks[id] ?? groups.members(of: id).compactMap { ranks[$0] }.min() ?? order.count }
        rows = rows.enumerated()
            .sorted { (rank($0.element.id), $0.offset) < (rank($1.element.id), $1.offset) }
            .map(\.element)
        places = order.placingIceIcon(among: rows.map(\.id))
        originalPlaces = places
    }

    /// Applies a change made in the strips.
    mutating func apply(_ change: StripsChange) {
        guard change.profile == id else {
            return
        }
        if let place = change.place {
            setVisibility(place.visibility, for: change.item)
        }
        if let move = change.move {
            self.move(move)
        }
    }

    /// Applies what was changed in the sheet to `book`, the newest one, and nothing else, so an
    /// item found while the sheet was open is kept. Returns the profile's id, or nil and no
    /// change when the name is empty, the profile is gone or the book has no room for a new one.
    /// A new profile isn't turned on.
    @discardableResult
    func save(to book: inout ProfileBook, reserved: [String]) -> Profile.ID? {
        guard canSave else {
            return nil
        }
        if isNew {
            // What the sheet showed is copied, also if another profile was turned on meanwhile.
            let set = book.profile(source)?.set ?? originalSet
            guard let id = book.addProfile(named: name, reserved: reserved) else {
                return nil
            }
            book.replaceSet(of: id, with: applyingChanges(to: set, addedApps: book.addedApps))
            return id
        }
        guard let set = book.profile(id)?.set else {
            return nil
        }
        if name != originalName {
            book.rename(id, to: name, reserved: reserved)
        }
        book.replaceSet(of: id, with: applyingChanges(to: set, addedApps: book.addedApps))
        return id
    }

    /// The items whose choice was changed to Show in the sheet.
    var setToShow: [String] {
        rows.map(\.id).filter { set.visibility(of: $0) == .show && originalSet.visibility(of: $0) != .show }
    }

    private func applyingChanges(to current: ProfileSet, addedApps: [String: AddedApp]) -> ProfileSet {
        // An item that left the order meanwhile (located elsewhere, or a helper now) has no row,
        // so hiding it would leave it with no way back.
        let gone = Set(originalSet.order).subtracting(current.order)
        var choices: [String: ItemVisibility] = [:]
        for item in rows.map(\.id) where !gone.contains(item) && set.visibility(of: item) != originalSet.visibility(of: item) {
            choices[item] = set.visibility(of: item)
        }
        let changed = current.setting(current.stored(choices, in: groups), addedApps: addedApps)
        guard places != originalPlaces else {
            return changed
        }
        // The Ice icon gets a place when it isn't at the right end any more, where one without is.
        var ordered = changed
        var arrangement = places.filter { !gone.contains($0) }
        let ice = SettingsModel.iceIconID
        if !ordered.order.contains(ice) {
            if arrangement.last == ice {
                arrangement.removeLast()
            } else {
                ordered.order.append(ice)
            }
        }
        return ordered.reordered(arrangement)
    }
}

extension ProfileSet {
    func visibility(of item: String) -> ItemVisibility {
        settings(addedApps: [:]).visibility(of: item)
    }

    /// The set with these choices made. An added app's helpers follow the app.
    func setting(_ choices: [String: ItemVisibility], addedApps: [String: AddedApp]) -> ProfileSet {
        var settings = settings(addedApps: addedApps)
        for (item, visibility) in choices {
            settings.setVisibility(visibility, for: item)
        }
        return ProfileSet(liveSet: settings)
    }

    func settings(addedApps: [String: AddedApp]) -> IceSettings {
        var settings = IceSettings()
        settings.hidden = hidden
        settings.invisible = invisible
        settings.order = order
        settings.addedApps = addedApps
        return settings
    }
}

// MARK: The rows of any profile

extension ProfileBook {
    /// `settings` as they would be with the profile `id` on. Nil when it is gone.
    func settings(_ settings: IceSettings, showing id: Profile.ID) -> IceSettings? {
        guard profile(id) != nil else {
            return nil
        }
        var book = self
        book.choose(id)
        return book.exported(into: settings)
    }

    /// The rows Settings lists for the profile `id`, whether or not it is on: its own order, and
    /// its own hidden items whose app isn't running. The other arguments are those of
    /// ``IceSettings/listedItems(discovered:switchedOff:pendingShown:groups:)``.
    func listedItems(
        in id: Profile.ID,
        settings: IceSettings,
        discovered: [MenuBarItem],
        switchedOff: Set<String> = [],
        pendingShown: Set<String> = [],
        groups: ItemGroups = .none
    ) -> [MenuBarItem] {
        self.settings(settings, showing: id)?
            .listedItems(discovered: discovered, switchedOff: switchedOff, pendingShown: pendingShown, groups: groups) ?? []
    }
}
