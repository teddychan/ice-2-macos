//
//  IceBarPanel.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI

/// The Ice Bar: a glass panel under the Ice icon that holds the hidden items.
///
/// Non-activating, so opening it leaves the frontmost app frontmost. It can become key only so
/// that Escape closes it.
@MainActor
final class IceBarPanel: NSPanel {
    private let model: SettingsModel
    private let hostingView: NSHostingView<IceBarView>
    private var monitors = [Any]()
    private var anchor: (x: CGFloat, screen: NSScreen)?
    private var closingClick = IceBarClickClose()
    private let missionControl: MissionControlWatch

    /// Return true when the local monitor should consume this key.
    static func handleKeyDown(_ keyCode: UInt16, close: () -> Void) -> Bool {
        guard keyCode == 53 else { return false } // Escape
        close()
        return true
    }

    init(
        model: SettingsModel,
        missionControl: MissionControlWatch? = nil,
        onPress: @escaping (MenuBarItem) -> Void
    ) {
        self.model = model
        self.missionControl = missionControl ?? MissionControlWatch()
        var close: () -> Void = {}
        self.hostingView = NSHostingView(rootView: IceBarView(
            model: model,
            onPress: { item in
                close()
                onPress(item)
            }
        ))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        close = { [weak self] in self?.hide() }
        hostingView.rootView.onDrop = { [weak self] in self?.layOut() }
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        // Stationary, not transient: when macOS shows the desktop it moves an open transient window
        // off screen, and keeps it there when it is closed and opened again. A stationary one also
        // stays over Mission Control and App Exposé, so ``MissionControlWatch`` closes it there.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let glass = NSGlassEffectView()
        glass.cornerRadius = 14
        glass.contentView = hostingView
        contentView = glass
        applyName()
    }

    /// Names the panel for VoiceOver and screen tools, in the current language. A borderless
    /// window draws no title, but its title is what they read (AXTitle).
    private func applyName() {
        title = L("app.iceBar.title")
        setAccessibilityLabel(title)
    }

    override var canBecomeKey: Bool { true }

    /// Opens the Ice Bar under the Ice icon at `anchorX`, or closes it when it is open.
    func toggle(anchorX: CGFloat) {
        if isVisible {
            hide()
            return
        }
        guard closingClick.iconClickOpens(onLeftRelease: NSApp.currentEvent?.type == .leftMouseUp) else {
            removeMonitors()
            return
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else {
            return
        }
        anchor = (anchorX, screen)
        applyName()
        layOut()
        makeKeyAndOrderFront(nil)
        installMonitors()
        missionControl.start(isOpen: { [weak self] in self?.isVisible ?? false }, close: { [weak self] in self?.hide() })
    }

    func hide() {
        closingClick.forget()
        missionControl.stop()
        removeMonitors()
        orderOut(nil)
    }

    /// Sizes the panel to its content and places it under the icon.
    private func layOut() {
        guard let anchor else {
            return
        }
        let size = hostingView.fittingSize
        setContentSize(size)
        setFrameOrigin(IceBarPlacement.origin(
            anchorX: anchor.x,
            size: size,
            screen: anchor.screen.frame,
            visibleFrame: anchor.screen.visibleFrame
        ))
    }

    /// Closes on a click anywhere else or on Escape. A click on the Ice icon toggles instead.
    private func installMonitors() {
        removeMonitors()
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            self?.hideFromClick(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self else {
                return event
            }
            if event.type == .keyDown {
                return Self.handleKeyDown(event.keyCode, close: self.hide) ? nil : event
            }
            // A click in another of Ice's windows, such as Settings. Not the Ice icon's own
            // window: its click toggles the Ice Bar, which would reopen it right away.
            if let window = event.window, window !== self, !Self.isIceIcon(window) {
                hideFromClick(event)
            }
            return event
        }) {
            monitors.append(monitor)
        }
    }

    /// Closes on a press outside the bar. A left press is remembered until the next press, so its
    /// release on the Ice icon doesn't reopen the bar.
    private func hideFromClick(_ press: NSEvent) {
        hide()
        closingClick.closed(byLeftPress: press.type == .leftMouseDown)
        guard press.type == .leftMouseDown else {
            return
        }
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // The closing press itself may still reach the new monitors.
        let pressedAt = press.timestamp
        let isLater = { (event: NSEvent) in event.timestamp > pressedAt }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: presses, handler: { [weak self] event in
            if isLater(event) {
                self?.pressAfterClosing(.global)
            }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: presses, handler: { [weak self] event in
            if isLater(event) {
                // With no window it isn't in another of Ice's windows, so it can't be a new press.
                self?.pressAfterClosing(.local(onIceIcon: event.window.map(Self.isIceIcon) ?? true))
            }
            return event
        }) {
            monitors.append(monitor)
        }
    }

    private func pressAfterClosing(_ press: IceBarClickClose.Press) {
        closingClick.pressed(press)
        if !closingClick.closingPressHeld {
            removeMonitors()
        }
    }

    /// Whether `window` is the Ice icon's own window in the menu bar.
    private static func isIceIcon(_ window: NSWindow) -> Bool {
        window.className.contains("StatusBar")
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}

/// The items the Ice Bar shows and the profile they are for, as they are when it is drawn. A drop
/// is for these, even when another profile was turned on, or the items changed, just before it
/// landed.
@MainActor
struct IceBarRows {
    let profile: Profile.ID
    let items: [MenuBarItem]
    private let model: SettingsModel

    init(of model: SettingsModel) {
        profile = model.book.active
        items = model.hiddenItems
        self.model = model
    }

    /// Drops the item with this id onto `target`, whose place it takes. False when the Ice Bar
    /// didn't show it.
    func drop(_ id: String, onto target: MenuBarItem) -> Bool {
        let ids = items.map(\.id)
        guard ids.contains(id) else {
            return false
        }
        if let move = ProfileMove(dropping: id, onto: target.id, rows: ids, profile: profile) {
            model.moveInIceBar(move)
        }
        return true
    }
}

/// The Ice Bar's content: the hidden items in order. Click one to open its menu, drag one onto
/// another to reorder.
struct IceBarView: View {
    let model: SettingsModel
    let onPress: (MenuBarItem) -> Void
    var onDrop: () -> Void = {}

    var body: some View {
        let shown = IceBarRows(of: model)
        HStack(alignment: .top, spacing: 2) {
            if shown.items.isEmpty {
                Text(L("app.iceBar.empty"))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
            }
            ForEach(shown.items) { item in
                Button {
                    onPress(item)
                } label: {
                    VStack(spacing: 2) {
                        ItemIcon(item: item, size: 20)
                            .frame(width: 32, height: 28)
                        // macOS ignores a reveal for an app it keys by name, so the click that
                        // does nothing is explained here.
                        if model.isKeyedByName(item) {
                            Text(L("app.iceBar.keyedByName"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(width: 150)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, 4)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ItemAppearance.name(for: item))
                .accessibilityLabel(ItemAppearance.name(for: item))
                // The label replaces the caption under the icon, so it is read as the hint.
                .accessibilityHint(model.isKeyedByName(item) ? L("app.iceBar.keyedByName") : "")
                .draggable(item.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first, shown.drop(id, onto: item) else {
                        return false
                    }
                    onDrop()
                    return true
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .dragonLocalized()
    }
}
