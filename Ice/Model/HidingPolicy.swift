//
//  HidingPolicy.swift
//  Ice
//

import Foundation

/// Turns the hidden items into an assessment-mode configuration.
///
/// Assessment mode shows only what its configuration allows, so the allowed set is every running
/// app and every system item, minus the hidden ones.
enum HidingPolicy {
    struct Configuration: Equatable {
        /// Bundle identifiers allowed to show.
        let bundles: [String]
        /// Assessment-mode system item numbers allowed to show.
        let systemItems: [Int]
    }

    /// Every system item number assessment mode knows, including the clock (2) and Control
    /// Center (8), which are always allowed. macOS 27's `MBSystemItemIdentifier` has exactly
    /// these 9 cases, so other Control Center icons (Focus, Audio and Video Controls, …) can't
    /// be allowed and macOS hides them under any assertion (seen on 27.2.1).
    static let allSystemItems = Array(0...8)

    /// Both Ice builds are always allowed, so the Ice icon can't hide itself or the other build.
    static let ownBundles: Set<String> = [Constants.releaseBundleIdentifier, "\(Constants.releaseBundleIdentifier).debug"]

    /// What to hide, and why hiding is paused, from one would-hide decision.
    struct Decision: Equatable {
        /// What to hide, or nil to take no assertion.
        let configuration: Configuration?
        /// The running apps hiding is paused for; empty when nothing would hide anyway.
        let pausedForApps: Set<String>
        /// Whether hiding is paused because a camera is in use; false when nothing would hide anyway.
        let pausedForCamera: Bool

        /// Nothing hidden and no pause.
        static let none = Decision(configuration: nil, pausedForApps: [], pausedForCamera: false)
    }

    /// Decides what to hide. Each pause (apps macOS hides, a camera in use) is its own reason,
    /// and hiding resumes only once every reason has cleared. A pause is reported only when
    /// something would hide without it, with `revealing` taken into account.
    static func decision(
        hidden: Set<String>,
        runningBundles: Set<String>,
        revealing: String? = nil,
        pausingFor: Set<String> = [],
        cameraInUse: Bool = false
    ) -> Decision {
        guard configuration(hidden: hidden, runningBundles: runningBundles, revealing: revealing) != nil else {
            return .none
        }
        return Decision(
            configuration: configuration(
                hidden: hidden,
                runningBundles: runningBundles,
                revealing: revealing,
                pausingFor: pausingFor,
                cameraInUse: cameraInUse
            ),
            pausedForApps: pausingFor.intersection(runningBundles),
            pausedForCamera: cameraInUse
        )
    }

    /// The configuration that hides `hidden`, or nil when nothing on screen needs hiding.
    ///
    /// - Parameters:
    ///   - revealing: one hidden item to allow anyway, while its menu is open.
    ///   - pausingFor: apps whose icons macOS drops under any assertion (see
    ///     ``MacOSHiddenApps``); while one runs, no assertion is taken, so its icon shows and
    ///     so does every hidden item.
    ///   - cameraInUse: whether a camera is running. Assessment mode removes Control Center's
    ///     camera indicator whatever the configuration allows, so hiding pauses while a camera
    ///     is in use and the indicator always shows.
    static func configuration(
        hidden: Set<String>,
        runningBundles: Set<String>,
        revealing: String? = nil,
        pausingFor: Set<String> = [],
        cameraInUse: Bool = false
    ) -> Configuration? {
        guard pausingFor.isDisjoint(with: runningBundles), !cameraInUse else {
            return nil
        }
        let hiding = hidden.subtracting(revealing.map { [$0] } ?? [])
        let items = hiding.compactMap { MenuBarItem(id: $0, name: "") }
        let hiddenBundles = Set(items.compactMap(\.bundleIdentifier)).subtracting(ownBundles)
        let hiddenSystems = Set(items.compactMap(\.systemNumber))
        // Taking no assertion at all avoids assessment mode's side effects when nothing on
        // screen is hidden.
        guard !hiddenBundles.isDisjoint(with: runningBundles) || !hiddenSystems.isEmpty else {
            return nil
        }
        return Configuration(
            bundles: runningBundles.union(ownBundles).subtracting(hiddenBundles).sorted(),
            systemItems: allSystemItems.filter { !hiddenSystems.contains($0) }
        )
    }
}
