//
//  ItemRowContent.swift
//  Ice
//

import CoreTransferable
import DragonKit
import SwiftUI
import UniformTypeIdentifiers

/// The row being dragged, with the profile whose list it was dragged in.
struct ItemRowDrag: Codable, Equatable, Transferable {
    let profile: Profile.ID
    let item: String

    /// JSON, not text, so a row can't be dropped into the profile's name field.
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }

    /// What dropping it onto `target` does: it takes that row's place, as in the Ice Bar. Nil on
    /// its own place, and when the list now shows another profile.
    func move(onto target: String, rows: [String], profile: Profile.ID) -> ProfileMove? {
        guard self.profile == profile else {
            return nil
        }
        return ProfileMove(dropping: item, onto: target, rows: rows, profile: profile)
    }
}

/// One menu bar item's row, in General and in the profile sheet: grip, icon, name and its Show,
/// Hide or Invisible choice. It moves by dragging it onto another row, with Move Up and Move Down
/// in its context menu and as VoiceOver actions, and with Option-Command-Up and
/// Option-Command-Down while it has the focus.
///
/// The row starts and takes the drag itself: a grouped `Form` on macOS never starts a drag for
/// `onMove`, which works only in a `List`.
struct ItemRowContent<Accessories: View>: View {
    let item: MenuBarItem
    /// The profile whose rows are on screen, which each move names.
    let profile: Profile.ID
    /// The ids of all the rows on screen, in order.
    let rows: [String]
    @Binding var visibility: ItemVisibility
    /// Notes under the name.
    let captions: [String]
    /// Removes an added app: Remove in the context menu, and the Delete key. Nil for other items.
    let onRemove: (() -> Void)?
    /// Applies a move and returns the ids of the rows as they are then.
    let onMove: (ProfileMove) -> [String]
    /// Buttons before the choice.
    let accessories: Accessories
    @State private var isDropTarget = false

    /// The space a grouped form puts above and below a row's content.
    private static var formRowInset: CGFloat { 10 }

    init(
        item: MenuBarItem,
        profile: Profile.ID,
        rows: [String],
        visibility: Binding<ItemVisibility>,
        captions: [String] = [],
        onRemove: (() -> Void)? = nil,
        onMove: @escaping (ProfileMove) -> [String],
        @ViewBuilder accessories: () -> Accessories = { EmptyView() }
    ) {
        self.item = item
        self.profile = profile
        self.rows = rows
        _visibility = visibility
        self.captions = captions
        self.onRemove = onRemove
        self.onMove = onMove
        self.accessories = accessories()
    }

    private var moves: RowMoves {
        RowMoves(of: item.id, in: rows, profile: profile)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            ItemIcon(item: item, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                // On the name and the choice, which VoiceOver stops at: the row itself is no
                // element of its own.
                Text(ItemAppearance.name(for: item))
                    .accessibilityActions { moveActions }
                ForEach(captions, id: \.self) { caption in
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            accessories
            Picker(ItemAppearance.name(for: item), selection: $visibility) {
                Text(L("app.general.items.show")).tag(ItemVisibility.show)
                Text(L("app.general.items.hide")).tag(ItemVisibility.hide)
                Text(L("app.general.items.invisible")).tag(ItemVisibility.invisible)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityActions { moveActions }
        }
        .contextMenu {
            Button(L("app.profiles.moveUp")) { move(.up) }
                .disabled(moves.up == nil)
            Button(L("app.profiles.moveDown")) { move(.down) }
                .disabled(moves.down == nil)
            if let onRemove {
                Divider()
                Button(L("app.general.items.remove"), action: onRemove)
            }
        }
        // An ordinary row takes the focus only from people who move it with the keyboard. An added
        // app's row also takes it on a click, for the Delete key.
        .focusable(interactions: onRemove == nil ? .activate : .automatic)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard let direction = RowMoves.Direction(key: press.key, modifiers: press.modifiers), moves[direction] != nil else {
                return .ignored
            }
            move(direction)
            return .handled
        }
        .onDeleteCommand(perform: onRemove)
        // The whole height of the row can be dragged and dropped onto, without changing the layout.
        .padding(.vertical, Self.formRowInset)
        .background(isDropTarget ? Color.accentColor.opacity(0.12) : .clear)
        .contentShape(Rectangle())
        .draggable(ItemRowDrag(profile: profile, item: item.id))
        .dropDestination(for: ItemRowDrag.self) { drags, _ in
            guard let move = drags.first?.move(onto: item.id, rows: rows, profile: profile) else {
                return false
            }
            _ = onMove(move)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .padding(.vertical, -Self.formRowInset)
    }

    /// Move Up and Move Down, without the one that isn't possible.
    @ViewBuilder private var moveActions: some View {
        if moves.up != nil {
            Button(L("app.profiles.moveUp")) { move(.up) }
        }
        if moves.down != nil {
            Button(L("app.profiles.moveDown")) { move(.down) }
        }
    }

    private func move(_ direction: RowMoves.Direction) {
        guard let move = moves[direction], let position = RowPosition(of: item.id, movedFrom: rows, to: onMove(move)) else {
            return
        }
        AccessibilityNotification.Announcement(position.announcement(for: ItemAppearance.name(for: item))).post()
    }
}
