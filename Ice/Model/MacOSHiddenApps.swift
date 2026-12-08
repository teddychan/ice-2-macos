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
/// `status:<App Name>::…` for them and `status:<bundle id>::…` for the rest. It happens to apps
/// Gatekeeper doesn't accept as notarized wherever they are, /Applications included (ad-hoc
/// or self-signed builds, unnotarized Developer ID builds), and was also seen for a notarized
/// app run from a build folder. MenuBarAgent then checks such an item against the assertion
/// with no bundle identifier (it logs "No server elements for status item: nil"), so while any
/// assessment-mode assertion is active it drops the item, also one created under an assertion
/// that was already held, whatever the configuration allows. The configuration takes only
/// bundle identifiers and system item numbers. So Ice can keep such an icon only by holding no
/// assertion while the app runs: ``IceSettings/pausesHidingForAppsMacOSHides`` does that for
/// the apps found here. Remove this once macOS matches those items by bundle identifier again.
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
