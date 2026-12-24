//
//  MenuBarController.swift
//  Ice
//

import AppKit
import Combine
import DragonKit
import OSLog
import Security

/// What ``MenuBarController`` asks of the system, so tests can stand in for MenuBarAgent.
struct MenuBarAgentClient {
    struct Snapshot: Sendable {
        var rows: [[String: String]]
        /// Whether the read covered the whole tree (see `ICEMenuBarAgentSnapshot`).
        var isComplete: Bool
        var reason: String?
        /// Whether an incomplete read failed only for reasons that can pass by themselves (a
        /// failed or timed-out attribute read, an app that quit mid-walk).
        var mayBeTransient = false
    }

    var isAvailable: () -> Bool
    var isTrusted: () -> Bool
    /// Reads the items on screen. It should give up at `deadline`; the controller stops waiting
    /// for it then either way.
    var snapshot: @Sendable (_ deadline: ContinuousClock.Instant) -> Snapshot
    var activate: (_ systemItems: [Int], _ bundles: [String], _ completion: @escaping (Error?) -> Void) -> AnyObject?
    var invalidate: (AnyObject?) -> Void
    /// Finds and presses an item (see `ICEMenuBarAgentPress`), unless `deadline` passes or
    /// `isCancelled` says so first. Returns its owner's pid, or 0.
    var press: @Sendable (
        _ bundle: String?, _ identifiers: [String], _ deadline: ContinuousClock.Instant, _ isCancelled: () -> Bool
    ) -> pid_t = { bundle, identifiers, deadline, isCancelled in
        ICEMenuBarAgentPress(bundle, identifiers, MenuBarAgentClient.bridgeTime(deadline), isCancelled)
    }
    /// How long items take to come and go after the assertion changes. They do within about
    /// 65 ms; a second leaves a wide margin.
    var settleTime: Duration = .seconds(1)
    /// The pause before each read a recheck makes (see ``MenuBarController``).
    var recheckDelay: Duration = .milliseconds(1500)
    /// How long hiding waits after a second failed read in a row while it hid (doubling after).
    var failureBackoff: Duration = .seconds(15)
    /// The clock that wait runs on, so a test can move it.
    var backoffNow: () -> ContinuousClock.Instant = { .now }
    /// The pause before each retry of a read that failed while Ice hid. A quit app's item stays
    /// in MenuBarAgent's tree for about 0.4 s (seen on 27.3.1), so the retries must span that.
    var readRetryDelay: Duration = .milliseconds(250)
    /// How long a read and its retries may take in all before hiding fails open, a hung read
    /// included. An ordinary read takes a few milliseconds.
    var readWindow: Duration = .seconds(1)
    /// Whether to install the Notification Center bridge's event tap.
    var installsEventTap = true
    /// The cameras (see ``CameraMonitor``).
    var camera: CameraHardware = .live
    /// The running apps.
    var runningApps: @Sendable () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications }
    /// The running apps without a Dock icon that aren't Apple's, as menu bar apps and their helpers
    /// are: the newcomers the check in ``MenuBarController/refresh()`` looks at.
    var appsWithoutDockIcon: @Sendable () -> [BackgroundApp] = {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .accessory, let bundle = app.bundleIdentifier, !bundle.hasPrefix("com.apple.") else {
                return nil
            }
            return BackgroundApp(
                bundle: bundle,
                process: MacOSHiddenApps.Process(pid: app.processIdentifier, launched: app.launchDate)
            )
        }
    }

    struct BackgroundApp: Sendable {
        var bundle: String
        var process: MacOSHiddenApps.Process
    }

    /// `instant` on the bridge's clock. That clock is read first, so a delay in between can only
    /// make a deadline earlier.
    static func bridgeTime(_ instant: ContinuousClock.Instant) -> TimeInterval {
        let now = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / TimeInterval(NSEC_PER_SEC)
        return now + (instant - .now) / .seconds(1)
    }

    static let live = MenuBarAgentClient(
        isAvailable: { ICEMenuBarAgentAvailable() },
        isTrusted: { AXIsProcessTrusted() },
        snapshot: { deadline in
            var isComplete: ObjCBool = false
            var mayBeTransient: ObjCBool = false
            var reason: NSString?
            let rows = ICEMenuBarAgentSnapshot(bridgeTime(deadline), &isComplete, &mayBeTransient, &reason)
            return Snapshot(
                rows: rows,
                isComplete: isComplete.boolValue,
                reason: reason as String?,
                mayBeTransient: mayBeTransient.boolValue
            )
        },
        activate: { systemItems, bundles, completion in
            ICEMenuBarAgentActivate(systemItems.map { NSNumber(value: $0) }, bundles, completion) as AnyObject?
        },
        invalidate: { ICEMenuBarAgentInvalidate($0) }
    )
}

/// Discovers the menu bar's items and hides the hidden ones.
///
/// Discovery walks MenuBarAgent's accessibility tree. Hiding holds one runtime-loaded
/// `MenuBarClientCore` assessment-mode assertion whose configuration allows everything except
/// the hidden items (see ``HidingPolicy``). Every failure fails open: the assertion is released
/// and everything shows, so a private-API change can never strand an item.
///
/// Hiding starts only after a baseline (see ``MacOSHiddenApps/hasBaseline``): a complete read
/// with no assertion, at launch, after wake and after a failed read. Until then, and while a
/// suspect waits to be checked, ``scheduleRecheck()`` reads again a few times.
@MainActor
@Observable
final class MenuBarController {
    /// Why hiding is off right now, or nil when it works.
    private(set) var errorMessage: String?

    /// Whether hiding is paused because a camera is in use (see ``CameraMonitor``).
    private(set) var isPausedForCamera = false

