//
//  SettingsModelTestSupport.swift
//  IceTests
//

@testable import Ice_2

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
