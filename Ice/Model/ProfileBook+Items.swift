//
//  ProfileBook+Items.swift
//  Ice
//

import Foundation

// Changes to the items, applied to every profile. Each one runs the function of the same name in
// `IceSettings` once per profile, on settings that hold that profile's choices, so the rules for
// items stay in one place.
//
// `settings` brings the settings all profiles share ("Default for new items", the names, the apps
// macOS hides). It is given back with those updated and with the live set of the profile that is
// on; the live set it came with is not read. The choices in the book are the truth.

extension ProfileBook {
    /// Adds the items Ice found for the first time to the end of every profile, with "Default for
    /// new items" as it is now, and records the apps' names.
    ///
    /// Then everything a profile hides, Ice remembers or macOS hides (`hiddenByMacOS`) has a place
    /// in every profile, because an item without one can be hidden with no row, or have a row that
    /// can't be moved. An added app's helpers have none: they follow its row. What a profile hides,
    /// or Ice remembers, keeps its choice there; anything else joins as a new item.
    mutating func merge(
        discovered: [MenuBarItem],
        hiddenByMacOS: Set<String> = [],
        settings: inout IceSettings
    ) {
        var shared = settings
        shared.addedApps = addedApps
        let remembered = Set(shared.rememberedAppsMacOSHides.keys.map { "bundle:\($0)" })
        let needAPlace = profiles
            .reduce(into: remembered.union(hiddenByMacOS)) { $0.formUnion($1.set.hidden) }
            .subtracting(shared.helperOwners.keys.map { "bundle:\($0)" })
        updateEveryProfile(&settings) { live, _ in
            live.merge(discovered: discovered)
            for id in needAPlace.subtracting(live.order).sorted() {
                if live.hidden.contains(id) || remembered.contains(id) {
                    live.order.append(id)
                } else {
                    live.addNew(id)
                }
            }
        }
    }

    /// Remembers and forgets apps whose icons macOS hides. A newly learned app joins every profile
    /// as a new item does.
    mutating func recordAppsMacOSHides(
        learned: [String: String],
        forgotten: Set<String> = [],
        settings: inout IceSettings
    ) {
        updateEveryProfile(&settings) { live, _ in
            // An added app's helper can be learned too. It follows its app and is no new item, so
            // it counts as already ordered.
            let helpers = Set(live.helperOwners.keys.map { "bundle:\($0)" }).subtracting(live.order)
            live.order += helpers
            live.recordAppsMacOSHides(learned: learned, forgotten: forgotten)
            live.order.removeAll(where: helpers.contains)
        }
    }

    /// Adds an app picked in the Add App sheet. `visibility` is for the profile that is on. In
    /// every other profile an app already listed keeps its choice, one that takes the place of a
    /// listed helper takes that helper's choice too, and a new one joins as any new item does.
    mutating func add(
        _ app: ResolvedApp,
        as visibility: ItemVisibility,
        discovered: [MenuBarItem] = [],
        settings: inout IceSettings
    ) {
        let active = active
        updateEveryProfile(&settings) { live, profile in
            let choice = profile == active ? visibility : live.choice(adding: app)
            live.add(app, as: choice, discovered: discovered)
        }
    }

    /// Points an added app at a new copy, or at another app that takes its place. Each profile
    /// keeps its own choice and place. When that other app is a helper of an added app, it sets
    /// that app's choice only in the profile that is on. Helpers this frees get a place, as in
    /// ``removeAddedApp(_:settings:)``.
    mutating func relocate(
        _ bundle: String,
        to app: ResolvedApp,
        discovered: [MenuBarItem] = [],
        settings: inout IceSettings
    ) {
        let helpers = addedApps[bundle]?.helpers ?? []
        let active = active
        updateEveryProfile(&settings) { live, profile in
            let before = live
            live.relocate(bundle, to: app, discovered: discovered)
            live.placeFreed(helpers, after: [bundle, app.bundle])
            guard let owner = live.helperOwners[app.bundle].map({ "bundle:\($0)" }) else {
                return
            }
            // Another added app's helper gets no row of its own.
            if !before.order.contains("bundle:\(app.bundle)") {
                live.order.removeAll { $0 == "bundle:\(app.bundle)" }
            }
            if profile != active {
                live.setVisibility(before.visibility(of: owner), for: owner)
            }
        }
    }

