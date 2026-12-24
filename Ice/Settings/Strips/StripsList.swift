//
//  StripsList.swift
//  Ice
//

import CoreTransferable
import DragonKit
import SwiftUI
import UniformTypeIdentifiers

/// The row being dragged, with the profile whose list it was dragged in.
struct StripRowDrag: Codable, Equatable, Transferable {
    let profile: Profile.ID
    let item: String

    /// JSON, not text, so a row can't be dropped into the profile's name field.
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// The items as rows with names, notes and buttons, grouped like the strips. Each heading and each
/// item is a row of the form's section.
struct StripsList: View {
    let content: StripsContent
    let actions: StripsActions

    var body: some View {
        ForEach(StripPlace.allCases, id: \.self) { place in
            StripsListHeading(place: place, content: content)
                .modifier(StripRowDrop(content: content, actions: actions) { content.dropping($0, in: place, at: 0) })
                .listRowBackground(Color.primary.opacity(0.05))
            let items = content.items(in: place)
            if items.isEmpty, let text = place.emptyText {
                Text(text)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(StripRowDrop(content: content, actions: actions) { content.dropping($0, in: place, at: 0) })
            }
            ForEach(items) { item in
                StripsListRow(item: item, content: content, actions: actions)
            }
        }
    }
}

private struct StripsListHeading: View {
    let place: StripPlace
    let content: StripsContent

    var body: some View {
        HStack(spacing: 8) {
            Text(place.title)
                .fontWeight(.semibold)
            Text(place.detail(isLocked: content.isOrderLocked, inList: true))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if place == .shown, content.isOrderLocked {
                OrderLockedLabel()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// "Order locked", with a small lock.
struct OrderLockedLabel: View {
    var body: some View {
        Label(L("app.strips.orderLocked"), systemImage: "lock.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// One item's row: grip, icon, name, notes, buttons and its choice. The row starts and takes the
/// drag itself: a grouped `Form` on macOS never starts a drag for `onMove`.
private struct StripsListRow: View {
    let item: StripItem
    let content: StripsContent
    let actions: StripsActions

    private var commands: StripCommands {
        StripCommands(item: item, content: content, actions: actions, inList: true)
    }

    var body: some View {
        let commands = commands
        StripRowLayout(textWidth: 130) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .opacity(content.canRearrange(item.id) || item.canChangePlace ? 1 : 0)
                .accessibilityHidden(true)
            StripIcon(item: item, size: 20)
        } text: {
            // On the name and the choice, which VoiceOver stops at: the row itself is no element
            // of its own.
            Text(item.displayName)
                .accessibilityValue(content.positionText(of: item.id) ?? "")
                .accessibilityActions { commands.accessibilityActions }
            ForEach(item.allNotes(isOrderLocked: content.isOrderLocked, short: true), id: \.self) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } controls: {
            commands.buttons
            if item.canChangePlace {
                StripChoicePicker(item: item, choose: commands.choose)
                    .accessibilityActions { commands.accessibilityActions }
            }
        }
        .contextMenu { commands.menu }
        // An ordinary row takes the focus only from people who move it with the keyboard. One that
        // can be removed also takes it on a click, for the Delete key.
        .focusable(interactions: commands.remove == nil ? .activate : .automatic)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard let direction = RowMoves.Direction(key: press.key, modifiers: press.modifiers) else {
                return .ignored
            }
            let step: StripsContent.Step = direction == .up ? .back : .forward
            guard commands.canStep(step) else {
                return .ignored
            }
            commands.step(step)
            return .handled
        }
        .onDeleteCommand(perform: commands.remove)
        .modifier(StripRowDrop(content: content, actions: actions, dragged: item.id) {
            content.dropping($0, onto: item.id)
        })
    }
}

/// Makes the whole height of a row take drops and, with `dragged`, start a drag.
private struct StripRowDrop: ViewModifier {
    let content: StripsContent
    let actions: StripsActions
    var dragged: String?
    /// The change a drop of this item on the row makes. Nil when it makes none.
    let change: (String) -> StripsChange?
    @State private var isTarget = false

    /// The space a grouped form puts above and below a row's content.
    private static let formRowInset: CGFloat = 10

    init(
        content: StripsContent,
        actions: StripsActions,
        dragged: String? = nil,
        change: @escaping (String) -> StripsChange?
    ) {
        self.content = content
        self.actions = actions
        self.dragged = dragged
        self.change = change
    }

    func body(content view: Content) -> some View {
        draggable(
            view
                .padding(.vertical, Self.formRowInset)
                .background(isTarget ? Color.accentColor.opacity(0.12) : .clear)
                .contentShape(Rectangle())
        )
        .dropDestination(for: StripRowDrag.self) { drags, _ in
            guard
                let drag = drags.first, drag.profile == content.profile,
                let item = content[drag.item], let change = change(drag.item)
            else {
                return false
            }
            StripCommands(item: item, content: content, actions: actions, inList: true).perform(change)
            return true
        } isTargeted: {
            isTarget = $0
        }
        .padding(.vertical, -Self.formRowInset)
    }

    @ViewBuilder private func draggable(_ view: some View) -> some View {
        if let dragged {
            view.draggable(StripRowDrag(profile: content.profile, item: dragged))
        } else {
            view
        }
    }
}
