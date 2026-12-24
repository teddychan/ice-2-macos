//
//  SettingsModelTestSupport.swift
//  IceTests
//

import Foundation
@testable import Ice_2

/// How long a test waits for something that is due within milliseconds. All tests start at once, and
/// on a Mac with few cores they take every place the shared queues have, so a menu bar read or a task
/// can wait for many seconds before it begins. A wait ends as soon as it can, so this costs nothing.
let testTimeLimit: Duration = .seconds(60)

/// Waits until `condition` holds, for ``testTimeLimit`` at most. The test checks the condition after.
@MainActor
func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + testTimeLimit
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// Choices for the profile that is on. The app has no such functions: a change there always names
/// the profile whose rows were on screen.
extension SettingsModel {
    func setVisibility(_ visibility: ItemVisibility, for item: MenuBarItem) {
        setVisibility(visibility, for: item, in: book.active)
    }

    /// Sets Hide (`true`) or Show (`false`).
    func setHidden(_ isHidden: Bool, for item: MenuBarItem) {
        setVisibility(isHidden ? .hide : .show, for: item)
    }

    /// What is wrong with a profile's rows: an item that is hidden or remembered without a place in
    /// the order, one that is hidden without a row, and a row that can't be moved. An added app's
    /// helpers have none of these: they follow the app's row.
    func rowProblems(in profile: Profile.ID) -> [String] {
        guard let set = book.profile(profile)?.set else {
            return ["no such profile"]
        }
        let helpers = Set(settings.helperOwners.keys.map { "bundle:\($0)" })
        let remembered = Set(settings.appsMacOSHides.keys.map { "bundle:\($0)" })
        let rows = listedItems(in: profile).map(\.id)
        var problems = set.hidden.union(remembered).subtracting(helpers).subtracting(set.order).map { "no place: \($0)" }
        problems += set.hidden.subtracting(helpers).subtracting(rows).map { "no row: \($0)" }
        for row in rows.dropFirst() {
            var book = book
            book.move(ProfileMove(profile: profile, item: row, place: .before(rows[0])), within: rows)
            let moved = book.profile(profile)?.set.order.filter(rows.contains)
            if moved != [row] + rows.filter({ $0 != row }) {
                problems.append("can't be moved: \(row)")
            }
        }
        return problems.sorted()
    }
}
