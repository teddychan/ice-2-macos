//
//  MenuBarController.swift
//  Ice
//

import AppKit
import Combine
import DragonKit
import OSLog

/// What ``MenuBarController`` asks of the menu bar, so tests can stand in for MenuBarAgent.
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

    var isTrusted: () -> Bool
    /// Reads the items on screen. It should give up at `deadline`; the controller stops waiting
    /// for it then either way.
    var snapshot: @Sendable (_ deadline: ContinuousClock.Instant) -> Snapshot
    /// Finds and presses an item (see `ICEMenuBarAgentPress`), unless `deadline` passes or
    /// `isCancelled` says so first. Returns its owner's pid, or 0.
    var press: @Sendable (
        _ bundle: String?, _ identifiers: [String], _ deadline: ContinuousClock.Instant, _ isCancelled: () -> Bool
    ) -> pid_t = { bundle, identifiers, deadline, isCancelled in
        ICEMenuBarAgentPress(bundle, identifiers, MenuBarAgentClient.bridgeTime(deadline), isCancelled)
    }
    /// How long after a switch was turned the menu bar is looked at again (K6): by then the icon
    /// has come or gone.
    var settleTime: Duration = .seconds(2)
    /// The pause before each retry of a read that failed. A quit app's item stays in
    /// MenuBarAgent's tree for about 0.4 s (seen on 27.3.1), so the retries must span that.
    var readRetryDelay: Duration = .milliseconds(250)
    /// How long the menu bar must have had the same icons before an order found in it counts as the
    /// user's: after a launch or a login they arrive one by one.
    var arrivalTime: Duration = .seconds(10)
    /// The pause before the second look at an icon that seems to have been moved. Both must agree,
    /// so that nothing is taken over in the middle of a drag.
    var secondLookDelay: Duration = .milliseconds(500)
    /// What ``watchForDrags`` notices.
    enum Hint: Equatable {
        /// A press with Command in the menu bar. An icon may be on its way until the button is let go.
        case dragBegan
        /// The button was let go. `movedInMenuBar`: after a way, and still in the menu bar.
        case dragEnded(movedInMenuBar: Bool)
        /// The user comes to Settings, which should show how things are.
        case cameToFront
    }

    /// Tells when the user drags an icon in the menu bar. Returns how to stop that.
    var watchForDrags: @MainActor (_ notice: @escaping @MainActor (Hint) -> Void) -> () -> Void = { _ in {} }
    /// How long a read and its retries may take in all, a hung read included. An ordinary read
    /// takes a few milliseconds.
    var readWindow: Duration = .seconds(1)

    /// `instant` on the bridge's clock. That clock is read first, so a delay in between can only
    /// make a deadline earlier.
    static func bridgeTime(_ instant: ContinuousClock.Instant) -> TimeInterval {
        let now = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / TimeInterval(NSEC_PER_SEC)
        return now + (instant - .now) / .seconds(1)
    }

    static let live = MenuBarAgentClient(
        // All apps, not just some of them (see ``DragonPermission``): Ice 2 needs every icon.
        isTrusted: { MainActor.assumeIsolated { DragonPermission.accessibility().isGranted } },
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
        watchForDrags: MenuBarDragWatch.start
    )
}

/// Reads the menu bar, and turns the choices into calls of ``MenuBarSwitches`` and
/// ``MenuBarOrder``, which know macOS's files.
///
/// Switches stay as they are when Ice 2 ends, so this decides when they are turned (K4): at
/// launch, when a choice or the profile changes, when an item is opened from the Ice Bar and
/// closes again, when access to the file or Accessibility is given, when another copy of Ice 2
/// ends, and when an app gets a switch it didn't have. ``synchronize()`` is the one way there, and
/// a read of the menu bar never leads to it otherwise. Sleep, waking and a locked screen are not
/// among them, and a menu bar that can't be read changes nothing.
@MainActor
@Observable
final class MenuBarController {
    /// Why hiding is off right now, or nil when it works.
    private(set) var errorMessage: String?

    /// The switches macOS has for the icons.
    let switches: MenuBarSwitches
    /// The real order of the icons.
    let order: MenuBarOrder

