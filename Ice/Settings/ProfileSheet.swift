//
//  ProfileSheet.swift
//  Ice
//

import DragonKit
import SwiftUI

/// The profile sheet: New Profile, Edit Profile and Edit Normal. Nothing changes before Save.
struct ProfileSheet: View {
    let model: SettingsModel
    let menuBar: MenuBarController
    @State var draft: ProfileDraft
    /// Delete Profile…, with what was changed in the sheet so far.
    let onDelete: (ProfileDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool
    @State private var hasFocusedName = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(draft.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding([.top, .horizontal], 20)
            // The form scrolls. The note and the buttons under it always show.
            DragonForm {
                if draft.hasName {
                    DragonSection {
                        HStack(spacing: 10) {
                            Text(L("app.profiles.sheet.name"))
                                .accessibilityHidden(true)
                            TextField(L("app.profiles.sheet.name"), text: $draft.name)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .focused($isNameFocused)
                                // `defaultFocus` doesn't reach a field in a form. Once only: the
                                // field appears again when it is scrolled back in.
                                .onAppear {
                                    if !hasFocusedName {
                                        hasFocusedName = true
                                        isNameFocused = true
                                    }
                                }
                        }
                    }
                }
                DragonSection {
                    Text(L("app.general.items"))
                } content: {
                    if draft.rows.isEmpty {
                        Text(L("app.general.items.empty"))
                            .foregroundStyle(.secondary)
                    }
                    MenuBarStripsView(
                        content: model.strips(
                            of: draft,
                            order: StripsOrder(menuBar.order, hasIceIcon: model.showInMenuBar)
                        ),
                        actions: StripsActions(change: { draft.apply($0) })
                    )
                }
            }
            .scrollContentBackground(.hidden)
            // The list ends here, also when a row is scrolled halfway out of it.
            Divider()
            if let appliesOnSave = draft.appliesOnSave(in: model.book) {
                Text(appliesOnSave)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 30)
                    .padding(.top, 10)
            }
            HStack {
                if draft.canDelete {
                    Button(L("app.profiles.sheet.delete")) { onDelete(draft) }
                }
                Spacer()
                Button(L("DragonKit.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("app.profiles.sheet.save")) {
                    model.save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
            }
            .padding(20)
        }
        // Fits the Settings window at its smallest, 800 by 560.
        .frame(width: 640, height: 500)
        .dragonLocalized()
        .onChange(of: model.book) { draft.followOrder(in: model.book) }
    }
}

// MARK: What the sheet starts with

extension SettingsModel {
    /// New Profile: a copy of the choices on now.
    func newProfileDraft() -> ProfileDraft {
        ProfileDraft(newIn: book, rows: listedItems(in: book.active), groups: currentGroups())
    }

    /// Edit…: the profile's own name and rows, whether or not it is on. Nil when it is gone.
    func profileDraft(editing id: Profile.ID) -> ProfileDraft? {
        ProfileDraft(editing: id, in: book, rows: listedItems(in: id), groups: currentGroups())
    }
}

// MARK: Text

extension [String] {
    /// The sentences as one paragraph. Chinese and Japanese put no space after a full stop.
    var joinedSentences: String {
        reduce(into: "") { text, sentence in
            if !text.isEmpty, !text.hasSuffix("。") {
                text += " "
            }
            text += sentence
        }
    }
}
