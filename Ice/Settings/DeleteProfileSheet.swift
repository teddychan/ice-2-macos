//
//  DeleteProfileSheet.swift
//  Ice
//

import DragonKit
import SwiftUI

/// Asks before a profile is deleted, and says what goes with it and which profile is on next.
struct DeleteProfileSheet: View {
    let model: SettingsModel
    let profile: Profile.ID
    /// What the sheet says. It follows the book while the sheet is open, and stays as it was once
    /// the profile is deleted, so the text doesn't vanish while the sheet closes.
    @State var deletion: ProfileDeletion
    /// Goes back to the profile sheet, with its changes.
    let onCancel: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(deletion.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(paragraphs, id: \.self) { paragraph in
                Text(paragraph)
            }
            HStack {
                Spacer()
                Button(L("DragonKit.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("app.profiles.delete.confirm")) {
                    // Works out the next profile again.
                    model.deleteProfile(profile)
                    dismiss()
                }
            }
            .padding(.top, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 390)
        .onChange(of: model.book) {
            if let current = model.deletion(of: profile) {
                deletion = current
            }
        }
        .dragonLocalized()
    }

    private var paragraphs: [String] {
        let last = [deletion.switchesTo, L("app.profiles.delete.cantUndo")].compactMap { $0 }.joinedSentences
        return [deletion.rules, deletion.lastProfile, deletion.noMatchBecomesNormal, last].compactMap { $0 }
    }
}

extension SettingsModel {
    /// What the delete sheet says for a profile now. Nil for Normal and for a profile that is gone.
    func deletion(of id: Profile.ID) -> ProfileDeletion? {
        ProfileDeletion(of: id, in: book)
    }
}
