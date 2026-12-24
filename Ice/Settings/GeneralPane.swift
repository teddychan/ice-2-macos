//
//  GeneralPane.swift
//  Ice
//

import DragonKit
import SwiftUI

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
            } footer: {
                Text(L("app.general.showInMenuBarHint"))
            }
            // The note is the section's footer: wrapping the section in a modifier hides it from
            // the Form, which then draws the header inside the box.
            DragonSection {
                MenuBarStripsHeader()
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
        case .menuBarStuck: menuBar.switches.refreshMenuBar()
        case .otherCopy, .unknownContents: break
        }
    }

    private var strips: StripsContent {
        let order = menuBar.order
        return model.generalStrips(
            order: StripsOrder(order, hasIceIcon: model.showInMenuBar),
            notice: StripsNotice(state: order.state, isFull: order.isMenuBarFull, profile: model.activeProfileName)
        )
    }

    private var actions: StripsActions {
        StripsActions(
            change: { model.apply($0) },
            press: { press($0, $1) },
            allow: onAllow,
            tryAgain: { menuBar.applyOrder() },
            keepNewOrder: { menuBar.keepNewOrder() },
            useProfileOrder: { menuBar.applyOrder() }
        )
    }

    /// A button of an item in the strips or the list.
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
