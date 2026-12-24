//
//  ProfilesPaneState.swift
//  Ice
//

import DragonKit

/// What the Profiles pane shows, in the current language. It only reads the book, so rules and
/// Automatic from a later version stay in it unshown.
struct ProfilesPaneState: Equatable {
    struct Row: Equatable, Identifiable {
        let id: Profile.ID
        let name: String
        /// "Your usual choices" for Normal, otherwise the counts.
        let detail: String
        /// Whether the row says "On now".
        let isOn: Bool
        /// What VoiceOver says for "Use this". Every row has the same buttons, so it adds whose they
        /// are. Nil for the profile that is on, which has no such button.
        let spokenUse: String?
        /// What VoiceOver says for "Edit…".
        let spokenEdit: String
    }

    /// Normal, then each profile.
    let rows: [Row]

    /// The text under the list: what a profile is while Normal is the only one, otherwise the tip
    /// about the Ice icon's menu, if the icon is shown.
    let footer: String?

    /// Whether "New Profile…" is enabled: the book isn't full.
    let canAddProfile: Bool

    /// `listedItems` gives the rows Settings lists for a profile (see
    /// ``ProfileBook/listedItems(in:settings:discovered:switchedOff:pendingShown:groups:)``), which
    /// are what the counts count.
    @MainActor
    init(
        book: ProfileBook,
        isIceIconShown: Bool,
        groups: ItemGroups = .none,
        listedItems: (Profile.ID) -> [MenuBarItem]
    ) {
        rows = book.listedProfiles.map { profile in
            let detail: String
            if profile.isNormal {
                detail = L("app.profiles.normal.detail")
            } else {
                let set = profile.set.grouped(by: groups)
                let choices = listedItems(profile.id).map { set.visibility(of: $0.id) }
                detail = String(
                    format: L("app.profiles.counts"),
                    choices.filter { $0 == .hide }.count,
                    choices.filter { $0 == .invisible }.count
                )
            }
            let name = profile.displayName
            let isOn = profile.id == book.active
            return Row(
                id: profile.id,
                name: name,
                detail: detail,
                isOn: isOn,
                spokenUse: isOn ? nil : "\(L("app.profiles.useThis")) \(name)",
                spokenEdit: "\(L("app.profiles.edit")) \(name)"
            )
        }
        if !book.hasOtherProfiles {
            footer = [L("app.profiles.empty.detail"), L("app.profiles.new.hint")].joinedSentences
        } else {
            footer = isIceIconShown ? L("app.profiles.tip") : nil
        }
        canAddProfile = book.canAddProfile
    }
}

extension ProfileBook {
    /// Whether the profile that is on was chosen by hand, when this version can say. Not in a book
    /// with rules, which a later version made.
    var isChosenByHand: Bool {
        rules.isEmpty && hasChosenByHand
    }

    /// Whether there is a profile besides Normal.
    var hasOtherProfiles: Bool {
        profiles.contains { !$0.isNormal }
    }

    /// The profiles as the pane and the Ice menu list them: Normal first.
    var listedProfiles: [Profile] {
        profiles.filter(\.isNormal) + profiles.filter { !$0.isNormal }
    }
}

/// What the delete sheet says, in the current language. A line that doesn't apply is nil. They
/// are shown in the order they are declared, then "This can’t be undone."
struct ProfileDeletion: Equatable {
    let title: String
    /// How many rules go with the profile.
    let rules: String?
    /// The rules for Normal go too, because no profile is left.
    let lastProfile: String?
    /// Normal takes the profile's place when no rule matches.
    let noMatchBecomesNormal: String?
    /// Which profile will be on next. Only when the deleted one is on.
    let switchesTo: String?

    /// The id of the profile that is on after deleting.
    let next: Profile.ID

    /// Nil for Normal and for a profile that is gone. `automaticProfile` is as for
    /// ``ProfileBook/delete(_:automaticProfile:)``.
    @MainActor
    init?(of id: Profile.ID, in book: ProfileBook, automaticProfile: Profile.ID? = nil) {
        guard id != Profile.normalID, let profile = book.profile(id) else {
            return nil
        }
        var after = book
        after.delete(id, automaticProfile: automaticProfile)
        next = after.active

        title = String(format: L("app.profiles.delete.title"), profile.name)
        let ownRules = book.rules.filter { $0.profile == id }.count
        rules = ownRules == 0 ? nil : String(format: L("app.profiles.delete.rules.\(Self.countForm(of: ownRules))"), ownRules)
        lastProfile = after.rules.isEmpty && book.rules.count > ownRules ? L("app.profiles.delete.lastProfile") : nil
        // With no rule left there is nothing to match.
        noMatchBecomesNormal = book.noMatchProfile == id && !after.rules.isEmpty
            ? L("app.profiles.delete.defaultBecomesNormal")
            : nil
        switchesTo = book.active == id
            ? String(format: L("app.profiles.delete.switchesTo"), profile.name, after.profile(next)?.displayName ?? "")
            : nil
    }

    /// The ending of the string key for a count, in the language selected in the app, because
    /// `L(_:)` has no plural support.
    @MainActor
    private static func countForm(of count: Int) -> String {
        guard LocalizationManager.shared.localeIdentifier == DragonLanguage.ru.rawValue else {
            return count == 1 ? "one" : "other"
        }
        switch (count % 10, count % 100) {
        case (_, 11...14): return "other"
        case (1, _): return "one"
        case (2...4, _): return "few"
        default: return "other"
        }
    }
}
