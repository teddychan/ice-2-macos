//
//  AddAppSheet.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI
import UniformTypeIdentifiers

/// "Add App…" in Menu Bar Items: pick a running app, or any app in Finder, to hide whenever it
/// opens (see ``AddedApp``).
struct AddAppSheet: View {
    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [AddAppCandidate] = []
    @State private var selection: String?
    /// Hide first: Invisible is the second choice.
    static let defaultVisibility = ItemVisibility.hide
    @State private var visibility = Self.defaultVisibility
    @State private var message: String?
    /// The one pending Add: a later pick or Cancel drops it.
    @State private var request = AddAppRequest()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("app.addApp.title"))
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("app.addApp.runningApps"))
                    .foregroundStyle(.secondary)
                List(selection: $selection) {
                    ForEach(candidates) { candidate in
                        CandidateRow(candidate: candidate)
                            .tag(candidate.id)
                            .selectionDisabled(candidate.isIce)
                    }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                .frame(height: 240)
            }
            Text(L("app.addApp.hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Picker(L("app.addApp.title"), selection: $visibility) {
                    Text(L("app.general.items.hide")).tag(ItemVisibility.hide)
                    Text(L("app.general.items.invisible")).tag(ItemVisibility.invisible)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text(L("app.addApp.allIcons"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(L("app.addApp.choose")) { choose() }
                Spacer()
                Button(L("DragonKit.cancel")) {
                    request.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L("app.addApp.add")) { addSelection() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedCandidate == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task { candidates = await model.addAppCandidates() }
        #if DEBUG
        // A debug route (DebugLaunchRoute) picks an app, as Choose from Applications does.
        .task(id: DebugAddAppRequests.shared.pick) {
            let requests = DebugAddAppRequests.shared
            guard let pick = requests.pick else {
                return
            }
            requests.pick = nil
            visibility = pick.visibility
            choose(pick.url, as: pick.visibility) { requests.end(pick) }
        }
        #endif
        .onDisappear { request.cancel() }
        .dragonLocalized()
    }

    private var selectedCandidate: AddAppCandidate? {
        candidates.first { $0.id == selection && !$0.isIce }
    }

    /// Add: the visibility is the one chosen now, whenever resolving finishes.
    private func addSelection() {
        guard let candidate = selectedCandidate else {
            return
        }
        let app = candidate.app
        let chosen = visibility
        request.start(
            resolve: { [model] in
                await model.resolve(URL(fileURLWithPath: app.path))
                    ?? ResolvedApp(bundle: app.bundle, name: app.name, path: app.path, helpers: [])
            },
            commit: { add($0, as: chosen) }
        )
    }

    /// Finder, from /Applications, with hidden folders shown so an app in a Library folder can
    /// be picked.
    private func choose() {
        let chosen = visibility
        guard let url = AddAppPanel.pick() else {
            return
        }
        choose(url, as: chosen)
    }

    /// Adds the app picked in Finder. `onEnd` runs once the Add ended (see ``AddAppRequest``).
    private func choose(_ url: URL, as chosen: ItemVisibility, onEnd: (@MainActor () -> Void)? = nil) {
        request.start(resolve: { [model] in await model.resolve(url) }, commit: { add($0, as: chosen) }, onEnd: onEnd)
    }

    /// Adds an eligible app and closes the sheet, or says why the app can't be added.
    private func add(_ app: ResolvedApp, as visibility: ItemVisibility) {
        if let refusal = Self.refusal(for: app.bundle) {
            message = refusal
            return
        }
        model.add(app, as: visibility)
        dismiss()
    }

    static func refusal(for bundle: String) -> String? {
        switch AddedAppEligibility(bundle: bundle) {
        case .eligible: nil
        case .ice: L("app.addApp.iceCantHideItself")
        case .apple: L("app.addApp.appleApp")
        }
    }
}

/// One running app: its icon and name, the app it is a helper of, and why Ice can't be picked.
private struct CandidateRow: View {
    let candidate: AddAppCandidate

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: candidate.app.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.app.name)
                if candidate.isIce {
                    Text(L("app.addApp.iceCantHideItself"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let parent = candidate.parentName {
                    Text(parent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(candidate.isIce ? 0.6 : 1)
    }
}

/// The Finder panel for picking an app, also for Locate….
@MainActor
enum AddAppPanel {
    static func pick() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
