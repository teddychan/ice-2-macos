//
//  MenuBarStripsView.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI

/// Icons or List. Remembered on this Mac, and not part of a profile or a backup.
enum StripsDisplay: String, CaseIterable {
    case icons
    case list

    static let key = "MenuBarItemsDisplay"

    @MainActor var title: String { L("app.strips.\(rawValue)") }
}

/// The section's title with the switch between Icons and List, for the section's header.
struct MenuBarStripsHeader: View {
    @AppStorage(StripsDisplay.key) private var display = StripsDisplay.icons

    var body: some View {
        HStack {
            Text(L("app.general.items"))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Picker(L("app.general.items"), selection: $display) {
                ForEach(StripsDisplay.allCases, id: \.self) { display in
                    Text(display.title).tag(display)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// The menu bar items of one profile as three strips, or as a list. Its parts are rows of the form
/// section it stands in, under a ``MenuBarStripsHeader``.
struct MenuBarStripsView: View {
    let content: StripsContent
    let actions: StripsActions
    @AppStorage(StripsDisplay.key) private var display = StripsDisplay.icons
    /// The id of the icon the line under the strips is for.
    @State var selected: String?

    var body: some View {
        if let notice = content.notice {
            StripsNoticeRow(notice: notice, actions: actions)
        }
        switch display {
        case .icons:
            StripsIcons(content: content, actions: actions, selected: $selected)
            StripSelectionLine(content: content, actions: actions, selected: selected)
        case .list:
            StripsList(content: content, actions: actions)
        }
    }
}

// MARK: The line under the strips

/// The selected icon's name, notes, buttons and choices. Without one, how to get there.
private struct StripSelectionLine: View {
    let content: StripsContent
    let actions: StripsActions
    let selected: String?

    var body: some View {
        Group {
            if let item = selected.flatMap({ content[$0] }) {
                line(StripCommands(item: item, content: content, actions: actions, inList: false))
            } else {
                Text(L("app.strips.hint"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // As high with an item as without one, so the pane doesn't jump on a click.
        .frame(minHeight: 34)
    }

    private func line(_ commands: StripCommands) -> some View {
        let item = commands.item
        let isLocked = content.isOrderLocked && item.place == .shown && !item.isFixed
        return StripRowLayout(textWidth: item.isFixed ? 0 : 190) {
            if item.isFixed {
                Image(systemName: "lock.fill")
                    .frame(width: 24)
                    .accessibilityHidden(true)
            } else {
                StripIcon(item: item, size: 24)
            }
        } text: {
            Text(item.displayName)
            ForEach(captions(item, isLocked: isLocked), id: \.self) { caption in
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } controls: {
            // The row above the strips has the same button.
            if isLocked, content.notice != .orderNotAllowed, let allow = actions.allow {
                Button(L("app.order.allow"), action: allow)
                    .fixedSize()
            }
            commands.buttons
            if content.canRearrange(item.id), !commands.canTryAgain {
                ControlGroup {
                    arrow("chevron.left", commands.backTitle, .back, commands)
                    arrow("chevron.right", commands.forwardTitle, .forward, commands)
                }
                .fixedSize()
            }
            if item.canChangePlace {
                StripChoicePicker(item: item, choose: commands.choose)
            }
        }
    }

    private func arrow(
        _ symbol: String,
        _ title: String,
        _ step: StripsContent.Step,
        _ commands: StripCommands
    ) -> some View {
        Button { commands.step(step) } label: {
            Image(systemName: symbol)
        }
        .help(title)
        .accessibilityLabel(title)
        .disabled(!commands.canStep(step))
    }

    /// The notes. An item without any says where it is.
    private func captions(_ item: StripItem, isLocked: Bool) -> [String] {
        var captions = item.allNotes(isOrderLocked: content.isOrderLocked)
        if isLocked {
            // Ice's own icon can't be hidden here, so it gets only the first half.
            captions.append(L(item.canChangePlace ? "app.strips.lockedNote" : "app.strips.orderLocked"))
        }
        return captions.isEmpty ? [content.positionText(of: item.id)].compactMap { $0 } : captions
    }
}

// MARK: The strips

/// An icon in the air.
private struct StripsDrag: Equatable {
    struct Target: Equatable {
        let place: StripPlace
        /// Where the dropped icon stands afterwards, counted from 0.
        let index: Int
        /// The index to drop at, among the strip's other icons.
        let dropIndex: Int
    }

    /// Nil when the drag didn't start on an icon that can be dragged.
    let item: String?
    var location: CGPoint
    var target: Target?
}

/// The three strips.
///
/// One gesture around all three starts and takes the drag. A form on macOS doesn't start a drag
/// for `onMove`, and the icon in the air leaves its strip, which would end a gesture of its own.
private struct StripsIcons: View {
    let content: StripsContent
    let actions: StripsActions
    @Binding var selected: String?

    @State private var frames: [StripPlace: CGRect] = [:]
    @State private var drag: StripsDrag?
    @GestureState private var isDragging = false
    @State private var hovered: String?
    /// The time the clock shows. Read when the strips appear and when the pointer comes in, so
    /// that nothing runs for it.
    @State private var time = Self.currentTime()
    @FocusState private var focused: StripPlace?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private static let space = "strips"
    private static let cell: CGFloat = 28
    /// The line before Control Center, with the space around it.
    private static let divider: CGFloat = 13

    private static func currentTime() -> String {
        Date.now.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(StripPlace.allCases, id: \.self) { place in
                VStack(alignment: .leading, spacing: 5) {
                    heading(place)
                    strip(place)
                }
            }
        }
        .padding(.vertical, 4)
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topLeading) { floating }
        .contentShape(Rectangle())
        .simultaneousGesture(dragGesture)
        .onChange(of: isDragging) {
            // The system can end a drag without a drop.
            if !isDragging {
                drag = nil
            }
        }
        .onHover { inside in
            if inside {
                time = Self.currentTime()
            }
        }
        .onAppear { time = Self.currentTime() }
    }

    private func heading(_ place: StripPlace) -> some View {
        HStack(spacing: 7) {
            Text(place.title)
                .fontWeight(.semibold)
            Text(place.detail(isLocked: content.isOrderLocked))
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if place == .shown, content.isOrderLocked {
                OrderLockedLabel()
            }
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: One strip

    private func strip(_ place: StripPlace) -> some View {
        let items = arranged(place)
        let layout = layout(items, in: place)
        return ZStack(alignment: .topLeading) {
            StripBackground(place: place, isTarget: drag?.target?.place == place)
            if items.isEmpty, let text = place.emptyText {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(Array(zip(items, layout.frames)), id: \.0.id) { item, frame in
                cell(item, in: place)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: layout.height)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
            frames[place] = $0
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: items.map(\.id))
        .overlay {
            // Without a selected icon the strip itself shows that it has the focus.
            if focused == place, selectedItem(in: place) == nil {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
            }
        }
        // Tab reaches a strip as it reaches any control. After a click on an icon the strip takes
        // the arrow keys too.
        .focusable(interactions: selectedItem(in: place) == nil ? .activate : .automatic)
        .focused($focused, equals: place)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { arrowKey($0, in: place) }
        .onDeleteCommand(perform: selectedItem(in: place).flatMap { commands($0).remove })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(place.title)
    }

    @ViewBuilder private func cell(_ item: StripItem, in place: StripPlace) -> some View {
        if let drag, drag.item == item.id {
            // Where the icon in the air lands.
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor.opacity(0.25))
                .strokeBorder(Color.accentColor, lineWidth: 1)
                .accessibilityHidden(true)
        } else {
            let commands = commands(item)
            HStack(spacing: 0) {
                if item.kind == .controlCenter {
                    Rectangle()
                        .fill(.secondary)
                        .frame(width: 1)
                        .frame(width: Self.divider)
                }
                face(item)
            }
            .contentShape(Rectangle())
            .onTapGesture { select(item) }
            .onHover { inside in
                if inside {
                    hovered = item.id
                } else if hovered == item.id {
                    hovered = nil
                }
            }
            .contextMenu { commands.menu }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.displayName)
            .accessibilityValue(
                ([content.positionText(of: item.id)].compactMap { $0 }
                    + item.allNotes(isOrderLocked: content.isOrderLocked)).joined(separator: ". ")
            )
            .accessibilityAddTraits(selected == item.id ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(item) }
            .accessibilityActions { commands.accessibilityActions }
        }
    }

    private func face(_ item: StripItem) -> some View {
        let isSelected = selected == item.id
        return Group {
            if item.kind == .clock {
                Text(time)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            } else {
                StripIcon(item: item, size: 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.25))
                    .strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 2 : 1.5)
            }
        }
        .overlay {
            // The strip has the focus and the keys go to this icon.
            if isSelected, focused == item.place {
                RoundedRectangle(cornerRadius: 8)
                    .inset(by: -2)
                    .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 2)
            }
        }
        .overlay(alignment: .topTrailing) {
            if item.mark != nil {
                StripMarkBadge()
                    .offset(x: 3, y: -3)
            }
        }
    }

    // MARK: What is in the air, and the name under the pointer

    @ViewBuilder private var floating: some View {
        if let drag, let item = drag.item.flatMap({ content[$0] }) {
            VStack(spacing: 4) {
                NameBubble(name: item.displayName)
                StripIcon(item: item, size: 24)
                    .shadow(radius: 3, y: 2)
            }
            .fixedSize()
            // The icon's middle is at the pointer, the name above it.
            .visualEffect { [location = drag.location] view, geometry in
                view.offset(x: location.x - geometry.size.width / 2, y: location.y - geometry.size.height + 12)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else if let hovered, let item = content[hovered], let frame = frame(of: item) {
            NameBubble(name: item.displayName)
                .fixedSize()
                // Under the icon, over it in the bottom strip, and inside the box at both ends.
                .visualEffect { [right = frames[item.place]?.maxX ?? frame.maxX, isLast = item.place == .invisible] bubble, geometry in
                    let size = geometry.size
                    return bubble.offset(
                        x: max(min(frame.midX - size.width / 2, right - size.width), 0),
                        y: isLast ? frame.minY - size.height - 4 : frame.maxY + 4
                    )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Where an icon is, in the space of all the strips.
    private func frame(of item: StripItem) -> CGRect? {
        let items = arranged(item.place)
        guard let strip = frames[item.place], let index = items.firstIndex(where: { $0.id == item.id }) else {
            return nil
        }
        return layout(items, in: item.place).frames[index].offsetBy(dx: strip.minX, dy: strip.minY)
    }

    // MARK: Arranging

    /// The icons of a strip as they are drawn now: while one is dragged, with its gap where it
    /// lands. Outside the strips that is where it came from.
    private func arranged(_ place: StripPlace) -> [StripItem] {
        guard let drag, let target = drag.target, let id = drag.item, let item = content[id] else {
            return content.drawnItems(in: place)
        }
        var items = content.drawnItems(in: place).filter { $0.id != id }
        if place == target.place {
            items.insert(item, at: min(target.index, items.count))
        }
        return items
    }

    private func layout(_ items: [StripItem], in place: StripPlace) -> StripLayout {
        // Before the first layout pass, about the width in the sheet.
        StripLayout(widths: items.map(width), width: frames[place]?.width ?? 560)
    }

    private func width(of item: StripItem) -> CGFloat {
        switch item.kind {
        case .item, .iceIcon:
            return Self.cell
        case .controlCenter:
            return Self.cell + Self.divider
        case .clock:
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            return (time as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 12
        }
    }

    // MARK: Dragging

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                var drag = self.drag ?? StripsDrag(item: draggableItem(at: value.startLocation), location: value.location)
                drag.location = value.location
                drag.target = drag.item.flatMap { target(for: $0, at: value.location) }
                hovered = nil
                self.drag = drag
            }
            .onEnded { value in
                defer { drag = nil }
                guard
                    let id = drag?.item, let item = content[id],
                    let target = target(for: id, at: value.location)
                else {
                    return
                }
                commands(item).perform(content.dropping(id, in: target.place, at: target.dropIndex))
            }
    }

    private func draggableItem(at point: CGPoint) -> String? {
        for (place, strip) in frames where strip.contains(point) {
            let items = content.drawnItems(in: place)
            let local = CGPoint(x: point.x - strip.minX, y: point.y - strip.minY)
            guard let index = layout(items, in: place).index(at: local) else {
                return nil
            }
            let item = items[index]
            return item.canChangePlace || content.canRearrange(item.id) ? item.id : nil
        }
        return nil
    }

    /// Where an icon dropped at `point` lands. Nil outside the strips, and in one it can't go to.
    private func target(for id: String, at point: CGPoint) -> StripsDrag.Target? {
        for (place, strip) in frames where strip.contains(point) {
            let others = content.drawnItems(in: place).filter { $0.id != id }
            let layout = layout(others, in: place)
            // The bottom line is the right end, also while the gap has added a line at the top.
            let local = CGPoint(x: point.x - strip.minX, y: point.y - strip.minY - (strip.height - layout.height))
            let index = layout.insertionIndex(at: local, gap: Self.cell)
            return content.landing(of: id, in: place, at: index).map {
                StripsDrag.Target(place: place, index: $0, dropIndex: index)
            }
        }
        return nil
    }

    // MARK: Selecting and keys

    private func commands(_ item: StripItem) -> StripCommands {
        StripCommands(item: item, content: content, actions: actions, inList: false)
    }

    private func selectedItem(in place: StripPlace) -> StripItem? {
        selected.flatMap { content[$0] }.flatMap { $0.place == place ? $0 : nil }
    }

    private func select(_ item: StripItem) {
        selected = item.id
        // The strip takes the focus only once it has a selected icon.
        Task { @MainActor in focused = item.place }
    }

    private func arrowKey(_ press: KeyPress, in place: StripPlace) -> KeyPress.Result {
        let isLeft = press.key == .leftArrow
        switch press.modifiers.intersection([.command, .option, .control, .shift]) {
        case []:
            guard let next = content.neighbour(of: selected, in: place, isLeft ? .back : .forward) else {
                return .ignored
            }
            selected = next
            return .handled
        case [.command, .option]:
            guard let item = selectedItem(in: place) else {
                return .ignored
            }
            commands(item).step(isLeft ? .back : .forward)
            return .handled
        default:
            return .ignored
        }
    }
}

/// Shown looks like the menu bar, Hidden like the Ice Bar, Invisible is a dashed box.
private struct StripBackground: View {
    let place: StripPlace
    let isTarget: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: place == .hidden ? 11 : 8, style: .continuous)
    }

    /// Increase Contrast needs an edge around every strip.
    private var edge: Color {
        contrast == .increased ? .primary : .secondary
    }

    var body: some View {
        Group {
            switch place {
            case .shown:
                shape
                    .fill(Color.blue.opacity(0.18))
                    .strokeBorder(contrast == .increased ? Color.primary : .clear, lineWidth: 1)
            case .hidden:
                shape
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .strokeBorder(edge.opacity(contrast == .increased ? 1 : 0.6), lineWidth: 1)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            case .invisible:
                shape
                    .strokeBorder(edge, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .overlay {
            if isTarget {
                shape
                    .inset(by: -2)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// An icon's name, dark on light and light on dark, as a tooltip that shows at once.
private struct NameBubble: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.callout)
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 6))
            .shadow(radius: 2, y: 1)
    }
}
