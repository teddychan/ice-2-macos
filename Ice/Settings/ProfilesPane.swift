//
//  ProfilesPane.swift
//  Ice
//

import DragonKit
import SwiftUI

/// The Profiles pane: which profile is on, and the profiles.
struct ProfilesPane: SettingsPane {
    static let paneID = "profiles"

    let id = ProfilesPane.paneID
    let title = "app.profiles.title"
    let systemImage = "square.stack.3d.up"
    let model: SettingsModel

    var paneBody: some View { ProfilesPaneView(model: model) }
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
    @State private var sheet: Sheet?

    var body: some View {
        let state = ProfilesPaneState(book: model.book, isIceIconShown: model.showInMenuBar) { model.listedItems(in: $0) }
        DragonForm {
            if state.isEmpty {
                emptySection(state)
            } else {
                activeSection(state)
                profilesSection(state)
            }
        }
        // On the form, not a button: the form builds rows only as they scroll in.
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .profile(draft):
                ProfileSheet(model: model, draft: draft, onDelete: askToDelete)
            case let .delete(deletion, draft):
                DeleteProfileSheet(model: model, profile: draft.id, deletion: deletion) {
                    self.sheet = .profile(draft)
                }
            }
        }
    }

    private func emptySection(_ state: ProfilesPaneState) -> some View {
        DragonSection {
            Text(L("app.profiles.title"))
        } content: {
            TitleAndDetail(title: L("app.profiles.empty.title"), detail: L("app.profiles.empty.detail"))
            newProfileButton(state)
        } footer: {
            Text(L("app.profiles.new.hint"))
        }
    }

    private func activeSection(_ state: ProfilesPaneState) -> some View {
        DragonSection {
            Text(L("app.profiles.active"))
        } content: {
            Picker(L("app.profiles.use"), selection: Binding(
                get: { state.selection },
                set: { model.choose($0) }
            )) {
                ForEach(state.choices) { choice in
                    Text(choice.name).tag(choice.id)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .accessibilityHidden(true)
                TitleAndDetail(title: state.isOnLine, detail: state.reason)
            }
        } footer: {
            if state.showsTip {
                Text(L("app.profiles.tip"))
            }
        }
    }

    private func profilesSection(_ state: ProfilesPaneState) -> some View {
        DragonSection {
            Text(L("app.profiles.title"))
        } content: {
            ForEach(state.rows) { row in
                HStack(spacing: 10) {
                    TitleAndDetail(title: row.name, detail: row.detail)
                    Spacer()
                    if row.isOn {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .accessibilityHidden(true)
                            Text(L("app.profiles.onNow"))
                        }
                        .font(.callout.weight(.semibold))
                        .fixedSize()
                    }
                    Button(L("app.profiles.edit")) {
                        sheet = model.profileDraft(editing: row.id).map(Sheet.profile)
                    }
                    .fixedSize()
                    // Every row has the same button, so VoiceOver adds whose it is.
                    .accessibilityLabel(Text(verbatim: "\(L("app.profiles.edit")) \(row.name)"))
                }
            }
            newProfileButton(state)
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

/// A row's title with a smaller line under it.
private struct TitleAndDetail: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
