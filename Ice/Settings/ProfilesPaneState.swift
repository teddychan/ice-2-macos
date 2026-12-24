//
//  ProfilesPaneState.swift
//  Ice
//

import DragonKit

/// What the Profiles pane shows, in the current language. It only reads the book, so rules and
/// Automatic from a later version stay in it unshown.
struct ProfilesPaneState: Equatable {
    /// One entry of the "Use" picker.
    struct Choice: Equatable, Identifiable {
        let id: Profile.ID
        let name: String
    }

    struct Row: Equatable, Identifiable {
        let id: Profile.ID
        let name: String
        /// "Your usual choices" for Normal, otherwise the counts.
        let detail: String
        /// Whether the row says "On now".
        let isOn: Bool
    }

    /// Normal, then each profile. Empty when there are no profiles.
    let rows: [Row]

    /// The id selected in "Use": the profile that is on.
    let selection: Profile.ID

    /// "%@ is on"
    let isOnLine: String

    /// The line under it, if any (see ``ProfileBook/reason``).
    let reason: String?

    /// Whether the tip about the Ice icon's menu shows.
    let showsTip: Bool

    /// Whether "New Profile…" is enabled: the book isn't full.
    let canAddProfile: Bool

    /// Whether to show "No profiles yet" in place of the Active Profile section and the rows.
    var isEmpty: Bool {
        rows.isEmpty
    }

    /// The entries of the "Use" picker.
    var choices: [Choice] {
        rows.map { Choice(id: $0.id, name: $0.name) }
    }

    /// `listedItems` gives the rows Settings lists for a profile (see
    /// ``ProfileBook/listedItems(in:settings:discovered:hiddenByMacOS:pendingShown:)``), which
    /// are what the counts count.
    @MainActor
    init(book: ProfileBook, isIceIconShown: Bool, listedItems: (Profile.ID) -> [MenuBarItem]) {
        rows = book.listedProfiles.map { profile in
            let detail: String
            if profile.isNormal {
                detail = L("app.profiles.normal.detail")
            } else {
                let choices = listedItems(profile.id).map { profile.set.visibility(of: $0.id) }
                detail = String(
                    format: L("app.profiles.counts"),
                    choices.filter { $0 == .hide }.count,
                    choices.filter { $0 == .invisible }.count
                )
            }
            return Row(id: profile.id, name: profile.displayName, detail: detail, isOn: profile.id == book.active)
        }
        selection = book.active
        isOnLine = String(format: L("app.profiles.isOn"), book.profile(book.active)?.displayName ?? "")
        reason = switch book.reason {
        case .usualChoices: L("app.profiles.normal.detail")
        case .chosenByHand: L("app.profiles.reason.chosen")
        case nil: nil
        }
        showsTip = isIceIconShown && !rows.isEmpty
        canAddProfile = book.canAddProfile
    }
}

/// Why a profile is on.
enum ProfileReason: Equatable, Sendable {
    /// Nobody ever chose a profile, so Normal is on.
    case usualChoices
    case chosenByHand
}

extension ProfileBook {
    /// Why the profile that is on is on, when this version can say. Nil in a book with rules,
    /// which a later version made, and for a profile that came on without a choice.
    var reason: ProfileReason? {
        guard rules.isEmpty else {
            return nil
        }
        if hasChosenByHand {
            return .chosenByHand
        }
        return active == Profile.normalID ? .usualChoices : nil
    }

    /// The profiles as the pane and the Ice menu list them: Normal first. None while Normal is
    /// the only one.
    var listedProfiles: [Profile] {
        let others = profiles.filter { !$0.isNormal }
        return others.isEmpty ? [] : profiles.filter(\.isNormal) + others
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
