//
//  GeneralPane.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI
import UniformTypeIdentifiers

/// The General pane: Startup, Language, the Ice icon, then the menu bar items.
struct GeneralPane: SettingsPane {
    static let paneID = "general"

    let id = GeneralPane.paneID
    let title = "app.nav.general"
    let systemImage = "gearshape"
    let model: SettingsModel
    let menuBar: MenuBarController
    /// Opens the Profiles pane.
    var onShowProfiles: () -> Void = {}
    /// Allow…: opens the sheet about the folders.
    var onAllow: () -> Void = {}

    var paneBody: some View {
        GeneralPaneView(model: model, menuBar: menuBar, onShowProfiles: onShowProfiles, onAllow: onAllow)
    }
}

/// What General says above the item rows while a profile other than Normal is on.
struct ProfileNotice: Equatable {
    let title: String
    let detail: String

    /// Nil while Normal is on.
    @MainActor
    init?(for book: ProfileBook) {
        guard book.active != Profile.normalID, let profile = book.profile(book.active) else {
            return nil
        }
        title = String(format: L("app.profiles.notice.title"), profile.name)
        detail = String(format: L("app.profiles.notice.detail"), profile.name)
    }
}

private struct GeneralPaneView: View {
    @Bindable var model: SettingsModel
    let menuBar: MenuBarController
    let onShowProfiles: () -> Void
    let onAllow: () -> Void
    @State private var isAddingApp = false
    @State private var iconFailed = false

