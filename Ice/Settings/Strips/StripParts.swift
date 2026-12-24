//
//  StripParts.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI

/// An icon as the strips, the line under them and the list draw it.
struct StripIcon: View {
    let item: StripItem
    let size: CGFloat

    var body: some View {
        icon
            .frame(width: size, height: size)
            .opacity(item.isFaded ? 0.4 : item.place == .invisible ? 0.6 : 1)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var icon: some View {
        switch item.kind {
        case let .item(menuBarItem):
            ItemIcon(item: menuBarItem, size: size)
        case .iceIcon:
            // The dot it is in the menu bar.
            Image("DotFill")
                .renderingMode(.template)
        case .controlCenter:
            Image(systemName: "switch.2")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(size * 0.12)
        case .clock:
            Image(systemName: "clock")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(size * 0.08)
        }
    }
}

/// The orange mark on an icon macOS didn't move.
struct StripMarkBadge: View {
    var body: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.black, .orange)
            .font(.system(size: 12))
            .accessibilityHidden(true)
    }
}

/// An item's icon, its name with notes, and its buttons on one line. Where the words are long, as
/// in Russian, the buttons go under the notes instead of squeezing them.
struct StripRowLayout<Icon: View, Words: View, Controls: View>: View {
    /// The room the name and the notes need next to the buttons.
    let textWidth: CGFloat
    @ViewBuilder let icon: Icon
    @ViewBuilder let text: Words
    @ViewBuilder let controls: Controls

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                icon
                words.frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
                controls
            }
            HStack(alignment: .top, spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 8) {
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        controls
                    }
                }
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) { text }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Show, Hide and Invisible for one item.
struct StripChoicePicker: View {
    let item: StripItem
    let choose: (StripPlace) -> Void

    var body: some View {
        Picker(item.displayName, selection: Binding(get: { item.place }, set: choose)) {
            ForEach(StripPlace.allCases, id: \.self) { place in
                Text(place.choiceTitle).tag(place)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// Everything the context menu, the VoiceOver actions and the keys can do with one item. The
/// strips and the list differ only in what the moves are called.
@MainActor
struct StripCommands {
    let item: StripItem
    let content: StripsContent
    let actions: StripsActions
    let inList: Bool

    var backTitle: String { L(inList ? "app.profiles.moveUp" : "app.strips.moveLeft") }
    var forwardTitle: String { L(inList ? "app.profiles.moveDown" : "app.strips.moveRight") }

    var canTryAgain: Bool { item.mark != nil && actions.tryAgain != nil }

    func canStep(_ step: StripsContent.Step) -> Bool {
        content.stepping(item.id, step) != nil
    }

    func step(_ step: StripsContent.Step) {
        perform(content.stepping(item.id, step))
    }

    func choose(_ place: StripPlace) {
        perform(content.choosing(place, for: item.id))
    }

    /// Applies a change and tells VoiceOver where the item is then.
    func perform(_ change: StripsChange?) {
        guard let change else {
            return
        }
        actions.change(change)
        if let text = content.applying(change).announcement(for: change.item) {
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// The Delete key. Nil when the item has no such button.
    var remove: (() -> Void)? {
        guard let button = item.buttons.first(where: \.isRemove) else {
            return nil
        }
        return { actions.press(button.id, item.id) }
    }

    /// The context menu. An item macOS keeps in its place has none.
    @ViewBuilder var menu: some View {
        if !item.isFixed {
            // The keys are those the strip and the row take themselves; here they are only shown.
            Button(backTitle) { step(.back) }
                .keyboardShortcut(inList ? .upArrow : .leftArrow, modifiers: [.option, .command])
                .disabled(!canStep(.back))
            Button(forwardTitle) { step(.forward) }
                .keyboardShortcut(inList ? .downArrow : .rightArrow, modifiers: [.option, .command])
                .disabled(!canStep(.forward))
            if item.canChangePlace {
                Divider()
                ForEach(StripPlace.allCases, id: \.self) { place in
                    Toggle(place.choiceTitle, isOn: Binding(get: { item.place == place }, set: { _ in choose(place) }))
                }
            }
            if canTryAgain || !item.buttons.isEmpty {
                Divider()
                buttons
            }
        }
    }

    /// The same for VoiceOver, without what isn't possible now.
    @ViewBuilder var accessibilityActions: some View {
        if canStep(.back) {
            Button(backTitle) { step(.back) }
        }
        if canStep(.forward) {
            Button(forwardTitle) { step(.forward) }
        }
        if item.canChangePlace {
            ForEach(StripPlace.allCases.filter { $0 != item.place }, id: \.self) { place in
                Button(place.choiceTitle) { choose(place) }
            }
        }
        buttons
    }

    /// Try Again and the item's own buttons.
    @ViewBuilder var buttons: some View {
        if canTryAgain, let tryAgain = actions.tryAgain {
            Button(L("app.order.tryAgain"), action: tryAgain)
                .fixedSize()
        }
        ForEach(item.buttons) { button in
            Button(button.title) { actions.press(button.id, item.id) }
                .fixedSize()
                .help(button.help ?? "")
        }
    }
}

/// The row above the strips or the list that says why the order isn't, or can't be, what was
/// chosen.
struct StripsNoticeRow: View {
    let notice: StripsNotice
    let actions: StripsActions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(notice == .menuBarFull ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(detail == nil ? .regular : .semibold)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            buttons
        }
        .listRowBackground(notice == .orderNotAllowed ? Color.accentColor.opacity(0.12) : nil)
    }

    @ViewBuilder private var buttons: some View {
        switch notice {
        case .orderNotAllowed:
            if let allow = actions.allow {
                Button(L("app.order.allow"), action: allow)
            }
        case let .movedElsewhere(profile):
            // Side by side where they fit; a long profile name puts one above the other.
            ViewThatFits(in: .horizontal) {
                HStack { choices(profile) }
                VStack(alignment: .trailing) { choices(profile) }
            }
        case .menuBarFull, .iceIconOff:
            EmptyView()
        }
    }

    @ViewBuilder private func choices(_ profile: String) -> some View {
        Button(L("app.order.moved.keep"), action: actions.keepNewOrder)
        Button(String(format: L("app.order.moved.use"), profile), action: actions.useProfileOrder)
    }

    private var symbol: String {
        switch notice {
        case .orderNotAllowed: "menubar.rectangle"
        case .movedElsewhere, .iceIconOff: "info.circle"
        case .menuBarFull: "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch notice {
        case .orderNotAllowed: L("app.order.offer.title")
        case .movedElsewhere: L("app.order.moved.title")
        case .menuBarFull: L("app.order.full.title")
        case .iceIconOff: L("app.order.iceIconOff")
        }
    }

    private var detail: String? {
        switch notice {
        case .orderNotAllowed: L("app.order.offer.detail")
        case .movedElsewhere: L("app.order.moved.detail")
        case .menuBarFull: L("app.order.full.detail")
        case .iceIconOff: nil
        }
    }
}
