//
//  MacOSHiddenApps.swift
//  Ice
//

import Foundation

/// The apps whose menu bar items macOS itself hides whenever Ice hides anything, so Settings can
/// keep listing them and say why their icons are gone.
///
/// A macOS 27 bug (seen on 27.2.1): MenuBarAgent identifies some apps' status items by the app's
/// name instead of its bundle identifier. Its own record shows it, the
/// `TrailingItemPreferredPositions` keys in the `com.apple.MenuBar` group container read
/// `status:<App Name>::Item-0` for them and `status:<bundle id>::…` for the rest. Seen for ad-hoc
/// signed apps run from the home folder or /Users/Shared, an app's embedded helper among them,
/// and for a notarized app run from a folder outside /Applications. While any assessment-mode assertion is active, MenuBarAgent drops those items even
/// when the configuration allows every running bundle identifier, and it accepts neither the
/// name nor the app's path as an allowed entry. So Ice can't keep such an icon visible while it
/// hides other items. Remove this once macOS matches those items by bundle identifier again.
///
/// To stay clear of apps that simply have no icon right now, an app counts only when its item
/// was on screen while Ice held no assertion, and it is missing only while Ice hides.
struct MacOSHiddenApps: Equatable {
    /// Bundles with an item on screen in the last snapshot taken while Ice held no assertion.
    private(set) var seenWithoutAssertion: Set<String> = []
    /// Bundles whose item macOS hides now, although they aren't set to Hide.
    private(set) var bundles: Set<String> = []
    /// Whether the last snapshot taken while Ice held no assertion showed a Control Center icon
    /// that macOS hides whenever Ice hides anything (see
    /// ``MenuBarItem/isHiddenByMacOSWhileHiding(identifier:)``).
    private(set) var hasControlCenterIconsMacOSHides = false

    /// Records one MenuBarAgent snapshot.
    ///
    /// - Parameters:
    ///   - onScreen: the bundles that have an item in the snapshot.
    ///   - identifiers: the system items' identifiers in the snapshot.
    ///   - concealing: whether Ice held an assertion for the whole snapshot.
    ///   - running: the running apps' bundles.
    ///   - hidden: the hidden item ids (see ``MenuBarItem/id``).
    mutating func record(
        onScreen: Set<String>,
        identifiers: Set<String> = [],
        concealing: Bool,
        running: Set<String>,
        hidden: Set<String>
    ) {
        guard concealing else {
            seenWithoutAssertion = onScreen
            hasControlCenterIconsMacOSHides = identifiers.contains(where: MenuBarItem.isHiddenByMacOSWhileHiding)
            bundles = []
            return
        }
        let hiddenBundles = Set(hidden.compactMap { MenuBarItem(id: $0, name: "")?.bundleIdentifier })
        bundles = seenWithoutAssertion.intersection(running).subtracting(hiddenBundles).subtracting(onScreen)
    }

    /// The ids of the items macOS hides now (see ``MenuBarItem/id``).
    var itemIDs: Set<String> {
        Set(bundles.map { "bundle:\($0)" })
    }
}