    var body: some View {
        DragonForm {
            DragonSection {
                Text(L("app.general.startup"))
            } content: {
                Toggle(L("app.general.launchAtLogin"), isOn: $model.launchAtLogin)
            } footer: {
                EmptyView()
            }
            // DragonKit's picker, called bare: Ice ships every language the kit does, and
            // CONFORMANCE §R13 requires the offered set to equal the shipped set.
            DragonSection {
                Text(L("app.general.language"))
            } content: {
                LanguagePicker(onChange: { model.languageChanged(to: $0) })
            } footer: {
                EmptyView()
            }
            DragonSection {
                Text(L("app.general.menuBar"))
            } content: {
                Toggle(L("app.general.showInMenuBar"), isOn: $model.showInMenuBar)
                HStack {
                    Text(L("app.general.menuBarIcon"))
                    Spacer()
                    MenuBarIconPicker(
                        icon: model.menuBarIcon,
                        onSelect: { model.menuBarIcon = $0 },
                        onChooseImage: chooseMenuBarImage,
                        onReset: { model.menuBarIcon = .dot }
                    )
                    .fixedSize()
                }
            } footer: {
                Text(L("app.general.showInMenuBarHint"))
            }
            // The note is the section's footer: wrapping the section in a modifier hides it from
            // the Form, which then draws the header inside the box.
            DragonSection {
                Text(L("app.general.items"))
            } content: {
                if let message = menuBar.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                ForEach(hidingNotices, id: \.self) { notice in
                    HidingNoticeRow(notice: notice) { act(on: notice) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(L("app.general.items.defaultVisibility"))
                        Spacer()
                        Picker(L("app.general.items.defaultVisibility"), selection: $model.hideNewItems) {
                            Text(L("app.general.items.show")).tag(false)
                            Text(L("app.general.items.hide")).tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    Text(L("app.general.items.defaultVisibilityHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let notice = ProfileNotice(for: model.book) {
                    ProfileNoticeRow(notice: notice, onShowProfiles: onShowProfiles)
                }
                if model.listedItems.isEmpty {
                    Text(L("app.general.items.empty"))
                        .foregroundStyle(.secondary)
                }
                MenuBarStripsView(content: strips, actions: actions)
                Button {
                    isAddingApp = true
                } label: {
                    Label(L("app.general.items.addApp"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } footer: {
                Text(L("app.general.items.note"))
            }
        }
        // On the form, not the Add App button: the form builds rows only as they scroll in.
        .sheet(isPresented: $isAddingApp) {
            AddAppSheet(model: model)
        }
        .alert(L("app.general.menuBarIcon.failedTitle"), isPresented: $iconFailed) {
            Button(L("DragonKit.ok")) {}
        } message: {
            Text(L("app.general.menuBarIcon.failed"))
        }
        #if DEBUG
        // A debug route (DebugLaunchRoute) asks for the sheet, as a click on Add App does.
        .onAppear(perform: takeDebugAddAppRequest)
        .onChange(of: DebugAddAppRequests.shared.opensAddApp) { takeDebugAddAppRequest() }
        #endif
    }

    private var hidingNotices: [HidingNotice] {
        let switches = menuBar.switches
        return HidingNotice.all(
            access: switches.access,
            recordNeedsAnswer: switches.recordNeedsAnswer,
            otherCopyRunning: switches.otherCopyRunning,
            menuBarIsStuck: switches.menuBarIsStuck
        )
    }

    private func act(on notice: HidingNotice) {
        switch notice {
        case .notChosen, .accessLost: onAllow()
        case .recordLost: menuBar.turnOnUnknown()
        case .menuBarStuck: menuBar.refreshMenuBar()
        case .otherCopy, .unknownContents: break
        }
    }

    private var strips: StripsContent {
        let order = menuBar.order
        return model.generalStrips(
            order: StripsOrder(order, hasIceIcon: model.showInMenuBar),
            notice: StripsNotice(state: order.state, isFull: order.isMenuBarFull, differs: order.differs)
        )
    }

    private var actions: StripsActions {
        StripsActions(
            change: { model.apply($0) },
            press: { press($0, $1) },
            allow: onAllow,
            tryAgain: { menuBar.applyOrder() }
        )
    }

    /// A button of an item in the strips.
    private func press(_ button: String, _ id: String) {
        guard let button = ItemButton(rawValue: button), let item = model.listedItems.first(where: { $0.id == id }) else {
            return
        }
        switch button {
        case .locate: locate(item)
        case .remove: model.removeAddedApp(item)
        case .hideAgain: menuBar.hideAgain(item)
        case .turnOn: menuBar.turnOn(item)
        }
    }

    /// Locate…: points the row at the app where it is now.
    private func locate(_ item: MenuBarItem) {
        guard let url = AddAppPanel.pick(), let claim = model.beginLocate(item) else {
            return
        }
        Task {
            // Applied only if no later Locate… or Remove changed the row meanwhile; the model
            // also refuses an app that can't be added before it changes anything.
            guard let app = await model.resolve(url) else {
                return
            }
            model.finishLocate(claim, with: app)
        }
    }

    private func chooseMenuBarImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.title = L("app.general.menuBarIcon.choose")
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Task {
            let icon = await Task.detached(priority: .userInitiated) {
                MenuBarIcon.custom(from: url)
            }.value
            if let icon {
                model.menuBarIcon = icon
            } else {
                iconFailed = true
            }
        }
    }

    #if DEBUG
    private func takeDebugAddAppRequest() {
        let requests = DebugAddAppRequests.shared
        if requests.opensAddApp {
            requests.opensAddApp = false
            isAddingApp = true
        }
    }
    #endif
}

private struct MenuBarIconPicker: NSViewRepresentable {
    let icon: MenuBarIcon
    let onSelect: (MenuBarIcon) -> Void
    let onChooseImage: () -> Void
    let onReset: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            icon: icon,
            onSelect: onSelect,
            onChooseImage: onChooseImage,
            onReset: onReset
        )
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = IconPopUpButton(frame: .zero, pullsDown: true)
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        context.coordinator.configure(button)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.icon = icon
        context.coordinator.onSelect = onSelect
        context.coordinator.onChooseImage = onChooseImage
        context.coordinator.onReset = onReset
        context.coordinator.configure(button)
    }

    @MainActor
    final class Coordinator: NSObject {
        private static let chooseTag = 10_000
        private static let resetTag = 10_001

        var icon: MenuBarIcon
        var onSelect: (MenuBarIcon) -> Void
        var onChooseImage: () -> Void
        var onReset: () -> Void
        private var cachedIcon: MenuBarIcon?
        private var cachedImage: NSImage?

        init(
            icon: MenuBarIcon,
            onSelect: @escaping (MenuBarIcon) -> Void,
            onChooseImage: @escaping () -> Void,
            onReset: @escaping () -> Void
        ) {
            self.icon = icon
            self.onSelect = onSelect
            self.onChooseImage = onChooseImage
            self.onReset = onReset
        }

        func configure(_ button: NSPopUpButton) {
            if cachedIcon != icon {
                cachedIcon = icon
                cachedImage = icon.image(displayName: nil)
            }
            button.title = L(icon.titleKey)
            button.image = cachedImage
            button.setAccessibilityLabel(L("app.general.menuBarIcon"))
            button.setAccessibilityValue(L(icon.titleKey))
            button.target = self
            button.action = #selector(pick(_:))

            let menu = NSMenu()
            let current = NSMenuItem(title: L(icon.titleKey), action: nil, keyEquivalent: "")
            current.image = cachedImage
            current.keepImageVisible()
            menu.addItem(current)
            menu.addItem(.separator())
            for (index, preset) in MenuBarIcon.presets.enumerated() {
                let item = NSMenuItem(title: L(preset.titleKey), action: nil, keyEquivalent: "")
                item.tag = index
                item.image = preset.image(displayName: nil)
                item.keepImageVisible()
                item.state = preset == icon ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let choose = NSMenuItem(title: L("app.general.menuBarIcon.choose"), action: nil, keyEquivalent: "")
            choose.tag = Self.chooseTag
            choose.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
            choose.keepImageVisible()
            choose.state = icon.isCustom ? .on : .off
            menu.addItem(choose)
            if icon != .dot {
                let reset = NSMenuItem(title: L("app.general.menuBarIcon.reset"), action: nil, keyEquivalent: "")
                reset.tag = Self.resetTag
                reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
                reset.keepImageVisible()
                menu.addItem(reset)
            }
            button.menu = menu
        }

        @objc func pick(_ sender: NSPopUpButton) {
            defer { configure(sender) }
            guard let tag = sender.selectedItem?.tag else {
                return
            }
            if MenuBarIcon.presets.indices.contains(tag) {
                onSelect(MenuBarIcon.presets[tag])
            } else if tag == Self.chooseTag {
                onChooseImage()
            } else if tag == Self.resetTag {
                onReset()
            }
        }
    }
}

@MainActor
private final class IconPopUpButton: NSPopUpButton {
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width = max(size.width, 190)
        return size
    }
}

private struct ProfileNoticeRow: View {
    let notice: ProfileNotice
    let onShowProfiles: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .fontWeight(.semibold)
                Text(notice.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("app.profiles.notice.show"), action: onShowProfiles)
        }
        .listRowBackground(Color.accentColor.opacity(0.12))
    }
}

/// An item's icon at a fixed size: the app icon, or a template symbol for a system item.
struct ItemIcon: View {
    let item: MenuBarItem
    let size: CGFloat

    var body: some View {
        let image = ItemAppearance.icon(for: item)
        Image(nsImage: image)
            .resizable()
            .renderingMode(image.isTemplate ? .template : .original)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
