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

    var paneBody: some View {
        GeneralPaneView(model: model, menuBar: menuBar, onShowProfiles: onShowProfiles)
    }
}

/// The item rows General shows and the profile they are for, as they are when the rows are drawn.
/// A click or a drag is for these, even when another profile was turned on, or the list changed,
/// just before it landed.
@MainActor
struct GeneralRows {
    let profile: Profile.ID
    let items: [MenuBarItem]
    private let model: SettingsModel

    init(of model: SettingsModel) {
        profile = model.book.active
        items = model.listedItems
        self.model = model
    }

    var ids: [String] { items.map(\.id) }

    func choose(_ visibility: ItemVisibility, for item: MenuBarItem) {
        model.setVisibility(visibility, for: item, in: profile)
    }

    /// Applies a drag, as `onMove` reports it.
    func drag(from source: IndexSet, to destination: Int) {
        if let move = ProfileMove(dragging: source, to: destination, rows: ids, profile: profile) {
            model.move(move)
        }
    }

    /// Applies a move and returns the ids of the profile's rows as they are then.
    func move(_ move: ProfileMove) -> [String] {
        model.move(move)
        return model.listedItems(in: move.profile).map(\.id)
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
    @State private var isAddingApp = false

    var body: some View {
        let rows = GeneralRows(of: model)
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
                if let notice = ProfileNotice(for: model.book) {
                    ProfileNoticeRow(notice: notice, onShowProfiles: onShowProfiles)
                }
                if rows.items.isEmpty {
                    Text(L("app.general.items.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(rows.items) { item in
                    ItemRow(item: item, rows: rows, model: model, menuBar: menuBar)
                }
                .onMove { rows.drag(from: $0, to: $1) }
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

private struct ProfileNoticeRow: View {
    let notice: ProfileNotice
    let onShowProfiles: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.3.layers.3d")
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

private struct ItemRow: View {
    let item: MenuBarItem
    let rows: GeneralRows
    let model: SettingsModel
    let menuBar: MenuBarController

    var body: some View {
        let status = model.addedAppStatus(item)
        ItemRowContent(
            item: item,
            profile: rows.profile,
            rows: rows.ids,
            visibility: Binding(
                get: { model.visibility(of: item) },
                set: { rows.choose($0, for: item) }
            ),
            captions: [
                model.isHiddenByMacOS(item) ? L("app.general.items.hiddenByMacOS") : nil,
                status.map { L(Self.statusKey($0)) },
            ].compactMap { $0 },
            // The Delete key removes a selected added row.
            onRemove: model.isAdded(item) ? { model.removeAddedApp(item) } : nil,
            onMove: rows.move
        ) {
            if model.isAdded(item) {
                if status == .notFound {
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
        }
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
