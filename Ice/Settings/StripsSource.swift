//
//  StripsSource.swift
//  Ice
//

import DragonKit

/// What the strips need to know about the order in the menu bar.
struct StripsOrder: Equatable {
    /// Whether Ice 2 can change the order now. Otherwise Shown is locked to the real one.
    var isAllowed = false
    /// The ids in the menu bar from left to right.
    var realOrder: [String] = []
    /// The icons Ice 2 can't move.
    var unmatched: Set<String> = []
    /// The icons macOS didn't move, each with the one it is right of now.
    var didNotMove: [String: String?] = [:]
    /// Whether the Ice icon is in the menu bar.
    var hasIceIcon = true
}

@MainActor
extension StripsOrder {
    init(_ order: MenuBarOrder, hasIceIcon: Bool) {
        self.init(realOrder: order.realOrder, unmatched: order.unmatched, hasIceIcon: hasIceIcon)
        switch order.state {
        case .locked, .lost, .unknownContents, .iceIconOff:
            isAllowed = false
        case let .didNotMove(icons):
            isAllowed = true
            didNotMove = icons
        case .idle, .waitingForItem, .movedElsewhere, .cannotCheck:
            isAllowed = true
        }
    }
}

extension StripsNotice {
    /// What General says about the order. A menu bar that can't be read for another reason than
    /// being full has nothing the user could do about it.
    init?(state: MenuBarOrder.State, isFull: Bool, profile: String) {
        switch state {
        case .locked, .lost: self = .orderNotAllowed
        case .movedElsewhere: self = .movedElsewhere(profile: profile)
        case .iceIconOff: self = .iceIconOff
        case .cannotCheck where isFull: self = .menuBarFull
        case .cannotCheck, .unknownContents, .idle, .waitingForItem, .didNotMove: return nil
        }
    }
}

/// The buttons an item has in General besides its choice.
enum ItemButton: String {
    case locate
    case remove
    case hideAgain
    case turnOn

    @MainActor var title: String {
        switch self {
        case .locate: L("app.general.items.locate")
        case .remove: L("app.general.items.remove")
        case .hideAgain: L("app.switches.row.hideAgain")
        case .turnOn: L("app.switches.turnOn")
        }
    }
}

// MARK: What the strips show

extension SettingsModel {
    /// The name of the profile that is on.
    var activeProfileName: String {
        book.profile(book.active)?.displayName ?? L("app.profiles.normal")
    }

    /// The strips in General: the profile that is on, with every note and button.
    func generalStrips(order: StripsOrder, notice: StripsNotice? = nil) -> StripsContent {
        let settings = settings.grouped(by: currentGroups())
        return strips(
            profile: book.active,
            ids: stripIDs(in: book.active),
            rows: listedItems,
            order: order,
            notice: notice,
            visibility: { settings.visibility(of: $0) },
            buttons: { self.buttons(for: $0) }
        )
    }

    /// The strips in the profile sheet. What was changed there counts only in the sheet, so it has
    /// no buttons, and no marks about the menu bar.
    func strips(of draft: ProfileDraft, order: StripsOrder) -> StripsContent {
        var order = order
        order.didNotMove = [:]
        return strips(
            profile: draft.id,
            ids: draft.places,
            rows: draft.rows,
            order: order,
            notice: nil,
            visibility: { draft.visibility(of: $0) },
            buttons: { _ in [] }
        )
    }

    private func strips(
        profile: Profile.ID,
        ids: [String],
        rows: [MenuBarItem],
        order: StripsOrder,
        notice: StripsNotice?,
        visibility: (String) -> ItemVisibility,
        buttons: (MenuBarItem) -> [ItemButton]
    ) -> StripsContent {
        let rows = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func mark(_ id: String) -> StripMark? {
            order.didNotMove[id].map { .didNotMove(rightOf: $0.flatMap(iconName)) }
        }
        let items = ids.compactMap { id -> StripItem? in
            if id == Self.iceIconID {
                guard order.hasIceIcon else {
                    return nil
                }
                return .iceIcon(
                    id: id,
                    name: Constants.displayName,
                    canBeOrdered: !order.unmatched.contains(id),
                    mark: mark(id)
                )
            }
            guard let item = rows[id] else {
                return nil
            }
            let choice = visibility(id)
            // A note about what the profile that is on does isn't true for another choice.
            let note = switchNote(of: item).flatMap { $0.applies(to: choice) ? $0 : nil }
            return StripItem(
                item,
                name: ItemAppearance.name(for: item),
                place: StripPlace(choice),
                notes: [note?.text, addedAppStatus(item)?.text].compactMap { $0 },
                buttons: buttons(item).map { StripButton(id: $0.rawValue, title: $0.title, isRemove: $0 == .remove) },
                isFaded: note == .offInSystemSettings,
                canBeOrdered: !order.unmatched.contains(id),
                mark: mark(id)
            )
        }
        return StripsContent(
            profile: profile,
            items: items,
            lockedOrder: order.isAllowed ? nil : lockedOrder(order.realOrder),
            notice: notice
        )
    }

    /// The real order in the ids of the rows, a row standing where its first icon is.
    private func lockedOrder(_ realOrder: [String]) -> [String] {
        let groups = currentGroups()
        var seen = Set<String>()
        return realOrder.map(groups.row).filter { seen.insert($0).inserted }
    }

    private func iconName(_ id: String) -> String? {
        if id == Self.iceIconID {
            return Constants.displayName
        }
        return MenuBarItem(id: id, name: settings.names[id] ?? "").map { ItemAppearance.name(for: $0) }
    }

    /// The buttons of an item in General.
    func buttons(for item: MenuBarItem) -> [ItemButton] {
        var buttons: [ItemButton] = []
        switch switchNote(of: item) {
        case .showing: buttons.append(.hideAgain)
        case .offInSystemSettings: buttons.append(.turnOn)
        case .noSwitch, .cannotHide, nil: break
        }
        if isAdded(item) {
            if addedAppStatus(item) == .notFound {
                buttons.append(.locate)
            }
            buttons.append(.remove)
        }
        return buttons
    }
}

private extension ItemSwitchNote {
    /// Whether the note fits an item with this choice. One in the profile sheet can have another
    /// choice than the one the note was made for.
    func applies(to choice: ItemVisibility) -> Bool {
        switch self {
        case .noSwitch, .cannotHide: true
        case .showing: choice != .show
        case .offInSystemSettings: choice == .show
        }
    }
}

extension SettingsModel.AddedAppStatus {
    @MainActor var text: String {
        switch self {
        case .notFound: L("app.general.items.notFound")
        case .notRunning: L("app.general.items.notRunning")
        case .iconNotFound: L("app.general.items.iconNotFound")
        }
    }
}
