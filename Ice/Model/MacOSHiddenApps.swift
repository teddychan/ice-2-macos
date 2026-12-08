//
//  MacOSHiddenApps.swift
//  Ice
//

import Foundation

/// The apps whose menu bar items macOS itself hides whenever Ice hides anything, so Settings can
/// keep listing them and say why their icons are gone, and so Ice can stop hiding while one runs.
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
/// the apps learned here. Remove this once macOS matches those items by bundle identifier again.
///
/// Learning stops all hiding while the app runs, so one missing row is never enough. An app is
/// learned only for one running process (pid) seen through three complete, settled reads:
/// 1. before: its item is on screen while Ice holds no assertion;
/// 2. under: its item is missing while a confirmed assertion that allows its bundle hides
///    others (the app becomes a suspect, and hiding pauses for it, in memory only);
/// 3. after: its item is back once that pause has settled.
/// The same process must be running before and after every read. A failed, empty or partial
/// read is no evidence. A process that fails step 3 is never suspected again.
struct MacOSHiddenApps: Equatable {
    /// What Ice held while a snapshot was read.
    enum Hiding: Equatable {
        /// No assertion, for long enough that every item has had time to come back.
        case nothing
        /// A confirmed assertion allowing `allowed`, for long enough to take effect.
        case confirmed(allowed: Set<String>)
        /// Anything else: an activation in flight, a change during the read, or one just made.
        case unsettled
    }

    /// One MenuBarAgent read and the processes around it.
    struct Observation {
        /// The apps with an item on screen: bundle → the pid of the process that owns it.
        var onScreen: [String: Int32]
        /// The system items' identifiers in the read.
        var identifiers: Set<String> = []
        /// Whether the read covered the whole tree (see `ICEMenuBarAgentSnapshot`).
        var isComplete: Bool
        var hiding: Hiding
        /// The running apps just before and just after the read: bundle → pid.
        var runningBefore: [String: Int32]
        var runningAfter: [String: Int32]
        /// The hidden item ids (see ``MenuBarItem/id``).
        var hidden: Set<String>
        /// The apps already learned (see ``IceSettings/appsMacOSHides``).
        var learned: Set<String> = []
        /// The processes that have run long enough to have made their icon.
        var settled: Set<Int32> = []
    }

    /// What one read changes in the learned apps.
    struct Verdict: Equatable {
        /// Newly learned apps: bundle → the pid that proved it.
        var learn: [String: Int32] = [:]
        /// Apps to forget: their item shows under an assertion, or stays away while Ice pauses.
        var forget: Set<String> = []
    }

    /// Apps with an item on screen in the last settled read without an assertion: bundle → pid.
    private(set) var seenWithoutAssertion: [String: Int32] = [:]
    /// Bundles whose item macOS hides now, although they aren't set to Hide.
    private(set) var bundles: Set<String> = []
    /// Whether the last settled read without an assertion showed a Control Center icon that macOS
    /// hides whenever Ice hides anything (see ``MenuBarItem/isHiddenByMacOSWhileHiding(identifier:)``).
    private(set) var hasControlCenterIconsMacOSHides = false
    /// Apps whose item went missing under an assertion, not yet seen back without one: bundle →
    /// pid. Hiding pauses for them so the next read can tell.
    private(set) var suspects: [String: Int32] = [:]
    /// Processes ruled out, or forgotten from Settings: never suspected again.
    private(set) var cleared: Set<Int32> = []
    /// Settled reads in a row, while Ice held no assertion, in which a learned app's running,
    /// settled process had no item.
    private var misses: [String: Int] = [:]

    /// Rules a process out, so it is never suspected again (Forget in Settings).
    mutating func clear(_ pid: Int32) {
        cleared.insert(pid)
        suspects = suspects.filter { $0.value != pid }
    }

    /// Records one read and returns what it proves.
    mutating func record(_ observation: Observation) -> Verdict {
        // A process that quit or was replaced is no longer under suspicion.
        suspects = suspects.filter { observation.runningAfter[$0.key] == $0.value }
        guard observation.isComplete else {
            return Verdict()
        }
        let steady = observation.runningBefore.filter { observation.runningAfter[$0.key] == $0.value }
        let hiddenBundles = Set(observation.hidden.compactMap { MenuBarItem(id: $0, name: "")?.bundleIdentifier })
        switch observation.hiding {
        case .unsettled:
            return Verdict()
        case .nothing:
            return recordWithoutAssertion(observation, steady: steady, hiddenBundles: hiddenBundles)
        case .confirmed(let allowed):
            return recordUnderAssertion(observation, allowed: allowed, steady: steady, hiddenBundles: hiddenBundles)
        }
    }

    private mutating func recordWithoutAssertion(
        _ observation: Observation,
        steady: [String: Int32],
        hiddenBundles: Set<String>
    ) -> Verdict {
        seenWithoutAssertion = observation.onScreen.filter { steady[$0.key] == $0.value }
        hasControlCenterIconsMacOSHides = observation.identifiers.contains(where: MenuBarItem.isHiddenByMacOSWhileHiding)
        bundles = []
        var verdict = Verdict()
        for (bundle, pid) in suspects where steady[bundle] == pid {
            if observation.onScreen[bundle] == pid {
                verdict.learn[bundle] = pid
            } else {
                cleared.insert(pid)
            }
            suspects[bundle] = nil
        }
        // A learned app whose item stays away even with no assertion gains nothing from the
        // pause (it turned its icon off, say): forget it after two such reads in a row.
        for bundle in observation.learned.subtracting(hiddenBundles) {
            guard
                let pid = steady[bundle], observation.settled.contains(pid),
                observation.onScreen[bundle] != pid
            else {
                misses[bundle] = nil
                continue
            }
            misses[bundle, default: 0] += 1
            if misses[bundle, default: 0] >= 2 {
                verdict.forget.insert(bundle)
                misses[bundle] = nil
                cleared.insert(pid)
            }
        }
        return verdict
    }

    private mutating func recordUnderAssertion(
        _ observation: Observation,
        allowed: Set<String>,
        steady: [String: Int32],
        hiddenBundles: Set<String>
    ) -> Verdict {
        misses = [:]
        // Still running as the same process, allowed by this assertion, not set to Hide, and gone.
        let missing = seenWithoutAssertion.filter { bundle, pid in
            steady[bundle] == pid && allowed.contains(bundle) && !hiddenBundles.contains(bundle)
                && observation.onScreen[bundle] == nil
        }
        bundles = Set(missing.keys)
        for (bundle, pid) in missing where !cleared.contains(pid) && !observation.learned.contains(bundle) {
            suspects[bundle] = pid
        }
        // Shown under an assertion: macOS matches this app now (a notarized update, say).
        var verdict = Verdict()
        verdict.forget = observation.learned.filter { bundle in
            observation.onScreen[bundle].map { steady[bundle] == $0 } ?? false
        }
        return verdict
    }

    /// The ids of the items macOS hides now (see ``MenuBarItem/id``).
    var itemIDs: Set<String> {
        Set(bundles.map { "bundle:\($0)" })
    }
}
