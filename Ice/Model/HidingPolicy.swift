//
//  HidingPolicy.swift
//  Ice
//

import Foundation

/// What Ice 2 never hides. Which switches to turn is ``SwitchPlan``'s.
enum HidingPolicy {
    /// Both Ice builds. Neither turns off its own switch or the other's.
    static let ownBundles: Set<String> = [Constants.releaseBundleIdentifier, "\(Constants.releaseBundleIdentifier).debug"]
}