    @ObservationIgnored private let model: SettingsModel
    @ObservationIgnored private let client: MenuBarAgentClient
    /// For notes of this Mac's own, outside the settings and every backup.
    @ObservationIgnored private let defaults: UserDefaults
    /// How many reads look for the result of one change before it is left to the 15 s timer's.
    static let maxRechecks = 4
    /// How many times a read that failed for a passing reason is tried again.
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
    /// How long an item opened from the Ice Bar may take to appear once its switch is on. Chosen
    /// with a wide margin; no trial has measured it (T7).
    static let appearLimit: Duration = .seconds(3)
    @ObservationIgnored private var isRefreshing = false
    /// Reads and presses that haven't returned yet, those given up on included.
    @ObservationIgnored private let readsInFlight = InFlight(limit: maxReadsInFlight)
    @ObservationIgnored private let pressesInFlight = InFlight(limit: maxPressesInFlight)
    /// The hidden item shown while what it opened is open, from the Ice Bar.
    @ObservationIgnored private var revealing: String? {
        didSet { order.itemIsOpen = revealing != nil }
    }
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// Stands in for MenuBarAgent's press in tests: the owner's pid, or 0 if the item isn't
    /// found. Nil presses the real item.
    @ObservationIgnored var revealPress: ((MenuBarItem) -> pid_t)?
    /// Stands in for the window list in tests (see ``windows(onScreenOnly:)``). Nil reads the
    /// real windows.
    @ObservationIgnored var revealWindows: ((_ onScreenOnly: Bool) -> [RevealHold.Window])?
    /// Active Space changes seen, so a reveal's wait can tell one happened (see ``RevealHold``).
    @ObservationIgnored private var spaceChanges = 0
    /// When a switch may last have been turned, so a read can wait for the icons to settle.
    @ObservationIgnored private var changedAt: ContinuousClock.Instant?
    /// From a change until a complete read has seen its result.
    @ObservationIgnored private var needsSettledRead = false
    @ObservationIgnored private var followUpTask: Task<Void, Never>?
    /// Failed reads in a row. Only the first is tried again at once: a locked screen fails every read.
    @ObservationIgnored private var failedReads = 0
    @ObservationIgnored private var isStarted = false
    /// Without Accessibility everything is handed back, and nothing is hidden.
    @ObservationIgnored private var isWithoutAccessibility = false
    /// While Ice 2 is being uninstalled (see ``handBackForUninstall()``).
    @ObservationIgnored private var isSuspended = false
    /// After ``quit()``: for good.
    @ObservationIgnored private var isStopped = false
    /// Set to Show by hand, in a change that isn't applied yet.
    @ObservationIgnored private var shownByHand: Set<String> = []
    /// The items the switches were last asked to hide.
    @ObservationIgnored private var hiddenLast: Set<String> = []
    /// From an order by hand until it is written: an item dragged from Hidden to Shown gets its
    /// place before its switch goes on (O4), so the switches wait.
    @ObservationIgnored private var switchesWaitForOrder = false
    /// An order asked for while an item from the Ice Bar was open (O12).
    @ObservationIgnored private var needsOrder = false
    /// The same for icons that only came to Shown.
    @ObservationIgnored private var waitingArrivals: Set<String> = []
    /// The profile that is on still has to take over the real order (O11), because the menu bar couldn't be read. Until then no order is written: it would be the old
    /// one. Kept over a relaunch, which often follows giving Accessibility.
    @ObservationIgnored private var owesTakeover: Bool {
        get { defaults.bool(forKey: Self.owesTakeoverKey) }
        set { newValue ? defaults.set(true, forKey: Self.owesTakeoverKey) : defaults.removeObject(forKey: Self.owesTakeoverKey) }
    }
    private static let owesTakeoverKey = "owesOrderTakeover"
    /// The rows of the menu bar from left to right as Ice 2 last saw or left them (see
    /// ``OrderMoves``). Kept over a relaunch, so that a move made while Ice 2 didn't run is noticed
    /// and a restored profile isn't mistaken for one. Nil before the first takeover.
    @ObservationIgnored private var seenOrder: [String]? {
        get { defaults.stringArray(forKey: Self.seenOrderKey) }
        set { newValue != nil ? defaults.set(newValue, forKey: Self.seenOrderKey) : defaults.removeObject(forKey: Self.seenOrderKey) }
    }
    private static let seenOrderKey = "seenMenuBarOrder"
    /// Those of ``seenOrder`` that weren't in the menu bar at that look. Their place in it is a guess, so
    /// where one stands after a relaunch is no move, such as one that a restored backup shows again.
    @ObservationIgnored private var unseenRows: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.unseenRowsKey) ?? []) }
        set { newValue.isEmpty ? defaults.removeObject(forKey: Self.unseenRowsKey) : defaults.set(newValue.sorted(), forKey: Self.unseenRowsKey) }
    }
    private static let unseenRowsKey = "unseenInMenuBarOrder"
    /// Whether the icons hidden at the first takeover got their places from macOS's numbers. That
    /// changes the Ice Bar's order, so it happens once and never again: later the user's order there wins.
    @ObservationIgnored private var hasPlacedHidden: Bool {
        get { defaults.bool(forKey: Self.hasPlacedHiddenKey) }
        set { defaults.set(newValue, forKey: Self.hasPlacedHiddenKey) }
    }
    private static let hasPlacedHiddenKey = "placedHiddenIconsInOrder"
    /// An order was written, but no read has shown the menu bar since. What it shows then is no move.
    @ObservationIgnored private var seenOrderIsOutdated: Bool {
        get { defaults.bool(forKey: Self.seenOrderIsOutdatedKey) }
        set { newValue ? defaults.set(true, forKey: Self.seenOrderIsOutdatedKey) : defaults.removeObject(forKey: Self.seenOrderIsOutdatedKey) }
    }
    private static let seenOrderIsOutdatedKey = "seenMenuBarOrderIsOutdated"
    /// The icons the user moved for which macOS's table may still have the old number (see
    /// ``MenuBarOrder/unconfirmed(_:visible:folded:)``). While there is one, the table places no folded
    /// icon, or it could undo the move. Kept over a relaunch.
    @ObservationIgnored private var unconfirmedMoves: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.unconfirmedMovesKey) ?? []) }
        set { newValue.isEmpty ? defaults.removeObject(forKey: Self.unconfirmedMovesKey) : defaults.set(newValue.sorted(), forKey: Self.unconfirmedMovesKey) }
    }
    private static let unconfirmedMovesKey = "unconfirmedMenuBarMoves"
    /// The number of the newest order, so that an older one says nothing about the menu bar any more.
    @ObservationIgnored private var orderCount = 0
    /// An order that differs from ``seenOrder``, until a second look agrees.
    @ObservationIgnored private var movedOrder: [String]?
    /// The rows in the menu bar at the last look with what tells whether they are still the same
    /// icons (see ``MenuBarAgentClient/Snapshot/signatures``), and since when the same rows are there.
    @ObservationIgnored private var presentRows: [String: Set<String>]?
    @ObservationIgnored private var presentSince = ContinuousClock.now
    /// The rows that came, went, started again or got another number of icons since ``seenOrder`` was
    /// last right. Where such a row stands now says nothing about the user.
    @ObservationIgnored private var changedRows: Set<String> = []
    /// Until the menu bar has settled after the start: then moves made while Ice 2 wasn't running
    /// are taken over, once. After that only a Command-drag counts.
    @ObservationIgnored private var isFirstLook = true
    @ObservationIgnored private var isDragging = false
    /// When the last Command-drag ended that no look has shown the result of yet.
    @ObservationIgnored private var draggedAt: ContinuousClock.Instant?
    @ObservationIgnored private var lookTask: Task<Void, Never>?
    @ObservationIgnored private var stopWatchingForDrags: () -> Void = {}
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private let logger = Logger(category: "MenuBar")

    init(
        model: SettingsModel,
        client: MenuBarAgentClient,
        switches: MenuBarSwitches,
        order: MenuBarOrder,
        defaults: UserDefaults
    ) {
        self.model = model
        self.client = client
        self.defaults = defaults
        self.switches = switches
        self.order = order
        model.follow(switches)
    }

    /// The controller of the app itself, on the real menu bar and macOS's real files. Tests must
    /// never use it.
    static func live(model: SettingsModel) -> MenuBarController {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Constants.bundleIdentifier, isDirectory: true)
        return MenuBarController(
            model: model,
            client: .live,
            switches: MenuBarSwitches(
                store: .live,
                folder: folder,
                ownBundles: HidingPolicy.ownBundles,
                defaults: .standard,
                restartMenuBar: MenuBarAgentRestart.live
            ),
            order: MenuBarOrder(
                store: .live,
                folder: folder,
                ownBundle: Constants.bundleIdentifier,
                plainName: { bundle in
                    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName
                        ?? model.settings.names["bundle:\(bundle)"]
                        ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
                            .map { FileManager.default.displayName(atPath: $0.path) }
                }
            ),
            defaults: .standard
        )
    }

    func start() {
        isStarted = true
        model.onHiddenChange = { [weak self] in self?.choicesChanged() }
        model.onOrderChange = { [weak self] in self?.applyOrder() }
        model.onIconsArrive = { [weak self] in self?.applyOrder(placingOnly: $0) }
        model.onShowByHand = { [weak self] in self?.showByHand($0) }
        NSWorkspace.shared.publisher(for: \.runningApplications)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.refresh() } }
            .store(in: &cancellables)
        Timer.publish(every: 15, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in Task { await self?.refresh() } }
            .store(in: &cancellables)
        // A Space change only counts, for a reveal's wait.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.spaceChanges += 1 }
            .store(in: &cancellables)
        stopWatchingForDrags = client.watchForDrags { [weak self] in self?.take($0) }
        iceIconChanged()
        switches.start(hiddenInAnyProfile: model.hiddenInAnyProfile)
        synchronize()
        Task { await refresh() }
    }

    /// Before Ice 2 ends, however it is asked to: hands every switch back, at once and before this
    /// returns. Nothing observed or scheduled runs on, and a read in flight changes nothing.
    /// Calling it again does nothing.
    func quit() {
        guard !isStopped else {
            return
        }
        end()
        // A copy that never started turned nothing, and may not touch what another one did.
        if isStarted {
            handBack()
            switches.stop()
        }
    }

    /// "Uninstall Anyway": what couldn't be handed back stays off. From here on nothing is turned,
    /// handed back or written, at quitting too, so that what is deleted stays deleted.
    func prepareForDeletion() {
        guard !isStopped else {
            return
        }
        end()
        switches.stop()
    }

    private func end() {
        isStopped = true
        cancellables.removeAll()
        stopWatchingForDrags()
        followUpTask?.cancel()
        lookTask?.cancel()
        lookTask = nil
        endReveal()
    }

    // MARK: Switches

    /// The model says so before the change. An item that is hidden goes on with the others of the
    /// change, in one write (K5) and after its place is written (O4).
    private func showByHand(_ id: String) {
        shownByHand.insert(id)
        if !model.settings.hidden.contains(id) {
            turnOnShownByHand()
        }
    }

    /// Only a Show by hand turns on what the user turned off in System Settings (K2).
    private func turnOnShownByHand() {
        guard isStarted, !isStopped, !isSuspended, !isWithoutAccessibility else {
            return
        }
        for id in shownByHand.sorted() {
            switches.setToShowByHand(id)
        }
        shownByHand = []
    }

    private func choicesChanged() {
        if !switchesWaitForOrder {
            synchronize()
        }
    }

    /// Brings the switches in line with the choices, in one go. See the type's comment for when.
    func synchronize() {
        guard isStarted, !isStopped, !isSuspended else {
            return
        }
        guard client.isTrusted() else {
            loseAccessibility()
            return
        }
        isWithoutAccessibility = false
        errorMessage = nil
        // Set to Show meanwhile: the item stays anyway, so its hold ends and its wait stops
        // polling. A press still pending goes ahead: the click still opens the item.
        let hidden = model.hiddenForSwitches
        if let revealing, !hidden.contains(revealing), !model.settings.hidden.contains(revealing) {
            self.revealing = nil
        }
        switchesWaitForOrder = false
        hiddenLast = hidden
        switches.apply(hidden: hidden, revealing: revealing, shown: shown)
        shownByHand.subtract(hidden)
        turnOnShownByHand()
        switchesTurned()
    }

    /// The items set to Show that have a place in the list.
    private var shown: Set<String> {
        Set(model.settings.order).subtracting(model.hiddenForSwitches)
    }

    /// Without Accessibility a hidden item couldn't be opened, so everything comes back.
    private func loseAccessibility() {
        errorMessage = String(format: L("app.menuBar.needsAccessibility"), L(DragonPermission.accessibility().title))
        guard !isWithoutAccessibility else {
            return
        }
        isWithoutAccessibility = true
        needsOrder = false
        waitingArrivals = []
        logger.notice("Accessibility is missing: handing the switches back")
        endReveal()
        handBack()
    }

    /// Returns the ids of the items that couldn't be handed back.
    @discardableResult
    private func handBack() -> [String] {
        let left = switches.handBackAll()
        if !left.isEmpty {
            logger.error("\(left.count, privacy: .public) switches could not be handed back")
        }
        return left
    }

    /// Before anything is deleted: hands everything back, and hides nothing from then on. Returns
    /// the ids of the items that couldn't be handed back; it can be called again, after
    /// ``chooseSwitchFile(_:)`` for one.
    func handBackForUninstall() -> [String] {
        isSuspended = true
        endReveal()
        return handBack()
    }

    /// The uninstall was canceled: hides again.
    func resumeHiding() {
        isSuspended = false
        synchronize()
    }

    /// The user's answer in the file window for hiding: the folder of the file. False when it isn't
    /// that one.
    func chooseSwitchFile(_ url: URL) -> Bool {
        guard !isStopped, switches.choose(url) else {
            return false
        }
        // Without Accessibility, what couldn't be handed back before can be now.
        isWithoutAccessibility = false
        synchronize()
        return true
    }

    /// "Hide Again" on a row.
    func hideAgain(_ item: MenuBarItem) {
        guard !isStopped, !isSuspended, !isWithoutAccessibility else {
            return
        }
        switches.hideAgain(item.id)
        switchesTurned()
    }

    /// "Turn On" on the row of an item turned off in System Settings.
    func turnOn(_ item: MenuBarItem) {
        guard !isStopped, !isSuspended else {
            return
        }
        switches.turnOn(item.id)
        switchesTurned()
    }

    /// "Turn On" for the items Ice 2 may have turned off, when it lost its record (K9). Then the
    /// choices are applied, as at launch.
    func turnOnUnknown() {
        guard !isStopped, !isSuspended else {
            return
        }
        switches.turnOnUnknown()
        synchronize()
    }

    /// The user's click when the menu bar has stopped following its switches: macOS's menu bar
    /// process starts afresh, and is read again. Every read looks the process up, so the next one
    /// asks the new one.
    @discardableResult
    func refreshMenuBar() -> Bool {
        guard !isStopped, !isSuspended, switches.refreshMenuBar() else {
            return false
        }
        failedReads = 0
        switchesTurned()
        return true
    }

    /// The menu bar is looked at once the icons have come or gone.
    private func switchesTurned() {
        changedAt = .now
        needsSettledRead = true
        scheduleFollowUp()
    }

    /// Whether the last change was ``MenuBarAgentClient/settleTime`` ago, so that what a read shows
    /// is its result.
    var isSettled: Bool {
        changedAt.map { ContinuousClock.now - $0 >= client.settleTime } ?? true
    }

    /// Reads once the last change has settled, so rows of items just set to Show are reconciled
    /// and an icon that stayed is noticed (K6). A read that failed is tried again, up to
    /// ``maxRechecks`` reads. One look at the result, not a loop: nothing is turned again.
    private func scheduleFollowUp() {
        followUpTask?.cancel()
        let delay = max(client.settleTime, .milliseconds(20))
        followUpTask = Task { [weak self] in
            for _ in 0..<Self.maxRechecks {
                try? await Task.sleep(for: delay)
                // Another read is under way; it is bounded, and may have begun before the change.
                while !Task.isCancelled, let self, self.isRefreshing {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                guard !Task.isCancelled, let self, !self.isStopped else {
                    return
                }
                guard self.needsSettledRead else {
                    break
                }
                await self.refresh()
            }
            if !Task.isCancelled {
                self?.followUpTask = nil
            }
        }
    }

    private func take(_ hint: MenuBarAgentClient.Hint) {
        switch hint {
        case .dragBegan:
            isDragging = true
            return
        case let .dragEnded(movedInMenuBar):
            isDragging = false
            if movedInMenuBar {
                draggedAt = .now
            }
        case .cameToFront:
            break
        }
        if isOrderAllowed {
            lookAgain(after: client.secondLookDelay)
        }
    }

    /// One read of its own, not a loop: for a second look, or once the icons have stopped arriving.
    private func lookAgain(after delay: Duration) {
        lookTask?.cancel()
        lookTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled, let self, self.isRefreshing {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled, let self, !self.isStopped else {
                return
            }
            await self.refresh()
            // The look may have asked for another one, which took the place of this one.
            if !Task.isCancelled {
                self.lookTask = nil
            }
        }
    }

    // MARK: Reading

    /// Re-reads the items on screen. Hidden items are absent from the tree or outside the bar,
    /// which is why the settings keep hidden ids even when discovery doesn't return them.
    func refresh() async {
        guard !isRefreshing, !isStopped else {
            return
        }
        guard client.isTrusted() else {
            loseAccessibility()
            return
        }
        // Accessibility was given, or the other copy may have ended.
        if isWithoutAccessibility || switches.otherCopyRunning {
            synchronize()
        }
        errorMessage = nil
        isRefreshing = true
        defer { isRefreshing = false }
        let deadline = ContinuousClock.now + client.readWindow
        var read = await readOnce(by: deadline)
        // Quit came during the read: it may not learn or schedule anything.
        guard !isStopped else {
            return
        }
        var retryNote = "not retried"
        if !read.snapshot.isComplete, read.snapshot.mayBeTransient, failedReads == 0 {
            let failed = read
            let retries: Int
            // A task of its own: canceling the caller (a follow-up) must not cut it short.
            (read, retries) = await Task { await retry(failed, by: deadline) }.value
            guard !isStopped else {
                return
            }
            if read.snapshot.isComplete {
                logger.notice("""
                    Menu bar read incomplete: \(failed.snapshot.reason ?? "unknown", privacy: .public) \
                    (retry \(retries) recovered)
                    """)
            }
            retryNote = "\(retries) retries did not recover"
        }
        let snapshot = read.snapshot
        guard snapshot.isComplete else {
            // Nothing changes: the switches stay, and so does the last good list.
            failedReads += 1
            logger.notice("""
                Menu bar read incomplete: \(snapshot.reason ?? "unknown", privacy: .public) \
                (\(retryNote, privacy: .public))
                """)
            // It says so (O8), and writes nothing.
            order.observe(realOrder: nil, wanted: wantedOrder, isFull: false)
            return
        }
        failedReads = 0
        // Only a read that began once the last change had settled shows its result.
        let isSettled = read.wasSettled && read.changedAt == changedAt
        if isSettled {
            needsSettledRead = false
        }
        model.update(
            discovered: snapshot.items,
            // A read during a change may still miss the item just shown, so it settles no pending
            // row (shown ids are all stamped above 0).
            readMark: isSettled ? read.showMark : 0
        )
        guard isSettled else {
            return
        }
        // An app has a switch it didn't have (K4).
        if switches.check(onScreen: snapshot.drawnIDs) {
            synchronize()
        }
        lookAtOrder(snapshot, began: read.began)
    }

    /// One read, and what held when it began.
    private struct Read {
        var snapshot: MenuBarAgentClient.Snapshot
        var began: ContinuousClock.Instant
        var showMark: Int
        var changedAt: ContinuousClock.Instant?
        var wasSettled: Bool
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
        let began = ContinuousClock.now
        let showMark = model.showMark
        let changedAt = changedAt
        let wasSettled = isSettled
        var snapshot: MenuBarAgentClient.Snapshot?
        var reason = "no answer in time"
        if readsInFlight.begin() {
            let work: @Sendable () -> MenuBarAgentClient.Snapshot? = { [client, readsInFlight] in
                let snapshot = client.snapshot(deadline)
                readsInFlight.end()
                // The timeout runs on the main actor, so while that is busy a late read answers first.
                return ContinuousClock.now < deadline ? snapshot : nil
            }
            // A task of its own, so that canceling the caller (a follow-up) doesn't end the wait.
            snapshot = await Task { await Self.answer(by: deadline, of: work) }.value
        } else {
            reason = "earlier reads still hang"
        }
        return Read(
            snapshot: snapshot ?? MenuBarAgentClient.Snapshot(
                rows: [], isComplete: false, reason: reason, mayBeTransient: true
            ),
            began: began,
            showMark: showMark,
            changedAt: changedAt,
            wasSettled: wasSettled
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
    /// read is complete or fails for a reason that can't pass. Returns the last read and how many
    /// retries began; it changes nothing itself.
    private func retry(_ failed: Read, by deadline: ContinuousClock.Instant) async -> (read: Read, retries: Int) {
        var last = failed
        for retry in 1...Self.maxReadRetries {
            try? await Task.sleep(until: min(.now + client.readRetryDelay, deadline), clock: .continuous)
            guard !isStopped, ContinuousClock.now < deadline else {
                return (last, retry - 1)
            }
            last = await readOnce(by: deadline)
            if last.snapshot.isComplete || !last.snapshot.mayBeTransient {
                return (last, retry)
            }
        }
        return (last, Self.maxReadRetries)
    }

    // MARK: Order

    /// Whether the user allowed the order's file and it can be used.
    private var isOrderAllowed: Bool {
        switch order.state {
        case .locked, .lost, .unknownContents: false
        default: true
        }
    }

    /// The order the profile that is on has for the icons it shows, by row.
    private var wantedOrder: [String] {
        let hidden = model.hiddenForSwitches
        return profileRows.filter { !hidden.contains($0) }
    }

    /// The rows of the profile that is on, in its order, as the strips have them.
    private var profileRows: [String] {
        ItemGroups(switches.groups).rows(in: model.settings.order)
    }

    /// Each row in the menu bar once, at its leftmost icon. A helper's icon belongs to the row of the app whose
    /// switch it shares (M3), and the profile orders rows.
    private func rows(_ ids: [String]) -> [String] {
        let groups = switches.groups
        return OrderCheck.unique(ids.map { groups[$0] ?? $0 })
    }

    /// The Ice icon was turned on or off. While it is off no order is written (O12).
    func iceIconChanged() {
        order.iceIconIsOn = model.showInMenuBar
    }

    /// What a settled read says about the order. Nothing is written here.
    private func lookAtOrder(_ snapshot: MenuBarAgentClient.Snapshot, began: ContinuousClock.Instant) {
        // While an item from the Ice Bar is open, the menu bar has one icon more than it should, and
        // while an order is written or checked, it shows Ice 2's own work. During a drag it shows an
        // icon on its way, and so can a read that began before the drag ended.
        guard
            revealing == nil, !switchesWaitForOrder, !order.isBusy,
            !isDragging, draggedAt.map({ began > $0 }) ?? true
        else {
            return
        }
        let realOrder = realOrder(in: snapshot)
        if isOrderAllowed, let realOrder {
            let groups = switches.groups
            follow(
                realOrder,
                present: snapshot.signatures.reduce(into: [:]) { $0[groups[$1.key] ?? $1.key, default: []].insert($1.value) },
                visible: snapshot.icons?.visible ?? []
            )
        }
        order.observe(
            realOrder: realOrder,
            wanted: wantedOrder,
            isFull: snapshot.isFull,
            isPending: isFirstLook || draggedAt != nil
        )
    }

    /// Brings the profile that is on in line with what the user moved in the menu bar. This changes
    /// the profile and never macOS's file, so nothing comes back from it.
    private func follow(_ real: [String], present: [String: Set<String>], visible: [String]) {
        if let before = presentRows {
            changedRows.formUnion(Set(present.keys).union(before.keys).filter { present[$0] != before[$0] })
        }
        if presentRows.map({ Set($0.keys) }) != Set(present.keys) {
            presentSince = .now
        }
        presentRows = present
        let stillArriving = client.arrivalTime - (ContinuousClock.now - presentSince)
        if owesTakeover {
            takeOver(real)
            return
        }
        guard var seen = seenOrder else {
            // Allowed in a build that didn't keep it yet.
            if stillArriving > .zero {
                lookAgain(after: stillArriving)
            } else {
                takeOver(real)
            }
            return
        }
        // Without a place in the profile the strip would show it at the right end.
        let ice = MenuBarAgentClient.iceIconID
        if real.contains(ice), !wantedOrder.contains(ice) {
            model.takeOrder(OrderCheck.joining([ice], to: wantedOrder, real: real), moved: [ice])
        }
        if seenOrderIsOutdated {
            noteAfterWrite(real, seen: seen)
            return
        }
        let wanted = wantedOrder
        // An icon that never had a known place joins the profile where macOS put it (O10).
        let new = real.filter { !seen.contains($0) && wanted.contains($0) }
        if !new.isEmpty {
            model.takeOrder(OrderMoves.applying(Set(new), to: wanted, real: real), moved: Set(new))
            seen = OrderCheck.joining(new, to: seen, real: real)
            seenOrder = seen
        }
        // At the first look every icon that came after Ice 2 would be a changed one.
        let changed = isFirstLook ? unseenRows : changedRows
        let steady = real.filter { !changed.contains($0) }
        let moved = isFirstLook || draggedAt != nil
            ? OrderMoves.moved(from: seen.filter(steady.contains), to: steady, held: order.heldBack, for: wantedOrder) : []
        guard !moved.isEmpty else {
            movedOrder = nil
            if isFirstLook, stillArriving > .zero {
                return
            }
            // The menu bar can take a moment to show what was dragged.
            if let draggedAt, .now - draggedAt < client.settleTime {
                lookAgain(after: client.secondLookDelay)
                return
            }
            note(real, seen: seen)
            return
        }
        guard stillArriving <= .zero, movedOrder == real else {
            movedOrder = real
            lookAgain(after: max(stillArriving, client.secondLookDelay))
            return
        }
        logger.notice("Icons were moved in the menu bar: \(moved.count, privacy: .public)")
        model.takeOrder(OrderMoves.applying(moved, to: wantedOrder, real: steady), moved: moved)
        let groups = switches.groups
        unconfirmedMoves.formUnion(visible.filter { moved.contains(groups[$0] ?? $0) })
        note(real, seen: OrderMoves.applying(moved, to: seen, real: steady))
    }

    /// Where the icons stand now is known, whoever put them there. Only a change from here on counts.
    private func note(_ real: [String], seen: [String]) {
        let others = OrderMoves.moved(from: seen, to: real)
        var order = others.isEmpty ? seen : OrderMoves.applying(others, to: seen, real: real)
        // A hidden icon isn't a new one when it comes back: the profile says where it goes.
        let hidden = Set(profileRows.filter(model.hiddenForSwitches.contains)).subtracting(order)
        order = OrderCheck.joining(Array(hidden), to: order, real: profileRows)
        if order != seenOrder {
            seenOrder = order
        }
        let unseen = Set(order).subtracting(real)
        if unseen != unseenRows {
            unseenRows = unseen
        }
        movedOrder = nil
        draggedAt = nil
        changedRows = []
        isFirstLook = false
    }

    private func noteAfterWrite(_ real: [String], seen: [String]) {
        seenOrderIsOutdated = false
        note(real, seen: OrderMoves.afterWrite(real: real, written: wantedOrder, unmatched: order.unmatched, seen: seen))
    }

    /// The rows from left to right, without those whose place isn't known. In a bar that is too full
    /// that is every folded icon macOS's own numbers don't place for certain: a row stands at its
    /// leftmost icon, so one with such an icon is left out as a whole.
    private func realOrder(in snapshot: MenuBarAgentClient.Snapshot) -> [String]? {
        guard let icons = snapshot.icons else {
            return nil
        }
        order.see(icons.visible + icons.folded, helpers: switches.groups)
        if !unconfirmedMoves.isEmpty {
            unconfirmedMoves = order.unconfirmed(unconfirmedMoves, visible: icons.visible, folded: icons.folded)
        }
        let folded = unconfirmedMoves.isEmpty ? order.places(of: icons.folded, leftOf: icons.visible) : []
        let unknown = Set(rows(icons.folded.filter { !folded.contains($0) }))
        return rows(folded + icons.visible).filter { !unknown.contains($0) }
    }

    /// Gives the icons the order of the profile that is on: after a change by hand and
    /// for "Try Again" (O5). One write and one look at the result. While an item from
    /// the Ice Bar is open it waits until that has closed (O12); its switches don't wait then.
    ///
    /// After a change by hand the model calls this before the change is in ``SettingsModel/settings``,
    /// so everything is read in the task, once the change is complete.
    func applyOrder() {
        applyOrder(placingOnly: nil)
    }

    /// With `arriving`, icons that only came to Shown, just these get a place, beside their
    /// neighbours in the profile. The others stay where the menu bar has them, also when that
    /// isn't the profile's order.
    private func applyOrder(placingOnly arriving: Set<String>?) {
        guard isStarted, !isStopped, !isSuspended, !isWithoutAccessibility, isOrderAllowed, !owesTakeover else {
            return
        }
        guard revealing == nil else {
            if let arriving {
                waitingArrivals.formUnion(arriving)
            } else {
                needsOrder = true
            }
            return
        }
        needsOrder = false
        waitingArrivals = []
        switchesWaitForOrder = true
        orderCount += 1
        let number = orderCount
        Task { [weak self] in
            guard let self, !self.isStopped else {
                return
            }
            let profileOrder = self.wantedOrder
            var wanted = profileOrder
            if let arriving {
                let new = self.rows(Array(arriving))
                let real = self.order.realOrder.filter { profileOrder.contains($0) && !new.contains($0) }
                if !real.isEmpty {
                    wanted = OrderCheck.joining(new, to: real, real: profileOrder)
                }
            }
            var last: [String]?
            // A newer order takes the place of this one; the engine says which.
            await self.order.apply(
                order: wanted,
                shown: Set(wanted),
                arriving: Set(self.rows(Array(self.hiddenLast.subtracting(self.model.hiddenForSwitches)))),
                thenSwitchOn: { [weak self] in
                    guard let self, self.switchesWaitForOrder else {
                        return
                    }
                    self.switchesWaitForOrder = false
                    if self.hiddenLast != self.model.hiddenForSwitches {
                        self.synchronize()
                    }
                },
                // In a bar that is too full the result can't be checked.
                read: { [weak self] in
                    guard let self, let snapshot = await self.readNow() else {
                        return nil
                    }
                    last = self.realOrder(in: snapshot)
                    return snapshot.isFull ? nil : last
                }
            )
            // What the menu bar shows now is Ice 2's work, not the user's.
            guard number == self.orderCount, self.isOrderAllowed, let seen = self.seenOrder else {
                return
            }
            if let last {
                self.noteAfterWrite(last, seen: seen)
            } else if self.order.state == .cannotCheck {
                self.seenOrderIsOutdated = true
            }
        }
    }

    private func applyWaitingOrder() {
        if needsOrder {
            applyOrder()
        } else if !waitingArrivals.isEmpty {
            applyOrder(placingOnly: waitingArrivals)
        }
    }

    /// One read, or nil when it failed.
    private func readNow() async -> MenuBarAgentClient.Snapshot? {
        guard !isStopped, client.isTrusted() else {
            return nil
        }
        let snapshot = await readOnce(by: .now + client.readWindow).snapshot
        return snapshot.isComplete ? snapshot : nil
    }

    /// The user's answer in the file window for the order: the folder of the file. False when it isn't
    /// that one. Nothing moves: the profile that is on takes over the order the menu bar has (O11).
    func chooseOrderFile(_ url: URL) -> Bool {
        guard !isStopped, order.choose(url) else {
            return false
        }
        takeOverOrder()
        return true
    }

    /// The profile that is on takes over the order the menu bar has, at once or at the next read
    /// that works.
    func takeOverOrder() {
        guard isStarted, !isStopped, isOrderAllowed else {
            return
        }
        owesTakeover = true
        needsOrder = false
        waitingArrivals = []
        Task { [weak self] in
            let snapshot = await self?.readNow()
            guard let self, !self.isStopped, self.owesTakeover else {
                return
            }
            guard let snapshot, let realOrder = self.realOrder(in: snapshot), self.isOrderAllowed else {
                self.needsSettledRead = true
                self.scheduleFollowUp()
                return
            }
            self.takeOver(realOrder)
            self.order.observe(realOrder: realOrder, wanted: self.wantedOrder, isFull: snapshot.isFull)
        }
    }

    private func takeOver(_ realOrder: [String]) {
        owesTakeover = false
        seenOrderIsOutdated = false
        // An icon whose place isn't known keeps the one it has in the profile, and joins once it is.
        let hidden = Set(profileRows.filter(model.hiddenForSwitches.contains))
        if !hasPlacedHidden, seenOrder == nil, let placed = order.placing(hidden, in: realOrder) {
            model.takeOrder(placed, placing: hidden)
            hasPlacedHidden = true
        } else {
            model.takeOrder(realOrder)
        }
        note(realOrder, seen: realOrder)
    }

    /// "Put Back…" under Permissions. False when it didn't work. An order still waiting is dropped.
    func putBackOrder() async -> Bool {
        needsOrder = false
        waitingArrivals = []
        let writes = order.writes
        guard await order.putBack() else {
            // The old order may be in the menu bar all the same, and nobody moved an icon.
            if order.writes != writes, seenOrder != nil {
                seenOrderIsOutdated = true
            }
            return false
        }
        owesTakeover = false
        seenOrder = nil
        seenOrderIsOutdated = false
        unseenRows = []
        unconfirmedMoves = []
        return true
    }

    // MARK: Reveal

    /// Opens a hidden item's menu from the Ice Bar: turns its switch on, waits for the icon,
    /// presses it so its own menu opens at its place in the menu bar, and hides it again once what
    /// the press opened has closed (see ``RevealHold``). Whatever fails, it goes back to hidden.
    ///
    /// The press and the hold are separate. A click always presses the item, also when nothing
    /// hides it. The hold, the wait that keeps the item shown, ends when the item is set to Show,
    /// and its polling stops (see ``synchronize()``).
    func reveal(_ item: MenuBarItem) {
        endReveal()
        guard isStarted, !isStopped, !isSuspended else {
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
            self.applyWaitingOrder()
        }
    }

    /// Ends a reveal at quit, the next reveal or when Accessibility goes: stops its press and its
    /// wait, and forgets the hold. The caller decides what shows next.
    private func endReveal() {
        revealTask?.cancel()
        revealTask = nil
        revealing = nil
    }

    #if DEBUG
    /// For tests: whether no read or order is under way, and none follows the last change.
    var isIdleForTesting: Bool {
        !isRefreshing && !switchesWaitForOrder && (isStopped || (followUpTask == nil && lookTask == nil))
    }

    /// For tests: whether a read is under way, so that another ``refresh()`` does nothing.
    var isRefreshingForTesting: Bool {
        isRefreshing
    }

    /// For tests: the item a reveal holds shown, if any.
    var revealingForTesting: String? {
        revealing
    }
    #endif

    private func pressRevealedItem(_ item: MenuBarItem) async {
        let bundle = item.bundleIdentifier
        let identifiers = item.systemIdentifiers
        // The item needs a moment to reappear; retry until it is in the menu bar. Every window just
        // before the press that works, on any Space, is the baseline (see RevealHold.isOpen).
        let deadline = ContinuousClock.now + Self.appearLimit
        var owner: pid_t = 0
        var before: [RevealHold.Window] = []
        var spaceChanges = 0
        while owner == 0, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
            // Never press after quit, which cancels the task.
            guard !Task.isCancelled else {
                return
            }
            before = windows(onScreenOnly: false)
            spaceChanges = self.spaceChanges
            if let revealPress {
                owner = revealPress(item)
            } else if pressesInFlight.begin() {
                // Once nobody waits for it, a search still under way must not press: quit and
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
        // Set to Show before or while the press ran: the item stays anyway, so there is nothing
        // to wait for.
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
    /// the hold on `id` ends (the item was set to Show).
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
}

extension MenuBarAgentClient {
    /// The Ice icon's id in an order. It is no ``MenuBarItem``: Ice 2 never lists or hides itself.
    static var iceIconID: String { "bundle:\(Constants.bundleIdentifier)" }
}

extension MenuBarAgentClient.Snapshot {
    /// What tells whether an item is still the same icons: the process and how many there are. One
    /// that started again or got a second icon stands where macOS puts it. By id, drawn ones only.
    var signatures: [String: String] {
        rows.filter(Self.isDrawn).reduce(into: [:]) { signatures, row in
            let id = row["bundle"] == Constants.bundleIdentifier ? MenuBarAgentClient.iceIconID : Self.item(row)?.id
            if let id {
                signatures[id] = "\(row["bundle"] ?? "") \(row["pid"] ?? "") \(row["icons"] ?? "")"
            }
        }
    }

    /// Every item in the tree.
    var items: [MenuBarItem] {
        rows.compactMap(Self.item)
    }

    /// The items drawn in a menu bar. One that is switched off can still be in the tree.
    var drawnIDs: Set<String> {
        Set(rows.filter(Self.isDrawn).compactMap { Self.item($0)?.id })
    }

    /// The ids of the icons, the Ice icon's included, or nil when no place could be read: those
    /// in sight from left to right, and those macOS folded away because the bar is too full. Only
    /// one menu bar counts, the one with most of them: places on two displays can't be compared.
    var icons: (visible: [String], folded: [String])? {
        guard let bar else {
            return nil
        }
        let sorted = bar.icons.sorted { ($0.x, $0.id) < ($1.x, $1.id) }
        let isFolded = { (icon: Icon) in bar.overflowRight.map { icon.right <= $0 } ?? false }
        return (sorted.filter { !isFolded($0) }.map(\.id), sorted.filter(isFolded).map(\.id))
    }

    /// Whether macOS folded icons away in that menu bar.
    var isFull: Bool {
        bar?.overflowRight != nil
    }

    private struct Icon {
        let id: String
        let x: Double
        let right: Double
    }

    private var bar: (icons: [Icon], overflowRight: Double?)? {
        var bars: [String: [Icon]] = [:]
        var overflows: [String: Double] = [:]
        for row in rows where Self.isDrawn(row) {
            guard let window = row["window"], let x = row["x"].flatMap(Double.init),
                  let right = row["right"].flatMap(Double.init)
            else {
                continue
            }
            if row["identifier"] == ICEOverflowIdentifier {
                overflows[window] = right
                continue
            }
            let isIceIcon = row["bundle"] == Constants.bundleIdentifier
            guard let id = isIceIcon ? MenuBarAgentClient.iceIconID : Self.item(row)?.id else {
                continue
            }
            bars[window, default: []].append(Icon(id: id, x: x, right: right))
        }
        return bars.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }
            .map { ($0.value, overflows[$0.key]) }
    }

    private static func item(_ row: [String: String]) -> MenuBarItem? {
        MenuBarItem(bundle: row["bundle"], identifier: row["identifier"], name: row["name"] ?? "")
    }

    private static func isDrawn(_ row: [String: String]) -> Bool {
        row["drawn"] != "0"
    }
}