    /// Takes an added app out of the list and shows it and its helpers, in every profile. It keeps
    /// its place in each.
    ///
    /// A helper is an item of its own from then on. One without a place gets it right after the
    /// app, so its row can be moved, and it isn't taken for a new item when its icon shows.
    mutating func removeAddedApp(_ bundle: String, settings: inout IceSettings) {
        let helpers = addedApps[bundle]?.helpers ?? []
        updateEveryProfile(&settings) { live, _ in
            live.removeAddedApp(bundle)
            live.placeFreed(helpers, after: [bundle])
        }
    }

    /// Adds helpers found later to their apps, whose choice they follow in every profile. Returns
    /// whether any joined.
    @discardableResult
    mutating func adopt(
        _ adoptions: [String: [String]],
        discovered: [MenuBarItem] = [],
        settings: inout IceSettings
    ) -> Bool {
        var adopted = false
        updateEveryProfile(&settings) { live, _ in
            // The added apps are the same in every profile, and so is the answer.
            adopted = live.adopt(adoptions, discovered: discovered)
        }
        return adopted
    }

    /// Brings every helper's visibility in line with its app's, in every profile.
    mutating func syncAddedApps(settings: inout IceSettings) {
        updateEveryProfile(&settings) { live, _ in
            live.syncAddedApps()
        }
    }

    /// Finishes, in the profiles that aren't on, what an older version did when it removed added
    /// apps: shows each app of `former` (the added apps before ``takeIn(olderSave:)``) and each
    /// helper that isn't part of an added app any more. The profile that is on holds the older
    /// version's own choices, and keeps them.
    ///
    /// The helpers of the removed apps get a place in every profile, as in
    /// ``removeAddedApp(_:settings:)``.
    mutating func showApps(removedSince former: [String: AddedApp], settings: inout IceSettings) {
        let active = active
        updateEveryProfile(&settings) { live, profile in
            for (bundle, app) in former {
                live.placeFreed(app.helpers, after: [bundle])
            }
            guard profile != active else {
                return
            }
            let owners = live.helperOwners
            for (bundle, app) in former {
                for gone in app.bundles(of: bundle) where live.addedApps[gone] == nil && owners[gone] == nil {
                    live.setBaseVisibility(.show, for: "bundle:\(gone)")
                }
            }
        }
    }

    /// Runs `update` once per profile, each time on `settings` with that profile's choices and the
    /// added apps as they were. What it changes besides the choices doesn't depend on the profile,
    /// so it is kept once.
    private mutating func updateEveryProfile(
        _ settings: inout IceSettings,
        _ update: (inout IceSettings, Profile.ID) -> Void
    ) {
        var shared = settings
        shared.addedApps = addedApps
        let before = shared
        updateSets { profile, set in
            var live = before
            live.hidden = set.hidden
            live.invisible = set.invisible
            live.order = set.order
            update(&live, profile)
            set = ProfileSet(liveSet: live)
            shared = live
        }
        addedApps = shared.addedApps
        settings = exported(into: shared)
    }
}

private extension IceSettings {
    /// Gives each of `helpers` that isn't part of an added app any more and has no place in the
    /// order one right after the first of `apps` that has a place.
    mutating func placeFreed(_ helpers: [String], after apps: [String]) {
        let owners = helperOwners
        let ids = helpers
            .filter { addedApps[$0] == nil && owners[$0] == nil }
            .map { "bundle:\($0)" }
            .filter { !order.contains($0) }
        let slot = apps.lazy.compactMap { [order] in order.firstIndex(of: "bundle:\($0)") }.first
        order.insert(contentsOf: ids, at: slot.map { $0 + 1 } ?? order.endIndex)
    }

    /// The choice `app` gets when it is added while another profile is on: its own (or that of
    /// the added app it is part of) when it is listed, else that of the first of its helpers
    /// listed, whose place it takes, else the default for new items.
    func choice(adding app: ResolvedApp) -> ItemVisibility {
        let id = "bundle:\(helperOwners[app.bundle] ?? app.bundle)"
        if order.contains(id) {
            return visibility(of: id)
        }
        // The helpers it will have, those of added apps that become part of it included.
        var added = self
        added.add(app, as: .show)
        let helpers = Set((added.addedApps[app.bundle]?.helpers ?? []).map { "bundle:\($0)" })
        if let helper = order.first(where: helpers.contains) {
            return visibility(of: helper)
        }
        let current = visibility(of: id)
        return current == .show && hideNewItems ? .hide : current
    }
}