    @ObservationIgnored private let model: SettingsModel
    @ObservationIgnored private let client: MenuBarAgentClient
    /// How many reads one recheck makes before it gives up.
    static let maxRechecks = 4
    /// How many times a read that failed while Ice hid is tried again before hiding fails open.
    static let maxReadRetries = 3
    /// How many reads may be under way at once: the current one, and one that hung before it.
    static let maxReadsInFlight = 2
    /// How many presses may be under way at once, hung ones included: they share a queue with the
    /// reads and must leave it threads. More than for reads, so a few hung ones don't stop the next click.
    static let maxPressesInFlight = 4
    /// How long past its deadline a press may still answer. One that began in time takes 0.25 s to
    /// return once the menu is open (see `ICERealPress`). This limits the wait, not the answer: while
    /// the main actor is busy, one that comes later still counts, on purpose. The press began before
    /// its deadline, so the item's menu may be open, and dropping the answer would hide the item
    /// under it.
    static let pressAnswerGrace: Duration = .milliseconds(500)
    @ObservationIgnored private var assertion: AnyObject?
    @ObservationIgnored private var pendingAssertion: AnyObject?
    @ObservationIgnored private var configuration: HidingPolicy.Configuration?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activationTimeout: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    /// Reads and presses that haven't returned yet, those given up on included.
    @ObservationIgnored private let readsInFlight = InFlight(limit: maxReadsInFlight)
    @ObservationIgnored private let pressesInFlight = InFlight(limit: maxPressesInFlight)
    /// The hidden item shown while what it opened is open, from the Ice Bar.
    @ObservationIgnored private var revealing: String?
    /// Whether the Ice Bar is open (set by the app delegate): a newcomer check waits until it
    /// closes, since it would show every hidden item under the open bar.
    @ObservationIgnored var isIceBarOpen: @MainActor () -> Bool = { false }
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// Stands in for MenuBarAgent's press in tests: the owner's pid, or 0 if the item isn't
    /// found. Nil presses the real item.
    @ObservationIgnored var revealPress: ((MenuBarItem) -> pid_t)?
    /// Stands in for the window list in tests (see ``windows(onScreenOnly:)``). Nil reads the
    /// real windows.
    @ObservationIgnored var revealWindows: ((_ onScreenOnly: Bool) -> [RevealHold.Window])?
    /// Active Space changes seen, so a reveal's wait can tell one happened (see ``RevealHold``).
    @ObservationIgnored private var spaceChanges = 0
    @ObservationIgnored private var macOSHiddenApps = MacOSHiddenApps()
    /// When the assertion last took effect or went away, so a read can wait for items to settle.
    @ObservationIgnored private var hidingChangedAt = ContinuousClock.now
    /// Each running process's build (see ``build(of:)``), by pid.
    @ObservationIgnored private var builds: [pid_t: String] = [:]
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private var shownRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var arrangeTask: Task<Void, Never>?
    @ObservationIgnored private var arrangeGeneration = 0
    @ObservationIgnored private var isArranging = false
    @ObservationIgnored private var hiddenOverride: Set<String>?
    static let iceItemID = "ice"
    static let spacerFramePrefix = MenuBarSpacer.itemIDPrefix
    @ObservationIgnored private var firstHidingReadTask: Task<Void, Never>?
    /// From launch, a check cut short or a newcomer check, until a settled read has seen Ice hide
    /// (see ``scheduleFirstHidingRead()``).
    @ObservationIgnored private var needsFirstHidingRead = false
    /// Between willSleep and didWake: nothing may take an assertion.
    @ObservationIgnored private var isSuspendedForSleep = false
    /// After ``quit()``: for good.
    @ObservationIgnored private var isStopped = false
    /// Failed reads in a row. Past one recheck's worth, only the 15 s timer reads again (a
    /// locked screen fails every read).
    @ObservationIgnored private var failedReads = 0
    /// Failed reads in a row taken while Ice hid. From the second, hiding waits until
    /// `hideNotBefore`, longer each time.
    @ObservationIgnored private var failuresWhileHiding = 0
    @ObservationIgnored private var hideNotBefore: ContinuousClock.Instant?
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private let logger = Logger(category: "MenuBar")
    @ObservationIgnored private let camera: CameraMonitor

    // Notification Center bridge state. See the extension at the end of this file.
    @ObservationIgnored fileprivate var isSuspendedForNotificationCenter = false
    @ObservationIgnored fileprivate var notificationCenterTap: CFMachPort?
    @ObservationIgnored fileprivate var notificationCenterWatch: Task<Void, Never>?

    init(model: SettingsModel, client: MenuBarAgentClient = .live) {
        self.model = model
        self.client = client
        camera = CameraMonitor(hardware: client.camera)
    }

