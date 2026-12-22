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
    let profiles: ProfileController

    var paneBody: some View {
        GeneralPaneView(model: model, menuBar: menuBar, profiles: profiles)
    }
}

private struct GeneralPaneView: View {
    @Bindable var model: SettingsModel
    let menuBar: MenuBarController
    @State private var isAddingApp = false
    let profiles: ProfileController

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
            DragonSection {
                Text(L("app.general.profiles"))
            } content: {
                Picker(L("app.general.profiles"), selection: Binding(
                    get: { model.manualProfileID },
                    set: { id in
                        if let id, let profile = model.profiles.first(where: { $0.id == id }) {
                            model.applyManually(profile)
                        } else {
                            model.clearManualProfile()
                            profiles.resolveNow()
                        }
                    }
                )) {
                    Text(L("app.general.profiles.automatic")).tag(UUID?.none)
                    ForEach(model.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
            } footer: {
                if let active = model.activeProfile {
                    Text(String(format: L("app.general.profiles.activeHint"), active.name))
                } else {
                    Text(L("app.general.profiles.hint"))
                }
            }
            // The note is the section's footer: wrapping the section in a modifier hides it from
            // the Form, which then draws the header inside the box.
            DragonSection {
                Text(L("app.general.items"))
            } content: {
                if let message = menuBar.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else if menuBar.isPausedForCamera {
                    Label(L("app.menuBar.pausedForCamera"), systemImage: "video")
                        .foregroundStyle(.secondary)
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
                if model.offersPauseForAppsMacOSHides {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(L("app.general.items.pauseForAppsMacOSHides"), isOn: $model.pausesHidingForAppsMacOSHides)
                        Text(L("app.general.items.pauseForAppsMacOSHidesHint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !model.pausedFor.isEmpty {
                    Label(L("app.general.items.pausedForAppsMacOSHides"), systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                }
                if model.listedItems.isEmpty {
                    Text(L("app.general.items.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.listedItems) { item in
                    ItemRow(item: item, model: model, menuBar: menuBar)
                }
                .onMove { model.moveListed(fromOffsets: $0, toOffset: $1) }
                Button {
                    isAddingApp = true
                } label: {
                    Label(L("app.general.items.addApp"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("app.general.items.note"))
                    if model.controlCenterIconsHiddenByMacOS {
                        Text(L("app.general.items.controlCenterHiddenByMacOS"))
                    }
                }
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

private struct ItemRow: View {
    let item: MenuBarItem
    let model: SettingsModel
    let menuBar: MenuBarController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            ItemIcon(item: item, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(ItemAppearance.name(for: item))
                if model.isHiddenByMacOS(item) {
                    Text(L("app.general.items.hiddenByMacOS"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let status = model.addedAppStatus(item) {
                    Text(L(Self.statusKey(status)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isAdded(item) {
                if model.addedAppStatus(item) == .notFound {
                    Button(L("app.general.items.locate")) { locate() }
                }
                Button(L("app.general.items.remove")) { model.removeAddedApp(item) }
            }
            // Learning can be wrong; forgetting one app resumes hiding without turning the
            // whole pause off.
            if model.isAppMacOSHides(item) || model.isPausingHiding(item) {
                Button(L("app.general.items.forget")) {
                    // An added app's row forgets the helper Ice learned, not just the app.
                    model.forgetTargets(for: item).forEach(menuBar.forget)
                }
                .help(L("app.general.items.forgetHelp"))
            }
            VisibilityPicker(visibility: Binding(
                get: { model.visibility(of: item) },
                set: { model.setVisibility($0, for: item) }
            ))
        }
        .contextMenu {
            if model.isAdded(item) {
                Button(L("app.general.items.remove")) { model.removeAddedApp(item) }
            }
        }
        // The Delete key removes a selected added row.
        .focusable(model.isAdded(item))
        .onDeleteCommand { model.removeAddedApp(item) }
    }

    private static func statusKey(_ status: SettingsModel.AddedAppStatus) -> String {
        switch status {
        case .notFound: "app.general.items.notFound"
        case .notRunning: "app.general.items.notRunning"
        case .iconNotFound: "app.general.items.iconNotFound"
        }
    }

    /// Locate…: points the row at the app where it is now.
    private func locate() {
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
