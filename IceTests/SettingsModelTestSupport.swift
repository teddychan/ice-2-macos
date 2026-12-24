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
}
