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
/// read is no evidence. A process that fails step 3 is never suspected again. One set to Hide
/// before step 3, when no pause can check it, starts over at its next Show.
///
/// Hiding also waits for a baseline: a complete, settled read without an assertion (see
/// ``hasBaseline``), at launch, after wake and after a failed read, so an affected app that
/// was already running can be seen before Ice hides anything. An app that starts while Ice
/// already hides never shows its icon under the assertion, so ``checkNewcomers(_:now:)`` asks
/// for one more baseline once such a process has settled, rarely (see its cooldowns).
struct MacOSHiddenApps: Equatable {
    /// One running process. A pid alone can be reused by a later process; the launch time tells
    /// them apart.
    struct Process: Hashable {
        var pid: Int32
        var launched: Date?
    }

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
        /// The running apps just before and just after the read: bundle → process.
        var runningBefore: [String: Process]
        var runningAfter: [String: Process]
        /// Every running process after the read, including second copies of one bundle that
        /// `runningAfter` leaves out. Nil means just `runningAfter`'s.
        var alive: Set<Process>?
        /// The hidden item ids (see ``MenuBarItem/id``).
        var hidden: Set<String>
        /// Whether hiding pauses for suspects (see ``IceSettings/pausesHidingForAppsMacOSHides``).
        /// Without that pause nothing can be checked, so nothing is suspected.
        var pausesForSuspects = true
        /// The apps already learned (see ``IceSettings/appsMacOSHides``).
        var learned: Set<String> = []
        /// The processes that have run long enough to have made their icon.
        var settled: Set<Process> = []
        /// When the read was taken, on the monotonic clock.
        var at: ContinuousClock.Instant = .now
    }

    /// What one read changes in the learned apps.
    struct Verdict: Equatable {
        /// Newly learned apps: bundle → the process that proved it.
        var learn: [String: Process] = [:]
        /// Apps to forget: their item shows under an assertion, or stays away while Ice pauses.
        var forget: Set<String> = []
    }

    /// Whether a complete, settled read without an assertion has been recorded since the last
    /// ``requireBaseline()``. Until then Ice holds no assertion.
    private(set) var hasBaseline = false
    /// Apps with an item on screen in the last settled read without an assertion.
    private(set) var seenWithoutAssertion: [String: Process] = [:]
    /// Bundles whose item macOS hides now, although they aren't set to Hide.
    private(set) var bundles: Set<String> = []
    /// Whether the last settled read without an assertion showed a Control Center icon that macOS
    /// hides whenever Ice hides anything (see ``MenuBarItem/isHiddenByMacOSWhileHiding(identifier:)``).
    private(set) var hasControlCenterIconsMacOSHides = false
    /// Apps whose item went missing under an assertion, not yet seen back without one. Hiding
    /// pauses for them so the next read can tell.
    private(set) var suspects: [String: Process] = [:]
    /// Processes ruled out, or forgotten from Settings: never suspected again while they run.
    private(set) var cleared: Set<Process> = []
    /// When a settled read without an assertion last saw each settled, running process: its
    /// icon, if any, had its chance to show then.
    private var seenSettledWithoutAssertion: [Process: ContinuousClock.Instant] = [:]
    /// How many newcomer checks each running process has had.
    private var newcomerChecks: [Process: Int] = [:]
    /// Settled reads in a row, while Ice held no assertion, in which a learned app's running,
    /// settled process had no item.
    private var misses: [String: Int] = [:]

    /// Asks for a new baseline before Ice hides again: at launch, on wake, after a failed read.
    mutating func requireBaseline() {
        hasBaseline = false
    }

    /// Rules a process out, so it is never suspected again while it runs (Forget in Settings).
    mutating func clear(_ process: Process) {
        cleared.insert(process)
        suspects = suspects.filter { $0.value != process }
    }

    /// The least time between two newcomer checks: each shows every hidden item for a moment.
    static let newcomerCooldown: Duration = .seconds(5 * 60)
    /// The least time before a new process of a checked app is checked, so an agent that
    /// relaunches every hour doesn't bring a check every hour.
    static let bundleCooldown: Duration = .seconds(24 * 60 * 60)
    /// How long a process seen without its icon waits before it is checked again: an app can
    /// put its icon up later (after a sign-in, or when the user turns it on).
    static let recheckDelay: Duration = .seconds(30 * 60)
    /// The most newcomer checks one process gets, so a helper that never makes an icon stops
    /// costing them.
    static let maxChecksPerProcess = 3
    /// When the last newcomer check asked for a baseline.
    private var lastNewcomerCheck: ContinuousClock.Instant?
    /// When each app was last checked as a newcomer.
    private var newcomerBundlesChecked: [String: ContinuousClock.Instant] = [:]

    /// Asks for a new baseline when one of `candidates` (settled processes with no icon on
    /// screen that could own one macOS hides, each with its bundle) needs a look without an
    /// assertion: a process no such read has seen settled, once its app's ``bundleCooldown``
    /// is over, or one checked here and seen ``recheckDelay`` ago or more, up to
    /// ``maxChecksPerProcess`` checks. A process a read saw settled but never checked here is
    /// no newcomer: its icon had its chance in that read.
    /// One check covers every candidate waiting, at most one per ``newcomerCooldown``. `now`
    /// is monotonic, so a change to the Mac's clock moves no limit. Returns whether it asked.
    /// Without a baseline the next one checks them anyway.
    mutating func checkNewcomers(_ candidates: [Process: String], now: ContinuousClock.Instant) -> Bool {
        guard hasBaseline else {
            return false
        }
        let waiting = candidates.filter { process, bundle in
            guard !cleared.contains(process), newcomerChecks[process, default: 0] < Self.maxChecksPerProcess else {
                return false
            }
            // Only a process that was itself checked retries after the recheck delay. One that a
            // baseline saw settled without checking it (at launch, after a wake, for another
            // app) had its icon's chance then: it is no newcomer.
            if let seen = seenSettledWithoutAssertion[process] {
                return newcomerChecks[process, default: 0] > 0 && now - seen >= Self.recheckDelay
            }
            return newcomerBundlesChecked[bundle].map { now - $0 >= Self.bundleCooldown } ?? true
        }
        guard !waiting.isEmpty else {
            return false
        }
        if let lastNewcomerCheck, now - lastNewcomerCheck < Self.newcomerCooldown {
            return false
        }
        lastNewcomerCheck = now
        for (process, bundle) in waiting {
            newcomerBundlesChecked[bundle] = now
            newcomerChecks[process, default: 0] += 1
        }
        hasBaseline = false
        return true
    }

    /// Gives up on the suspects that no read could check in time: they are cleared, so their
    /// pause ends and doesn't come back for those processes.
    mutating func dropSuspects() {
        cleared.formUnion(suspects.values)
        suspects = [:]
    }

    /// Lets go of the suspects no pause can check: those set to Hide, or all while the pause is
    /// off. They aren't cleared, so they can be suspected again. Returns whether it let any go.
    mutating func letGoOfSuspects(hidden: Set<String>, pausesForSuspects: Bool) -> Bool {
        let before = suspects.count
        suspects = suspects.filter { pausesForSuspects && !hidden.contains("bundle:\($0.key)") }
        return suspects.count != before
    }

    /// Records one read and returns what it proves.
    mutating func record(_ observation: Observation) -> Verdict {
        // A process that quit or was replaced is no longer under suspicion, nor ruled out.
        let alive = observation.alive ?? Set(observation.runningAfter.values)
        suspects = suspects.filter { alive.contains($0.value) }
        _ = letGoOfSuspects(hidden: observation.hidden, pausesForSuspects: observation.pausesForSuspects)
        cleared = cleared.intersection(alive)
        seenSettledWithoutAssertion = seenSettledWithoutAssertion.filter { alive.contains($0.key) }
        newcomerChecks = newcomerChecks.filter { alive.contains($0.key) }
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
        steady: [String: Process],
        hiddenBundles: Set<String>
    ) -> Verdict {
        hasBaseline = true
        for process in observation.settled.intersection(observation.alive ?? Set(observation.runningAfter.values)) {
            seenSettledWithoutAssertion[process] = observation.at
        }
        seenWithoutAssertion = steady.filter { observation.onScreen[$0.key] == $0.value.pid }
        hasControlCenterIconsMacOSHides = observation.identifiers.contains(where: MenuBarItem.isHiddenByMacOSWhileHiding)
        bundles = []
        var verdict = Verdict()
        for (bundle, process) in suspects where steady[bundle] == process {
            if observation.onScreen[bundle] == process.pid {
                verdict.learn[bundle] = process
            } else {
                cleared.insert(process)
            }
            suspects[bundle] = nil
        }
        // A learned app whose item stays away even with no assertion gains nothing from the
        // pause (it turned its icon off, say): forget it after two such reads in a row.
        for bundle in observation.learned.subtracting(hiddenBundles) {
            guard
                let process = steady[bundle], observation.settled.contains(process),
                observation.onScreen[bundle] != process.pid
            else {
                misses[bundle] = nil
                continue
            }
            misses[bundle, default: 0] += 1
            if misses[bundle, default: 0] >= 2 {
                verdict.forget.insert(bundle)
                misses[bundle] = nil
                cleared.insert(process)
            }
        }
        return verdict
    }

    private mutating func recordUnderAssertion(
        _ observation: Observation,
        allowed: Set<String>,
        steady: [String: Process],
        hiddenBundles: Set<String>
    ) -> Verdict {
        misses = [:]
        // Still running as the same process, allowed by this assertion, not set to Hide, and gone.
        let missing = seenWithoutAssertion.filter { bundle, process in
            steady[bundle] == process && allowed.contains(bundle) && !hiddenBundles.contains(bundle)
                && observation.onScreen[bundle] == nil && !Self.isIce(bundle, pid: process.pid)
        }
        bundles = Set(missing.keys)
        if observation.pausesForSuspects {
            for (bundle, process) in missing where !cleared.contains(process) && !observation.learned.contains(bundle) {
                suspects[bundle] = process
            }
        }
        // Shown under an assertion: macOS matches this app now (a notarized update, say).
        var verdict = Verdict()
        verdict.forget = observation.learned.filter { bundle in
            observation.onScreen[bundle].map { steady[bundle]?.pid == $0 } ?? false
        }
        return verdict
    }

    /// Whether `bundle` (or `pid`) is Ice itself, any build. Ice never learns itself: a build
    /// macOS keys by name (a self-signed Debug build, say) would otherwise pause its own hiding
    /// for as long as it runs.
    static func isIce(_ bundle: String, pid: Int32? = nil) -> Bool {
        Constants.isIceBundleID(bundle) || bundle == Bundle.main.bundleIdentifier
            || pid == ProcessInfo.processInfo.processIdentifier
    }

    /// The ids of the items macOS hides now (see ``MenuBarItem/id``).
    var itemIDs: Set<String> {
        Set(bundles.map { "bundle:\($0)" })
    }
}
