//
//  ProfilesPane.swift
//  Ice
//

import DragonKit
import SwiftUI

/// The Profiles pane: the profiles, and which one is on.
struct ProfilesPane: SettingsPane {
    static let paneID = "profiles"

    let id = ProfilesPane.paneID
    let title = "app.profiles.title"
    let systemImage = "square.stack.3d.up"
    let model: SettingsModel
    let menuBar: MenuBarController

    var paneBody: some View { ProfilesPaneView(model: model, menuBar: menuBar) }
}

private struct ProfilesPaneView: View {
    /// The sheet over the pane. Delete Profile… replaces the profile sheet, and Cancel there brings
    /// it back as it was.
    private enum Sheet: Identifiable {
        case profile(ProfileDraft)
        case delete(ProfileDeletion, from: ProfileDraft)

        var id: String {
            switch self {
            case let .profile(draft): "profile.\(draft.id)"
            case let .delete(_, draft): "delete.\(draft.id)"
            }
        }
    }

    let model: SettingsModel
    let menuBar: MenuBarController
    @State private var sheet: Sheet?

    var body: some View {
        let state = ProfilesPaneState(
            book: model.book,
            isIceIconShown: model.showInMenuBar,
            groups: model.currentGroups()
        ) { model.listedItems(in: $0) }
        DragonForm {
            profilesSection(state)
        }
        // On the form, not a button: the form builds rows only as they scroll in.
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .profile(draft):
                ProfileSheet(model: model, menuBar: menuBar, draft: draft, onDelete: askToDelete)
            case let .delete(deletion, draft):
                DeleteProfileSheet(model: model, profile: draft.id, deletion: deletion) {
                    self.sheet = .profile(draft)
                }
            }
        }
    }

    private func profilesSection(_ state: ProfilesPaneState) -> some View {
        DragonSection {
            Text(L("app.profiles.title"))
        } content: {
            ForEach(state.rows) { row in
                ProfileRow(row: row) {
                    model.choose(row.id)
                } onEdit: {
                    sheet = model.profileDraft(editing: row.id).map(Sheet.profile)
                }
            }
            newProfileButton(state)
        } footer: {
            if let footer = state.footer {
                Text(footer)
            }
        }
    }

    private func newProfileButton(_ state: ProfilesPaneState) -> some View {
        Button {
            sheet = .profile(model.newProfileDraft())
        } label: {
            Label(L("app.profiles.new"), systemImage: "plus")
        }
        .buttonStyle(.borderless)
        .disabled(!state.canAddProfile)
    }

    private func askToDelete(_ draft: ProfileDraft) {
        if let deletion = model.deletion(of: draft.id) {
            sheet = .delete(deletion, from: draft)
        }
    }
}

/// A profile, with "Use this" or "On now", then "Edit…". A name too long for them is cut.
struct ProfileRow: View {
    let row: ProfilesPaneState.Row
    let onUse: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .lineLimit(1)
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let spokenUse = row.spokenUse {
                Button(L("app.profiles.useThis"), action: onUse)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: spokenUse))
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .accessibilityHidden(true)
                    Text(L("app.profiles.onNow"))
                }
                .font(.callout.weight(.semibold))
                .fixedSize()
            }
            Button(L("app.profiles.edit"), action: onEdit)
                .fixedSize()
                .accessibilityLabel(Text(verbatim: row.spokenEdit))
        }
    }
}
