//
//  ProfileMenuModel.swift
//  Ice
//

import DragonKit

/// The profile items at the top of the Ice menu, in the current language.
struct ProfileMenuModel: Equatable {
    struct Item: Equatable, Identifiable {
        /// The profile the item chooses.
        let id: Profile.ID
        let title: String
        /// Whether the profile is on.
        let isChecked: Bool
        /// The second line, if any.
        let subtitle: String?
    }

    let heading: String
    /// Normal, then each profile.
    let items: [Item]

    /// Nil when there are no profiles: the menu then has nothing about them.
    @MainActor
    init?(book: ProfileBook) {
        let profiles = book.listedProfiles
        guard !profiles.isEmpty else {
            return nil
        }
        heading = L("app.profiles.title")
        items = profiles.map { profile in
            let isOn = profile.id == book.active
            return Item(
                id: profile.id,
                title: profile.displayName,
                isChecked: isOn,
                subtitle: isOn && book.reason == .chosenByHand ? L("app.profiles.menu.chosenByYou") : nil
            )
        }
    }
}