    func start() {
        model.onHiddenChange = { [weak self] in
            self?.synchronize()
            self?.scheduleShownRefresh()
        }
        needsFirstHidingRead = true
        camera.onChange = { [weak self] in self?.synchronize() }
        camera.start()
        NSWorkspace.shared.publisher(for: \.runningApplications)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.synchronize()
                Task { await self?.refresh() }
            }
            .store(in: &cancellables)
        Timer.publish(every: 15, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in Task { await self?.refresh() } }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in self?.sleep() }
            .store(in: &cancellables)
        // A Space change only counts, for a reveal's wait: assertions keep hiding across Spaces,
        // and re-taking them there would flash every hidden item.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.spaceChanges += 1 }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.wake() }
            .store(in: &cancellables)
        Task { await refresh() }
    }

    /// Before sleep: releases the assertion and keeps every path from taking it again until
    /// ``wake()``. Set first, so a refresh in flight can't.
    func sleep() {
        isSuspendedForSleep = true
        camera.stop()
        cancelRecheck()
        arrangeGeneration += 1
        arrangeTask?.cancel()
        arrangeTask = nil
        isArranging = false
        hiddenOverride = nil
        endReveal()
        restore()
    }

    /// After wake: hiding waits for a new baseline, as at launch.
    func wake() {
        guard !isStopped else {
            return
        }
        isSuspendedForSleep = false
        macOSHiddenApps.requireBaseline()
        restore()
        // From unknown (in use) until the cameras are read again.
        camera.start()
        // A just-shown row still pending after sleep is reconciled by this read or the 15 s timer's.
        Task { await refresh() }
    }

    /// On quit, for good: nothing may stay hidden, nothing observed or scheduled runs on, and a
    /// refresh in flight stops at its await.
    func quit() {
        isStopped = true
        cancellables.removeAll()
        camera.stop()
        cancelRecheck()
        arrangeGeneration += 1
        arrangeTask?.cancel()
        arrangeTask = nil
        isArranging = false
        hiddenOverride = nil
        endReveal()
        restore()
    }

    func arrange(_ change: ProfileOrderChange) {
        guard model.settings.allowsMenuBarReordering else {
            return
        }
        guard !isHalted, client.isAvailable(), client.isTrusted() else {
            return
        }
        arrangeGeneration += 1
        let generation = arrangeGeneration
        arrangeTask?.cancel()
        isArranging = true
        arrangeTask = Task { [weak self] in
            await self?.arrangeItems(change, generation: generation)
        }
    }

    private func arrangeItems(_ change: ProfileOrderChange, generation: Int) async {
        let wasActive = NSApp.isActive
        isArranging = true
        hiddenOverride = change.oldHidden.intersection(change.newHidden)
        defer {
            if generation == arrangeGeneration {
                hiddenOverride = nil
                isArranging = false
                synchronize()
                if wasActive, !isHalted {
                    NSApp.activate()
                }
            }
        }
        synchronize(force: true)
        if change.oldHidden != change.newHidden {
            for _ in 0..<50 {
                if isHidingSettled {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        var (frames, anchors) = await stableFrames()
        guard !frames.isEmpty else {
            return
        }
        let current = frames.sorted { $0.value.minX < $1.value.minX }.map(\.key)
        let spacers = Set(current.filter { $0.hasPrefix(Self.spacerFramePrefix) })
        let fixedSpacers = spacers.subtracting(change.order)
        let desired = Self.desiredOrder(current: current, order: change.order, spacers: fixedSpacers)
        let moves = MenuBarOrderPlan.moves(current: current, desired: desired, anchors: anchors.union(fixedSpacers))
        guard !moves.isEmpty else {
            return
        }
        logger.debug("Arrange current=\(current.joined(separator: "|"), privacy: .public) desired=\(desired.joined(separator: "|"), privacy: .public) anchors=\(anchors.sorted().joined(separator: "|"), privacy: .public)")
        guard model.settings.allowsMenuBarReordering else {
            return
        }
        for move in moves {
            logger.debug("Arrange move \(move.item, privacy: .public) after \(move.after ?? "-", privacy: .public) before \(move.before ?? "-", privacy: .public)")
        }
        logger.notice("Arranging menu bar with \(moves.count) move(s)")
        let screenMaxX = CGDisplayBounds(CGMainDisplayID()).maxX
        var misses = 0
        for move in moves.prefix(24) {
            guard model.settings.allowsMenuBarReordering, !Task.isCancelled else {
                return
            }
            if frames[move.item] == nil {
                (frames, _) = await currentFrames()
            }
            guard let frame = frames[move.item] else {
                continue
            }
            let after = move.after.flatMap { frames[$0] }
            let before = move.before.flatMap { frames[$0] }
            if inSlot(frame, after: after, before: before) {
                continue
            }
            guard let target = targetX(for: frame, after: after, before: before, screenMaxX: screenMaxX) else {
                continue
            }
            let y = max(4, min(24, frame.midY))
            logger.debug("Arrange drag \(move.item, privacy: .public) x=\(frame.midX) -> \(target) after=\(after?.midX ?? -1) before=\(before?.midX ?? -1)")
            guard await MenuBarItemMover.commandDrag(
                from: CGPoint(x: frame.midX, y: y),
                to: CGPoint(x: target, y: y)
            ) else {
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
            (frames, _) = await currentFrames()
            if let moved = frames[move.item],
               inSlot(moved, after: move.after.flatMap { frames[$0] }, before: move.before.flatMap { frames[$0] }) {
                logger.debug("Arrange landed \(move.item, privacy: .public) at \(moved.midX)")
                misses = 0
                continue
            }
            if let moved = frames[move.item],
               let retry = targetX(
                   for: moved,
                   after: move.after.flatMap { frames[$0] },
                   before: move.before.flatMap { frames[$0] },
                   screenMaxX: screenMaxX
               ),
               abs(retry - moved.midX) > 4 {
                guard await MenuBarItemMover.commandDrag(
                    from: CGPoint(x: moved.midX, y: y),
                    to: CGPoint(x: retry, y: y),
                    jump: true
                ) else {
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(150))
            (frames, _) = await currentFrames()
            if let moved = frames[move.item],
               inSlot(moved, after: move.after.flatMap { frames[$0] }, before: move.before.flatMap { frames[$0] }) {
                misses = 0
            } else {
                misses += 1
                if misses >= 3 {
                    break
                }
            }
        }
    }

    /// The order to move towards: `order`'s items on screen, then the rest in their current
    /// order. `spacers` are spacers `order` does not place: they keep their slots, and the
    /// other items fill the rest.
    static func desiredOrder(current: [String], order: [String], spacers: Set<String>) -> [String] {
        let onScreen = Set(current)
        var desired = order.filter { onScreen.contains($0) }
        var seen = Set(desired)
        desired += current.filter { seen.insert($0).inserted }
        guard !spacers.isEmpty else {
            return desired
        }
        var movable = desired.filter { !spacers.contains($0) }.makeIterator()
        return current.compactMap { spacers.contains($0) ? $0 : movable.next() }
    }

    private func currentFrames() async -> (frames: [String: CGRect], anchors: Set<String>) {
        let deadline = ContinuousClock.now + client.readWindow
        let snapshot = await Task.detached(priority: .utility) { [client] in client.snapshot(deadline) }.value
        guard snapshot.isComplete else {
            return ([:], [])
        }
        return Self.frames(from: snapshot.rows, hasSpacers: !model.settings.spacers.isEmpty)
    }

    /// The items on the main display, keyed by item id, with Ice's icon as ``iceItemID`` and
    /// each spacer as `spacer:<uuid>`. `hasSpacers` is the fallback for a read that names no
    /// Ice item: unreachable once the bridge identifies Ice's own items.
    static func frames(
        from rows: [[String: String]],
        hasSpacers: Bool,
        main: CGRect = CGDisplayBounds(CGMainDisplayID())
    ) -> (frames: [String: CGRect], anchors: Set<String>) {
        var frames: [String: CGRect] = [:]
        var anchors = Set<String>()
        for row in rows {
            guard let frame = frame(from: row["frame"]) else {
                continue
            }
            guard frame.midX > main.minX, frame.midX < main.maxX, frame.minY < 40 else {
                continue
            }
            if let bundle = row["bundle"], Constants.isIceBundleID(bundle) {
                if row["identifier"] == Constants.iceIconIdentifier {
                    frames[iceItemID] = frame
                } else if let identifier = row["identifier"], identifier.hasPrefix(MenuBarSpacer.autosaveNamePrefix) {
                    let id = String(identifier.dropFirst(MenuBarSpacer.autosaveNamePrefix.count))
                    frames[spacerFramePrefix + id] = frame
                } else if row["identifier"] == nil, !hasSpacers {
                    frames[iceItemID] = frame
                }
                continue
            }
            guard let item = MenuBarItem(
                bundle: row["bundle"],
                identifier: row["identifier"],
                name: row["name"] ?? ""
            ) else {
                continue
            }
            if let existing = frames[item.id], existing.minX <= frame.minX {
                continue
            }
            frames[item.id] = frame
            if let count = Int(row["count"] ?? "1"), count > 1 {
                anchors.insert(item.id)
            }
        }
        return (frames, anchors)
    }

    private func stableFrames() async -> (frames: [String: CGRect], anchors: Set<String>) {
        var previous = await currentFrames()
        var stableReads = 0
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(200))
            let next = await currentFrames()
            if framesAreStable(previous.frames, next.frames) {
                stableReads += 1
                if stableReads >= 2 {
                    return next
                }
            } else {
                stableReads = 0
            }
            previous = next
        }
        return previous
    }

    private func framesAreStable(_ before: [String: CGRect], _ after: [String: CGRect]) -> Bool {
        guard before.keys == after.keys else {
            return false
        }
        for (id, frame) in before {
            guard
                let next = after[id],
                abs(frame.minX - next.minX) < 1,
                abs(frame.minY - next.minY) < 1
            else {
                return false
            }
        }
        return true
    }

    private static func frame(from string: String?) -> CGRect? {
        guard let string else {
            return nil
        }
        let parts = string.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else {
            return nil
        }
        return CGRect(
            x: CGFloat(parts[0]),
            y: CGFloat(parts[1]),
            width: CGFloat(parts[2]),
            height: CGFloat(parts[3])
        )
    }

    private func inSlot(_ frame: CGRect, after: CGRect?, before: CGRect?) -> Bool {
        if let after, frame.midX < after.midX {
            return false
        }
        if let before, frame.midX > before.midX {
            return false
        }
        return true
    }

    private func targetX(for frame: CGRect, after: CGRect?, before: CGRect?, screenMaxX: CGFloat) -> CGFloat? {
        switch (after, before) {
        case let (left?, right?):
            return min(max((left.midX + right.midX) / 2, 200), screenMaxX - 60)
        case let (left?, nil):
            return min(left.maxX + frame.width / 2 + 2, screenMaxX - 60)
        case let (nil, right?):
            return max(right.minX - frame.width / 2 - 2, 200)
        case (nil, nil):
            return nil
        }
    }

    /// Quit, or asleep: nothing may read, hide or schedule.
    private var isHalted: Bool {
        isStopped || isSuspendedForSleep
    }

    /// Re-reads the items on screen. Hidden items are absent from the tree, which is why
    /// the settings keep hidden ids even when discovery doesn't return them.
    func refresh() async {
        guard !isRefreshing, !isHalted, !isArranging else {
            return
        }
        guard client.isAvailable() else {
            failOpen(L("app.menuBar.unavailable"))
            return
        }
        guard client.isTrusted() else {
            failOpen(L("app.menuBar.needsAccessibility"))
            return
        }
        if client.installsEventTap {
            installNotificationCenterBridgeIfNeeded()
        }
        camera.update()
        isRefreshing = true
        defer { isRefreshing = false }
        let deadline = ContinuousClock.now + client.readWindow
        var read = await readOnce(by: deadline)
        // Quit or sleep came during the read: it may not hide, learn or schedule anything.
        guard !isHalted else {
            return
        }
        var retryNote = "not retried"
        if !read.snapshot.isComplete, read.snapshot.mayBeTransient, holdsAssertion {
            // Failing open now would flash every hidden item for one slow answer (#266).
            let failed = read
            let retries: Int
            // A task of its own: canceling the caller (a shown row's follow-up) must not cut it short.
            (read, retries) = await Task { await retry(failed, by: deadline) }.value
            guard !isHalted else {
                return
            }
            if read.snapshot.isComplete {
                logger.notice("""
                    Menu bar read incomplete: \(failed.snapshot.reason ?? "unknown", privacy: .public) \
                    (retry \(retries) recovered)
                    """)
            } else if !holdsAssertion, model.settings.hidden.isEmpty {
                // Show All came meanwhile: nothing to release or to hide again. The next item
                // set to Hide waits for a baseline, as after any failed read.
                macOSHiddenApps.requireBaseline()
                return
            }
            retryNote = "\(retries) retries did not recover"
        }
        let snapshot = read.snapshot
        let hidingBefore = read.hidingBefore
        let runningApps = client.runningApps()
        // Only a read taken under one unchanged assertion state says what that state shows.
        let unchanged = read.stateBefore == assertionState
        let suspectsBefore = macOSHiddenApps.suspects
        let verdict = macOSHiddenApps.record(MacOSHiddenApps.Observation(
            onScreen: Self.onScreenPIDs(snapshot.rows),
            identifiers: Set(snapshot.rows.compactMap { $0["identifier"] }),
            isComplete: snapshot.isComplete,
            hiding: unchanged ? hidingBefore : .unsettled,
            runningBefore: read.runningBefore,
            runningAfter: Self.runningProcesses(runningApps),
            alive: Set(runningApps.map(Self.process)),
            hidden: model.settings.hidden,
            pausesForSuspects: model.settings.pausesHidingForAppsMacOSHides,
            learned: Set(model.settings.rememberedAppsMacOSHides.keys),
            settled: Self.settledProcesses(runningApps)
        ))
        guard snapshot.isComplete else {
            // No evidence, and no discovery either: the last good list stays. Fail open until a
            // complete read without an assertion (synchronize() releases it and rechecks).
            logger.notice("""
                Menu bar read incomplete: \(snapshot.reason ?? "unknown", privacy: .public) \
                (\(retryNote, privacy: .public))
                """)
            // Only a read that began and ended under one held assertion says hiding breaks
            // reads; one that overlapped a change (an app launch, a new hidden item) doesn't
            // count toward the back-off. Either way synchronize() releases below.
            recordFailedRead(whileHiding: unchanged && holdsAssertion)
            macOSHiddenApps.requireBaseline()
            synchronize()
            return
        }
        failedReads = 0
        if unchanged, case .confirmed = hidingBefore {
            needsFirstHidingRead = false
            // Hiding works again: the next failure counts as a one-off.
            failuresWhileHiding = 0
            hideNotBefore = nil
        }
        if !verdict.learn.isEmpty || !verdict.forget.isEmpty {
            var learned: [String: String] = [:]
            for (bundle, process) in verdict.learn {
                if let app = runningApps.first(where: { $0.processIdentifier == process.pid }) {
                    learned[bundle] = build(of: app)
                }
            }
            model.recordAppsMacOSHides(learned: learned, forgotten: verdict.forget)
        }
        if macOSHiddenApps.suspects != suspectsBefore, !macOSHiddenApps.suspects.isEmpty {
            scheduleRecheck()
        }
        // An app that started while Ice hid: macOS drops a name-keyed icon as soon as it is made,
        // so only a read without the assertion can show it. synchronize() below then releases
        // the assertion and rechecks (#195). Never while an item is revealed or the Ice Bar is
        // open: the check waits for the next read after.
        if unchanged, case .confirmed = hidingBefore, revealing == nil, !isIceBarOpen(),
           macOSHiddenApps.checkNewcomers(newcomerCandidates(onScreen: Self.onScreenPIDs(snapshot.rows)), now: .now) {
            logger.notice("A menu bar app started while hiding: checking it without hiding")
            // Once Ice hides again, a read tells whether macOS removes its icon.
            needsFirstHidingRead = true
        }
        let discovered = snapshot.rows.compactMap { row in
            MenuBarItem(bundle: row["bundle"], identifier: row["identifier"], name: row["name"] ?? "")
        }
        model.update(
            discovered: discovered,
            // A read under a changing assertion may still hide the item just shown, so it
            // settles no pending row (shown ids are all stamped above 0).
            readMark: unchanged && !isUnsettled(hidingBefore) ? read.showMark : 0,
            hiddenByMacOS: macOSHiddenApps.itemIDs,
            controlCenterIconsHiddenByMacOS: macOSHiddenApps.hasControlCenterIconsMacOSHides
        )
        synchronize()
    }

    /// One read, and what held when it began.
    private struct Read {
        var snapshot: MenuBarAgentClient.Snapshot
        var hidingBefore: MacOSHiddenApps.Hiding
        var showMark: Int
        var stateBefore: AssertionState
        var runningBefore: [String: MacOSHiddenApps.Process]
    }

    /// Changes whenever the assertion is taken, confirmed or released.
    private struct AssertionState: Equatable {
        var generation: Int
        var isSettled: Bool
        var changedAt: ContinuousClock.Instant
    }

    private var assertionState: AssertionState {
        AssertionState(generation: generation, isSettled: pendingAssertion == nil, changedAt: hidingChangedAt)
    }

    /// Whether Ice hides anything now, or is about to.
    private var holdsAssertion: Bool {
        assertion != nil || pendingAssertion != nil
    }

    /// Counts work that may hang, so that only so much of it is ever under way.
    private struct InFlight: Sendable {
        let limit: Int
        private let count = OSAllocatedUnfairLock(initialState: 0)

        init(limit: Int) {
            self.limit = limit
        }

        /// Whether one more may start. If so, call ``end()`` when it returns.
        func begin() -> Bool {
            count.withLock { count in
                guard count < limit else {
                    return false
                }
                count += 1
                return true
            }
        }

        func end() {
            count.withLock { $0 -= 1 }
        }
    }

    /// Reads once, incomplete at `deadline`: only the window list has a short timeout, so a read
    /// can hang for longer. Then, and while ``maxReadsInFlight`` earlier ones still hang, it is a
    /// failed read.
    private func readOnce(by deadline: ContinuousClock.Instant) async -> Read {
        let hidingBefore = currentHiding
        let showMark = model.showMark
        let stateBefore = assertionState
        let runningBefore = Self.runningProcesses(client.runningApps())
        var snapshot: MenuBarAgentClient.Snapshot?
        var reason = "no answer in time"
        if readsInFlight.begin() {
            let work: @Sendable () -> MenuBarAgentClient.Snapshot? = { [client, readsInFlight] in
                let snapshot = client.snapshot(deadline)
                readsInFlight.end()
                // The timeout runs on the main actor, so while that is busy a late read answers first.
                return ContinuousClock.now < deadline ? snapshot : nil
            }
            // A task of its own, so that canceling the caller (a shown row's follow-up) doesn't end the wait.
            snapshot = await Task { await Self.answer(by: deadline, of: work) }.value
        } else {
            reason = "earlier reads still hang"
        }
        return Read(
            snapshot: snapshot ?? MenuBarAgentClient.Snapshot(
                rows: [], isComplete: false, reason: reason, mayBeTransient: true
            ),
            hidingBefore: hidingBefore,
            showMark: showMark,
            stateBefore: stateBefore,
            runningBefore: runningBefore
        )
    }

    /// Runs `work`, which may block, and waits for its answer until `deadline` or until the caller
    /// is canceled: nil then, and a later answer is dropped.
    private static func answer<Answer: Sendable>(
        by deadline: ContinuousClock.Instant,
        of work: @escaping @Sendable () -> Answer?
    ) async -> Answer? {
        let (answers, answer) = AsyncStream.makeStream(of: Answer?.self)
        // Off Swift's few shared threads, and the deadline stays on the main actor: work that
        // hangs can't hold up either.
        DispatchQueue.global(qos: .userInitiated).async { answer.yield(work()) }
        let timeout = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            answer.yield(nil)
        }
        defer { timeout.cancel() }
        return await answers.first { _ in true } ?? nil
    }

    /// Reads again after `failed`, up to ``maxReadRetries`` times and until `deadline`, until a
    /// read is complete or fails for a reason that can't pass. Stops as soon as nothing is held
    /// any more (Show All, sleep, quit, a pause). Returns the last read and how many retries
    /// began; it changes nothing itself.
    private func retry(_ failed: Read, by deadline: ContinuousClock.Instant) async -> (read: Read, retries: Int) {
        var last = failed
        for retry in 1...Self.maxReadRetries {
            try? await Task.sleep(until: min(.now + client.readRetryDelay, deadline), clock: .continuous)
            guard !isHalted, holdsAssertion, ContinuousClock.now < deadline else {
                return (last, retry - 1)
            }
            last = await readOnce(by: deadline)
            if last.snapshot.isComplete || !last.snapshot.mayBeTransient {
                return (last, retry)
            }
        }
        return (last, Self.maxReadRetries)
    }

    /// Brings the assertion in line with the hidden items.
    func synchronize(force: Bool = false) {
        letGoOfUncheckableSuspects()
        // Notification Center is open; the bridge re-synchronizes when it closes. Asleep: wake
        // re-synchronizes through refresh().
        // Every early exit clears the pause notes: no pause is why items show then.
        guard !isSuspendedForNotificationCenter, !isHalted, force || !isArranging else {
            setPauses(.none)
            return
        }
        guard client.isAvailable() else {
            failOpen(L("app.menuBar.unavailable"))
            return
        }
        guard client.isTrusted() else {
            failOpen(L("app.menuBar.needsAccessibility"))
            return
        }
        // No hiding before a baseline: an affected app already running must be seen first.
        guard macOSHiddenApps.hasBaseline else {
            setPauses(.none)
            apply(nil)
            scheduleRecheck()
            return
        }
        // Reads keep failing while Ice hides: wait before hiding again (the 15 s timer's read
        // retries) rather than hide and show every poll.
        if let hideNotBefore, client.backoffNow() < hideNotBefore {
            setPauses(.none)
            apply(nil)
            return
        }
        let runningApps = client.runningApps()
        let running = Set(runningApps.compactMap(\.bundleIdentifier))
        let suspects = Set(macOSHiddenApps.suspects.keys)
        let builds = runningBuilds(
            of: Set(model.settings.rememberedAppsMacOSHides.keys).union(suspects),
            in: runningApps
        )
        // Evidence about another build says nothing about this one. Forgetting it changes the
        // settings, which synchronizes again.
        let stale = model.settings.staleAppsMacOSHides(runningBuilds: builds)
        guard stale.isEmpty else {
            setPauses(.none)
            model.recordAppsMacOSHides(learned: [:], forgotten: stale)
            return
        }
        let pausingFor = model.settings.appsThatPauseHiding(runningBuilds: builds, suspects: suspects)
        let hidden = hiddenOverride ?? model.settings.hidden
        // Paused, or nothing would hide without the reveal (Show All): the item shows anyway, so
        // its hold ends and its wait stops polling. A press still pending goes ahead: the click
        // still opens the item.
        if revealing != nil, HidingPolicy.configuration(
            hidden: hidden,
            runningBundles: running,
            pausingFor: pausingFor,
            cameraInUse: camera.isCameraInUse
        ) == nil {
            revealing = nil
        }
        let decision = HidingPolicy.decision(
            hidden: hidden,
            runningBundles: running,
            revealing: revealing,
            pausingFor: pausingFor,
            cameraInUse: camera.isCameraInUse
        )
        setPauses(decision)
        apply(decision.configuration)
    }

    /// Lets a suspect go the moment it is set to Hide or the pause is turned off: waiting for the
    /// next read, a quick switch back would go unseen and use up the rechecks. With no suspect left,
    /// a later check gets all its rechecks again. Hiding is read once it has settled.
    private func letGoOfUncheckableSuspects() {
        guard macOSHiddenApps.letGoOfSuspects(
            hidden: model.settings.hidden,
            pausesForSuspects: model.settings.pausesHidingForAppsMacOSHides
        ) else {
            return
        }
        // All suspects share the rechecks: they go on while one remains, to end its pause.
        if macOSHiddenApps.suspects.isEmpty {
            recheckTask?.cancel()
            recheckTask = nil
        }
        needsFirstHidingRead = true
    }

    /// Shows why hiding is paused, from the decision that paused it.
    private func setPauses(_ decision: HidingPolicy.Decision) {
        model.setPausedFor(decision.pausedForApps)
        if isPausedForCamera != decision.pausedForCamera {
            isPausedForCamera = decision.pausedForCamera
        }
    }

    /// Forgets that macOS drops `item`'s icon (Forget in Settings): hiding resumes, and the
    /// running process is never suspected again.
    func forget(_ item: MenuBarItem) {
        guard let bundle = item.bundleIdentifier else {
            return
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
            macOSHiddenApps.clear(Self.process(app))
        }
        model.forgetAppMacOSHides(bundle)
        synchronize()
    }

    // MARK: Apps macOS hides

    /// What Ice held during a read that starts now (see ``MacOSHiddenApps/Hiding``).
    private var currentHiding: MacOSHiddenApps.Hiding {
        guard ContinuousClock.now - hidingChangedAt >= client.settleTime, pendingAssertion == nil else {
            return .unsettled
        }
        guard assertion != nil else {
            return .nothing
        }
        guard let configuration else {
            return .unsettled
        }
        return .confirmed(allowed: Set(configuration.bundles))
    }

    /// Whether something waits on a complete read: a baseline before hiding, or a suspect
    /// whose pause should be short.
    private var needsRecheck: Bool {
        !macOSHiddenApps.hasBaseline || !macOSHiddenApps.suspects.isEmpty
    }

    /// Reads again soon, up to ``maxRechecks`` times, `client.recheckDelay` apart, until nothing
    /// waits on a read. A read that couldn't run (another refresh in flight) or came back
    /// incomplete counts as one. Out of tries, the suspects are dropped so their pause ends;
    /// a missing baseline keeps hiding off (fail open) until the 15 s timer's read. Sleep and
    /// quit cancel it.
    private func scheduleRecheck() {
        guard recheckTask == nil, !isHalted, failedReads <= Self.maxRechecks else {
            return
        }
        let delay = client.recheckDelay
        recheckTask = Task { [weak self] in
            for _ in 0..<Self.maxRechecks {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, !self.isHalted else {
                    return
                }
                await self.refresh()
                if !self.needsRecheck {
                    break
                }
            }
            guard !Task.isCancelled, let self else {
                return
            }
            self.recheckTask = nil
            if !self.macOSHiddenApps.suspects.isEmpty {
                self.macOSHiddenApps.dropSuspects()
                self.synchronize()
            }
        }
    }

    /// Counts a failed read. A one-off failure while hiding recovers at once (the recheck's
    /// next complete read hides again); from the second in a row, hiding waits
    /// `client.failureBackoff`, doubling each time, at most five minutes.
    private func recordFailedRead(whileHiding: Bool) {
        failedReads += 1
        guard whileHiding else {
            return
        }
        failuresWhileHiding += 1
        guard failuresWhileHiding >= 2 else {
            return
        }
        let doublings = min(failuresWhileHiding - 2, 5)
        let wait = min(client.failureBackoff * (1 << doublings), .seconds(300))
        hideNotBefore = client.backoffNow() + wait
    }

    /// Whether hiding has settled: no assertion pending, and the last change `settleTime` ago.
    var isHidingSettled: Bool {
        !isUnsettled(currentHiding)
    }

    private func isUnsettled(_ hiding: MacOSHiddenApps.Hiding) -> Bool {
        if case .unsettled = hiding {
            return true
        }
        return false
    }

    /// After an item is set to Show, waits until hiding has settled (the replacement assertion
    /// active and ``MenuBarAgentClient/settleTime`` past) and no other read is in flight, then
    /// reads so Settings reconciles its row, which stays listed meanwhile. A read that was
    /// incomplete or overlapped a change leaves the row pending and is tried again, up to
    /// ``maxRechecks`` reads. An attempt that waits out its deadline gives up without reading:
    /// the 15 s timer's read reconciles the row instead.
    private func scheduleShownRefresh() {
        guard model.hasPendingShown, !isHalted else {
            return
        }
        shownRefreshTask?.cancel()
        shownRefreshTask = Task { [weak self] in
            for _ in 0..<Self.maxRechecks {
                // Bounded: an activation that never confirms times out at 5 s and fails open.
                var ready = false
                for _ in 0..<120 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, let self, !self.isHalted, self.model.hasPendingShown else {
                        return
                    }
                    if !self.isRefreshing, !self.isUnsettled(self.currentHiding) {
                        ready = true
                        break
                    }
                }
                // No await between the check above and refresh(), so it starts the read.
                guard ready, let self else {
                    return
                }
                await self.refresh()
                guard !Task.isCancelled, self.model.hasPendingShown else {
                    return
                }
            }
        }
    }

    /// Once the first hiding after launch, a check cut short or a newcomer check has settled, reads:
    /// an app whose icon macOS removes is missing from then on, and would stay so until the 15 s timer's
    /// read. While another read is in flight, ``refresh()`` does nothing, so it is tried again, up to
    /// ``maxRechecks`` times. A change meanwhile settles later, and its confirmation starts this over.
    private func scheduleFirstHidingRead() {
        guard needsFirstHidingRead, !isHalted else {
            return
        }
        firstHidingReadTask?.cancel()
        let delay = max(client.settleTime, .milliseconds(50))
        firstHidingReadTask = Task { [weak self] in
            for _ in 0..<Self.maxRechecks {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.needsFirstHidingRead, self.holdsAssertion else {
                    return
                }
                await self.refresh()
            }
        }
    }

    private func cancelRecheck() {
        firstHidingReadTask?.cancel()
        firstHidingReadTask = nil
        shownRefreshTask?.cancel()
        shownRefreshTask = nil
        recheckTask?.cancel()
        recheckTask = nil
    }

    private static func process(_ app: NSRunningApplication) -> MacOSHiddenApps.Process {
        MacOSHiddenApps.Process(pid: app.processIdentifier, launched: app.launchDate)
    }

    private static func runningProcesses(_ apps: [NSRunningApplication]) -> [String: MacOSHiddenApps.Process] {
        Dictionary(
            apps.compactMap { app in app.bundleIdentifier.map { ($0, process(app)) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private static func onScreenPIDs(_ snapshot: [[String: String]]) -> [String: Int32] {
        Dictionary(
            snapshot.compactMap { row in
                guard let bundle = row["bundle"], let pid = row["pid"].flatMap(Int32.init) else {
                    return nil
                }
                return (bundle, pid)
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The settled processes that could own an icon macOS drops under the assertion: apps
    /// without a Dock icon (as menu bar apps and their helpers are) that aren't Apple's or Ice,
    /// with no item on screen, not set to Hide and not learned already. Nothing while the pause
    /// is off, since a check shows the hidden items for a moment.
    private func newcomerCandidates(onScreen: [String: Int32]) -> [MacOSHiddenApps.Process: String] {
        guard model.settings.pausesHidingForAppsMacOSHides else {
            return [:]
        }
        let learned = model.settings.rememberedAppsMacOSHides
        var candidates: [MacOSHiddenApps.Process: String] = [:]
        for app in client.appsWithoutDockIcon() {
            let bundle = app.bundle
            let pid = app.process.pid
            guard
                !MacOSHiddenApps.isIce(bundle, pid: pid), onScreen[bundle] != pid,
                !model.settings.hidden.contains("bundle:\(bundle)"), learned[bundle] == nil,
                Self.isSettled(launched: app.process.launched)
            else {
                continue
            }
            candidates[app.process] = bundle
        }
        return candidates
    }

    /// The processes that have run for 10 s, long enough to have made their icon.
    private static func settledProcesses(_ apps: [NSRunningApplication]) -> Set<MacOSHiddenApps.Process> {
        Set(apps.compactMap { app in isSettled(launched: app.launchDate) ? process(app) : nil })
    }

    private static func isSettled(launched: Date?) -> Bool {
        launched.map { -$0.timeIntervalSinceNow >= 10 } ?? true
    }

    /// The builds of the running apps among `bundles`.
    private func runningBuilds(of bundles: Set<String>, in apps: [NSRunningApplication]) -> [String: String] {
        var result: [String: String] = [:]
        for app in apps {
            if let bundle = app.bundleIdentifier, bundles.contains(bundle), result[bundle] == nil {
                result[bundle] = build(of: app)
            }
        }
        let live = Set(apps.map(\.processIdentifier))
        builds = builds.filter { live.contains($0.key) }
        return result
    }

    /// A running app's build: its versions and its code signature's hash, so a rebuilt, updated
    /// or re-signed copy counts as a new build. Read once per process.
    private func build(of app: NSRunningApplication) -> String {
        if let cached = builds[app.processIdentifier] {
            return cached
        }
        var parts: [String] = []
        if let url = app.bundleURL?.appending(path: "Contents/Info.plist"),
           let info = NSDictionary(contentsOf: url) {
            parts.append(info["CFBundleShortVersionString"] as? String ?? "")
            parts.append(info["CFBundleVersion"] as? String ?? "")
        }
        parts.append(Self.codeHash(of: app.processIdentifier) ?? "")
        let build = parts.joined(separator: " ")
        builds[app.processIdentifier] = build
        return build
    }

    private static func codeHash(of pid: pid_t) -> String? {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard
            SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
            let hash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
        else {
            return nil
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    #if DEBUG
    /// For tests: stands in for a reveal in flight (or its end) without pressing a real item,
    /// so the newcomer check's reveal guard can be tested.
    func setRevealingForTesting(_ id: String?) {
        revealing = id
        synchronize()
    }

    /// For tests: the item a reveal holds shown, if any.
    var revealingForTesting: String? {
        revealing
    }
    #endif

    // MARK: Reveal

    /// Opens a hidden item's menu from the Ice Bar: allows the item (it reappears in about
    /// 65 ms), presses it in MenuBarAgent's tree so its own menu opens at its place in the
    /// menu bar, and hides it again once what the press opened has closed (see ``RevealHold``).
    ///
    /// The press and the hold are separate. A click always presses the item, also while hiding
    /// is paused or nothing would hide (Show All), when the item shows anyway. The hold, the
    /// wait that keeps the item shown, ends there, and its polling stops (see ``synchronize()``).
    /// Sleep and quit end both (see ``endReveal()``): asleep or quit, nothing is pressed.
    func reveal(_ item: MenuBarItem) {
        endReveal()
        guard !isHalted else {
            return
        }
        revealing = item.id
        synchronize()
        let id = item.id
        revealTask = Task { [weak self] in
            await self?.pressRevealedItem(item)
            guard let self, !Task.isCancelled, self.revealing == id else {
                return
            }
            self.revealing = nil
            self.synchronize()
        }
    }

    /// Ends a reveal at sleep, quit or the next reveal: stops its press and its wait, and forgets
    /// the hold. The caller decides what shows next (sleep and quit restore).
    private func endReveal() {
        revealTask?.cancel()
        revealTask = nil
        revealing = nil
    }

    private func pressRevealedItem(_ item: MenuBarItem) async {
        let bundle = item.bundleIdentifier
        let identifiers = item.systemIdentifiers
        // The item needs a moment to reappear; retry until it is in the tree. Every window just
        // before the press that works, on any Space, is the baseline (see RevealHold.isOpen).
        let deadline = ContinuousClock.now + .milliseconds(1500)
        var owner: pid_t = 0
        var before: [RevealHold.Window] = []
        var spaceChanges = 0
        while owner == 0, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
            // Never press after sleep or quit, which cancel the task. A pause doesn't: the click
            // still presses the item, which shows anyway.
            guard !Task.isCancelled else {
                return
            }
            before = windows(onScreenOnly: false)
            spaceChanges = self.spaceChanges
            if let revealPress {
                owner = revealPress(item)
            } else if pressesInFlight.begin() {
                // Once nobody waits for it, a search still under way must not press: sleep, quit and
                // the next reveal say so at once, and so does giving up on one that hangs.
                let isOver = OSAllocatedUnfairLock(initialState: false)
                owner = await withTaskCancellationHandler {
                    await Self.answer(by: deadline + Self.pressAnswerGrace) { [client, pressesInFlight] in
                        defer { pressesInFlight.end() }
                        return client.press(bundle, identifiers, deadline) { isOver.withLock { $0 } }
                    } ?? 0
                } onCancel: {
                    isOver.withLock { $0 = true }
                }
                isOver.withLock { $0 = true }
            }
        }
        guard !Task.isCancelled else {
            return
        }
        guard owner != 0 else {
            logger.notice("Could not find \(item.id, privacy: .private) to open its menu")
            return
        }
        // A pause or Show All ended the hold before or while the press ran: the item shows
        // anyway, so there is nothing to wait for.
        guard revealing == item.id else {
            return
        }
        // A system item's menu can belong to Control Center rather than the element's owner.
        var owners: Set<pid_t> = [owner]
        if item.systemNumber != nil {
            owners.formUnion(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter")
                .map(\.processIdentifier))
        }
        await waitUntilClosed(
            item.id,
            ownedBy: owners,
            before: RevealHold.Baseline(before),
            spaceChangesAtPress: spaceChanges
        )
    }

    /// Waits while a menu, popover or window the press opened is on screen, from the item's
    /// app or one of its helpers, and asks ``RevealHold`` when to hide again. Stops as soon as
    /// the hold on `id` ends (a pause or Show All).
    private func waitUntilClosed(
        _ id: String,
        ownedBy owners: Set<pid_t>,
        before: RevealHold.Baseline,
        spaceChangesAtPress: Int
    ) async {
        let apps = owners.map(Self.revealProcess)
        let ice = ProcessInfo.processInfo.processIdentifier
        var known: [pid_t: Bool] = [:]
        let isApp: (pid_t) -> Bool = { pid in
            if let result = known[pid] {
                return result
            }
            let process = Self.revealProcess(pid)
            let result = pid != ice
                && (owners.contains(pid) || apps.contains { RevealHold.isPart(process, of: $0) })
            known[pid] = result
            return result
        }
        let mainMenuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        let start = ContinuousClock.now
        var lastOpen: Duration?
        while !Task.isCancelled, revealing == id {
            let open = RevealHold.isOpen(
                before: before,
                now: windows(onScreenOnly: true),
                spaceChanged: spaceChanges != spaceChangesAtPress,
                isApp: isApp,
                mainMenuLevel: mainMenuLevel,
                statusLevel: statusLevel
            )
            let elapsed = ContinuousClock.now - start
            if open {
                lastOpen = elapsed
            }
            if RevealHold.shouldHide(elapsed: elapsed, openNow: open, lastOpen: lastOpen) {
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    /// The windows on screen, or every window on any Space: number, owner, layer and whether on
    /// screen only, which need no Screen Recording permission. Empty when the list can't be
    /// read, so nothing counts as open.
    private func windows(onScreenOnly: Bool) -> [RevealHold.Window] {
        if let revealWindows {
            return revealWindows(onScreenOnly)
        }
        return Self.windows(onScreenOnly: onScreenOnly)
    }

    private static func windows(onScreenOnly: Bool) -> [RevealHold.Window] {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly] : [.optionAll]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return windows.compactMap { window in
            guard
                let number = window[kCGWindowNumber as String] as? Int,
                let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                let layer = window[kCGWindowLayer as String] as? Int
            else {
                return nil
            }
            let isOnScreen = window[kCGWindowIsOnscreen as String] as? Bool ?? onScreenOnly
            return RevealHold.Window(number: number, owner: pid, layer: layer, isOnScreen: isOnScreen)
        }
    }

    /// A process's bundle path (or executable path, for a process LaunchServices doesn't list,
    /// such as an XPC service) and bundle identifier.
    private static func revealProcess(_ pid: pid_t) -> RevealHold.Process {
        // Links resolved, so a helper reached through one still matches its app (RevealHold.isPart).
        if let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL {
            return RevealHold.Process(
                path: url.resolvingSymlinksInPath().path,
                bundleIdentifier: app.bundleIdentifier
            )
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        let path = length > 0 ? URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path : nil
        return RevealHold.Process(path: path, bundleIdentifier: nil)
    }

    private func apply(_ desired: HidingPolicy.Configuration?) {
        guard desired != configuration else {
            return
        }
        guard let desired else {
            restore()
            errorMessage = nil
            return
        }
        // Keep the previous assertion until the replacement is active: releasing it first
        // would briefly show every hidden item on each change.
        generation += 1
        activationTimeout?.cancel()
        client.invalidate(pendingAssertion)
        pendingAssertion = nil
        configuration = desired
        let request = generation
        pendingAssertion = client.activate(desired.systemItems, desired.bundles) { [weak self] error in
            Task { @MainActor in
                guard let self, self.generation == request else {
                    return
                }
                self.activationTimeout?.cancel()
                self.activationTimeout = nil
                if let error {
                    self.failOpen(error.localizedDescription, isSystemError: true)
                } else {
                    self.client.invalidate(self.assertion)
                    self.assertion = self.pendingAssertion
                    self.pendingAssertion = nil
                    self.errorMessage = nil
                    self.hidingChangedAt = .now
                    self.scheduleFirstHidingRead()
                }
            }
        }
        guard pendingAssertion != nil else {
            failOpen(L("app.menuBar.unavailable"))
            return
        }
        activationTimeout = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }
            guard let self, generation == request else {
                return
            }
            failOpen(L("app.menuBar.timeout"))
        }
    }

    /// Releases the assertion so everything shows. Called on quit and before sleep.
    func restore() {
        generation += 1
        hidingChangedAt = .now
        activationTimeout?.cancel()
        activationTimeout = nil
        client.invalidate(assertion)
        client.invalidate(pendingAssertion)
        assertion = nil
        pendingAssertion = nil
        configuration = nil
    }

    /// `isSystemError`: macOS worded the message, so what it names stays out of the log.
    private func failOpen(_ message: String, isSystemError: Bool = false) {
        setPauses(.none)
        restore()
        if errorMessage != message {
            if isSystemError {
                logger.error("Hiding failed: \(message, privacy: .private)")
            } else {
                logger.error("\(message, privacy: .public)")
            }
        }
        errorMessage = message
    }
}

// MARK: - Notification Center bridge

// While an `MBAssessmentModeAssertion` is active, macOS 27 does not open Notification
// Center: clicking the clock and the "Show Notification Center" keyboard shortcut do
// nothing, whatever system items and bundles the configuration allows (the restriction
// comes from assessment mode itself). So the bridge watches for those two gestures,
// releases the assertion, replays the gesture unless the original one opened the panel
// after all, and keeps the assertion released while the panel is open. Hidden items are
// visible during that time, then concealed again.
// The trackpad gesture cannot be detected and is not bridged.
extension MenuBarController {
    /// Marks events posted by the bridge so that its own tap ignores them.
    private static let replayMarker: Int64 = 0x1CE2_0C0C
    private static let clockIdentifier = "com.apple.menuextra.clock"
    private static let notificationCenterBundle = "com.apple.notificationcenterui"
    /// `com.apple.symbolichotkeys` entry for "Show Notification Center".
    private static let showNotificationCenterHotKey = "163"

    private enum NotificationCenterGesture {
        case click(CGPoint)
        case key(CGKeyCode, CGEventFlags)
    }

    fileprivate func installNotificationCenterBridgeIfNeeded() {
        guard notificationCenterTap == nil else {
            if let tap = notificationCenterTap, !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                let controller = Unmanaged<MenuBarController>.fromOpaque(refcon).takeUnretainedValue()
                // The tap's source is on the main run loop, so this runs on the main thread.
                MainActor.assumeIsolated {
                    controller.handleNotificationCenterEvent(type: type, event: event)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        // Listen only: the gesture does nothing while the assertion is active, so it needs
        // no swallowing, and a filtering tap would hold every click and keystroke on the
        // system until this app's main thread got to it.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            logger.error("Notification Center bridge: could not create the event tap")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        notificationCenterTap = tap
    }

    private func handleNotificationCenterEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = notificationCenterTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }
        guard
            isConcealing,
            !isSuspendedForNotificationCenter,
            event.getIntegerValueField(.eventSourceUserData) != Self.replayMarker
        else {
            return
        }
        switch type {
        case .leftMouseDown:
            let location = event.location
            if isInMenuBar(location), ICEMenuBarAgentElementHasIdentifier(location, Self.clockIdentifier) {
                suspendForNotificationCenter(replaying: .click(location))
            }
        case .keyDown:
            guard
                event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                let hotKey = notificationCenterHotKey()
            else {
                return
            }
            let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            let relevant: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
            if keyCode == hotKey.keyCode, event.flags.intersection(relevant) == hotKey.flags.intersection(relevant) {
                suspendForNotificationCenter(replaying: .key(keyCode, event.flags))
            }
        default:
            break
        }
    }

    /// True while an assertion is hiding (or about to hide) items.
    private var isConcealing: Bool {
        assertion != nil || pendingAssertion != nil
    }

    /// Cheap pre-check so the Accessibility hit test only runs for clicks in a menu bar.
    private func isInMenuBar(_ point: CGPoint) -> Bool {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return false
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else {
            return false
        }
        return displays.prefix(Int(count)).contains { display in
            let bounds = CGDisplayBounds(display)
            return point.x >= bounds.minX && point.x < bounds.maxX
                && point.y >= bounds.minY && point.y < bounds.minY + 60
        }
    }

    /// The user's "Show Notification Center" shortcut, if one is set and enabled.
    private func notificationCenterHotKey() -> (keyCode: CGKeyCode, flags: CGEventFlags)? {
        guard
            let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
                .dictionary(forKey: "AppleSymbolicHotKeys"),
            let entry = hotKeys[Self.showNotificationCenterHotKey] as? [String: Any],
            (entry["enabled"] as? Bool) == true || (entry["enabled"] as? Int) == 1,
            let value = entry["value"] as? [String: Any],
            let parameters = value["parameters"] as? [Int], parameters.count == 3,
            parameters[1] != 65535
        else {
            return nil
        }
        return (CGKeyCode(parameters[1]), CGEventFlags(rawValue: UInt64(parameters[2])))
    }

    private func suspendForNotificationCenter(replaying gesture: NotificationCenterGesture) {
        isSuspendedForNotificationCenter = true
        restore()
        notificationCenterWatch?.cancel()
        notificationCenterWatch = Task { [weak self] in
            // MenuBarAgent needs a moment after the release before the gesture works.
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else {
                return
            }
            // Once the assertion is gone, the original click can still reach Notification
            // Center and open it. Replaying on top of that closes the panel again (#196), so
            // replay only when the panel didn't open by itself.
            if case .click = gesture {
                await self.waitForOriginalClickToFinish()
            }
            guard !Task.isCancelled else {
                return
            }
            if !self.isNotificationCenterOpen() {
                self.replay(gesture)
            }
            await self.waitForNotificationCenterToClose()
            guard !Task.isCancelled else {
                return
            }
            self.isSuspendedForNotificationCenter = false
            self.synchronize()
        }
    }

    private func replay(_ gesture: NotificationCenterGesture) {
        let source = CGEventSource(stateID: .hidSystemState)
        var events = [CGEvent?]()
        switch gesture {
        case .click(let point):
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                events.append(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
            }
        case .key(let keyCode, let flags):
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown)
                event?.flags = flags
                events.append(event)
            }
        }
        for event in events.compactMap({ $0 }) {
            event.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
            event.post(tap: .cghidEventTap)
        }
    }

    /// Waits for the left button to come up (at most two seconds), then up to 250 ms for the
    /// original click to open the panel, which it did about 100 ms after the button came up.
    private func waitForOriginalClickToFinish() async {
        let deadline = ContinuousClock.now + .seconds(2)
        while CGEventSource.buttonState(.combinedSessionState, button: .left),
              ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let released = ContinuousClock.now
        while ContinuousClock.now - released < .milliseconds(250), !isNotificationCenterOpen(), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Waits up to two seconds for the panel to appear, then for as long as it stays open.
    private func waitForNotificationCenterToClose() async {
        var opened = false
        let deadline = ContinuousClock.now + .seconds(2)
        while !Task.isCancelled {
            let open = isNotificationCenterOpen()
            if open {
                opened = true
            }
            if opened ? !open : ContinuousClock.now > deadline {
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func isNotificationCenterOpen() -> Bool {
        let pids = Set(NSRunningApplication
            .runningApplications(withBundleIdentifier: Self.notificationCenterBundle)
            .map(\.processIdentifier))
        guard
            !pids.isEmpty,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else {
            return false
        }
        // The panel is a large window above the normal levels; the desktop widgets the same
        // process keeps on screen sit at a negative level.
        return windows.contains { window in
            guard
                let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                let layer = window[kCGWindowLayer as String] as? Int, layer > 0,
                let bounds = window[kCGWindowBounds as String] as? [String: CGFloat]
            else {
                return false
            }
            return (bounds["Height"] ?? 0) > 200
        }
    }
}
