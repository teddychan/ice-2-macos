//
//  MenuBarOrder.swift
//  Ice
//

import Foundation
import Observation

/// The real order of the menu bar icons, set through the numbers macOS keeps for them.
///
/// Only ``apply(order:shown:arriving:thenSwitchOn:read:)`` and ``putBack()`` write, and only after a click or
/// a drop. Each writes at most once; nothing here tries again or repairs by itself.
@MainActor @Observable final class MenuBarOrder {
    enum State: Equatable {
        /// The user never allowed the file, or put the old order back.
        case locked
        /// The file was allowed, but can't be opened any more.
        case lost
        /// The table isn't one Ice 2 knows, or something else in it changed with a write.
        case unknownContents
        case idle
        /// An order waits until the item opened from the Ice Bar has closed.
        case waitingForItem
        /// The icons that didn't follow, each with the icon it is right of now (nil: the leftmost).
        case didNotMove([String: String?])
        /// The menu bar can't be read, or macOS folded icons away.
        case cannotCheck
        case iceIconOff
    }

    private(set) var state: State = .locked
    /// When the copy for "Put Back…" was saved; nil when there is none.
    private(set) var savedAt: Date?
    /// Whether an earlier copy could not be read. ``savedAt`` is then the date of a newer one, which
    /// holds an order Ice 2 may have changed already.
    private(set) var originalIsLost = false
    /// Items without a certain name in macOS's table, which Ice 2 can't move.
    private(set) var unmatched: Set<String> = []
    /// Item ids left to right, from the last menu bar read. Icons whose place isn't known are left out.
    private(set) var realOrder: [String] = []
    /// Whether macOS had folded icons away at the last read, so the order can't be checked.
    private(set) var isMenuBarFull = false

    /// The icons that stand elsewhere than the profile has them, without a mark that says so.
    private(set) var differing: Set<String> = []

    /// Whether an icon stands elsewhere than the profile has it, with a mark or without, so that General
    /// offers the profile's order.
    var differs: Bool {
        if case .didNotMove = state { true } else { !differing.isEmpty }
    }

    /// Whether the Ice icon is in the menu bar. While it isn't, no order is written.
    var iceIconIsOn = true {
        didSet {
            guard iceIconIsOn != oldValue, hasAccess else {
                return
            }
            set(!iceIconIsOn ? .iceIconOff : itemIsOpen && isApplying ? .waitingForItem : .idle)
        }
    }

    /// Whether an item from the Ice Bar is open. An order waits until it has closed.
    var itemIsOpen = false {
        didSet {
            if !itemIsOpen {
                let waiting = waiting
                self.waiting = []
                waiting.forEach { $0.resume() }
            }
        }
    }

    @ObservationIgnored private let store: MacFileStore
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let ownBundle: String
    /// The app's name as people see it, by bundle identifier. An app whose name isn't known is not moved
    /// (see ``OrderTable/names(of:ownBundle:plainName:)``).
    @ObservationIgnored private let plainName: (String) -> String?
    /// Makes macOS read the table again. The write alone is enough so far.
    @ObservationIgnored private let reread: () -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (TimeInterval) async -> Void

    /// How often the table was written, so that a caller can tell a failure before a write from one after.
    @ObservationIgnored private(set) var writes = 0

    /// Something else changed with a write: nothing is written until the next launch.
    @ObservationIgnored private var stopped = false
    /// The number of the newest action. An older one that still looks at the menu bar says nothing more.
    @ObservationIgnored private var action = 0
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var isPuttingBack = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    /// The icons that didn't follow the last order.
    @ObservationIgnored private var marked: Set<String> = []
    /// Apps whose icons another app's switch hides, with the row they belong to.
    @ObservationIgnored var helpers: [String: String] = [:]
    /// For each row the apps whose icons it had in the menu bar when it was last there.
    @ObservationIgnored private var owners: [String: Set<String>] = [:]
    /// The items ``unmatched`` was worked out for.
    @ObservationIgnored private var matchedFor: Set<String> = []

    init(
        store: MacFileStore,
        folder: URL,
        ownBundle: String,
        plainName: @escaping (String) -> String? = { _ in nil },
        reread: @escaping () -> Void = {},
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.store = store
        self.folder = folder
        self.ownBundle = ownBundle
        self.plainName = plainName
        self.reread = reread
        self.now = now
        self.sleep = sleep
        savedAt = OrderCopy(in: folder)?.savedAt
        originalIsLost = OrderCopy.isDamaged(in: folder)
        if store.hasBookmark(.order) {
            state = store.resolveBookmark(.order) ? stateOfFile() : .lost
        }
    }

    // MARK: Access

    /// Takes the user's answer from the file window: the folder the file is in, because macOS refuses
    /// writes when only the file was picked. False, and nothing is remembered, for any other place.
    func choose(_ url: URL) -> Bool {
        guard !isPuttingBack, store.accepts(url, as: .order), (try? store.saveBookmark(.order)) != nil else {
            return false
        }
        matchedFor = []
        set(stopped ? .unknownContents : stateOfFile())
        return true
    }

    /// Gives the names that still exist the numbers from before the first change, then forgets the
    /// file. False when that didn't work; the copy and the access stay then. Refused while an item
    /// from the Ice Bar is open.
    func putBack() async -> Bool {
        guard hasAccess, !stopped, !isPuttingBack, !itemIsOpen else {
            return false
        }
        guard let copy = OrderCopy(in: folder) else {
            originalIsLost = OrderCopy.isDamaged(in: folder)
            savedAt = nil
            return false
        }
        action += 1
        isPuttingBack = true
        marked = []
        defer {
            isPuttingBack = false
            isApplying = false
        }
        // An item can open during the wait.
        guard await agreement() != nil, !itemIsOpen, let table = OrderTable(store.read(.order)) else {
            set(stateOfFile())
            return false
        }
        let old = copy.numbers.filter { table.numbers[$0.key] != nil && OrderTable.mayWrite($0.key) }
        let wanted = table.setting(old.filter { table.numbers[$0.key] != $0.value })
        if !wanted.isSame(as: table) {
            store.write(wanted.entries, .order)
            writes += 1
            reread()
            guard let after = await agreement(), judge(after, wanted: wanted, changed: Set(old.keys)), after.holds(old) else {
                set(stopped ? .unknownContents : stateOfFile())
                return false
            }
        }
        OrderCopy.remove(from: folder)
        store.removeBookmark(.order)
        savedAt = nil
        originalIsLost = false
        unmatched = []
        matchedFor = []
        set(.locked)
        return true
    }

    private var hasAccess: Bool {
        switch state {
        case .locked, .lost, .unknownContents: false
        default: true
        }
    }

    private func stateOfFile() -> State {
        guard let bytes = try? store.bytes(.order) else {
            return .lost
        }
        guard OrderTable(bytes: bytes) != nil else {
            return .unknownContents
        }
        return iceIconIsOn ? .idle : .iceIconOff
    }

    private func set(_ new: State) {
        if state != new {
            state = new
        }
    }

    // MARK: Applying

    /// Gives the shown icons this order: one write, then one look at the menu bar for up to 2 seconds.
    ///
    /// - Parameters:
    ///   - order: Item ids from left to right. Those not in `shown` keep their numbers.
    ///   - arriving: Icons that `thenSwitchOn` brings into the menu bar; the look waits for them.
    ///   - thenSwitchOn: Called exactly once, after the write or when nothing is written.
    ///   - read: The ids in the menu bar from left to right; nil when it can't be read or is too full.
    func apply(
        order: [String],
        shown: Set<String>,
        arriving: Set<String> = [],
        thenSwitchOn: () -> Void = {},
        read: @escaping () async -> [String]?
    ) async {
        action += 1
        let mine = action
        let wanted = OrderCheck.unique(order).filter(shown.contains)
        let changed = await write(wanted, arriving: arriving, as: mine)
        thenSwitchOn()
        guard let changed, mine == action else {
            return
        }
        await check(wanted, arriving: arriving.intersection(wanted), changed: changed, as: mine, read: read)
        if mine == action {
            isApplying = false
        }
    }

    /// The items that got new numbers; nil when no order may be written now.
    private func write(_ wanted: [String], arriving: Set<String>, as mine: Int) async -> Set<String>? {
        guard !isPuttingBack else {
            return nil
        }
        guard hasAccess, !stopped else {
            return endWithoutCheck()
        }
        var agreed: OrderTable?
        repeat {
            // The Ice icon can go and an item can open during each of these waits.
            while itemIsOpen, iceIconIsOn {
                isApplying = true
                set(.waitingForItem)
                await withCheckedContinuation { waiting.append($0) }
                guard mine == action else {
                    return nil
                }
            }
            guard iceIconIsOn else {
                set(.iceIconOff)
                return endWithoutCheck()
            }
            isApplying = true
            agreed = await agreement()
            guard mine == action else {
                return nil
            }
        } while itemIsOpen || !iceIconIsOn

        let failed = marked.union(differing)
        marked = []
        differ([])
        set(.idle)
        guard let agreed else {
            // Another number may still be on its way to the file, so nothing is written over it.
            let found = stateOfFile()
            set(found)
            return found == .idle ? [] : endWithoutCheck()
        }
        match(Set(wanted), in: agreed)
        var plan = plan(wanted, in: agreed, arriving: arriving)
        if plan.numbers.isEmpty, !failed.isEmpty {
            // For icons that stand wrong although their numbers are right already: they get other numbers in the same order.
            plan = self.plan(wanted, in: agreed, arriving: arriving, renewing: failed)
        }
        guard !plan.numbers.isEmpty, saveCopy(of: agreed) else {
            return []
        }
        // Read again, so that nothing stands between this read and the write.
        guard let table = OrderTable(store.read(.order)) else {
            set(.unknownContents)
            return endWithoutCheck()
        }
        if !table.isSame(as: agreed) {
            plan = self.plan(wanted, in: table, arriving: arriving)
            guard !plan.numbers.isEmpty else {
                return []
            }
        }
        let new = table.setting(plan.numbers)
        store.write(new.entries, .order)
        writes += 1
        reread()
        let after = await agreement()
        guard mine == action else {
            // A newer action may have written since, so this says nothing about this write.
            return nil
        }
        if let after {
            guard judge(after, wanted: new, changed: Set(plan.numbers.keys)) else {
                set(.unknownContents)
                return endWithoutCheck()
            }
        } else {
            let found = stateOfFile()
            if found == .lost || found == .unknownContents {
                set(found)
                return endWithoutCheck()
            }
        }
        return plan.items
    }

    private func endWithoutCheck() -> Set<String>? {
        isApplying = false
        return nil
    }

    private func plan(
        _ wanted: [String], in table: OrderTable, arriving: Set<String>, renewing: Set<String> = []
    ) -> (numbers: [String: Double], items: Set<String>) {
        let wanted = shownOrder(of: wanted)
        let groups = wanted.map { names(ofRow: $0, in: table) }
        let fixed = unmatched.intersection(realOrder)
        let walls = Set(wanted.indices.filter { fixed.contains(wanted[$0]) })
        func numbers(renewing: Set<String>, without left: Set<String> = []) -> [String: Double]? {
            let used = zip(wanted, groups).map { left.contains($0) ? [] : $1 }
            let again = zip(wanted, used).filter { renewing.contains($0.0) }.flatMap(\.1)
            return OrderPlan.changes(in: table, groups: used, renewing: Set(again), walls: walls)
        }
        // The numbers don't tell on which side of a wall an icon stands. The menu bar does.
        // Nor is an old number of a hidden icon right for the ones that got new numbers meanwhile.
        let crossing = OrderCheck.unique(
            (walls.isEmpty ? [] : placedBeside(walls, in: wanted, arriving: arriving))
                + outOfPlace(arriving, in: wanted, numbers: groups.map { $0.compactMap { table.numbers[$0] } })
        )
        let all = numbers(renewing: renewing.union(crossing))
        var left = all == nil ? Set(crossing) : []
        let numbers = all ?? {
            // One of them has no certain place, and stays where it is. The others get theirs.
            for id in crossing where numbers(renewing: renewing.union(crossing).subtracting(left).union([id]), without: left.subtracting([id])) != nil {
                left.remove(id)
            }
            return numbers(renewing: renewing.union(crossing).subtracting(left), without: left) ?? [:]
        }()
        // One that arrives isn't left to its old numbers, which could split it. It goes beside its neighbour.
        let stuck = left.intersection(arriving).subtracting(realOrder)
        if !stuck.isEmpty {
            let beside = OrderCheck.joining(
                Array(stuck), to: wanted.filter { !stuck.contains($0) }, real: wanted.filter { !fixed.contains($0) }
            )
            if beside != wanted {
                return plan(beside, in: table, arriving: arriving, renewing: renewing)
            }
        }
        let items = zip(wanted, groups).filter { $0.1.contains { numbers[$0] != nil } }.map(\.0)
        return (numbers, Set(items))
    }

    /// The icons on the wrong side of a wall, and those that arrive next to one, in the wanted order.
    private func placedBeside(_ walls: Set<Int>, in wanted: [String], arriving: Set<String>) -> [String] {
        let wrong = misplaced(wanted: wanted, suspects: marked)
        let real = Set(realOrder)
        let steady = wanted.indices.filter { !walls.contains($0) && real.contains(wanted[$0]) && !wrong.contains(wanted[$0]) }
        return wanted.indices.filter { index in
            guard arriving.contains(wanted[index]), !real.contains(wanted[index]) else {
                return wrong.contains(wanted[index])
            }
            let left = steady.last { $0 < index } ?? -1, right = steady.first { $0 > index } ?? wanted.count
            return walls.contains { left < $0 && $0 < right }
        }.map { wanted[$0] }
    }

    /// Those of `arriving` with a number that isn't between those of their neighbours in the menu bar. All
    /// their icons get new ones: if some stayed, the neighbours would have to move, and an icon that
    /// can't be moved could end up between two of one app.
    private func outOfPlace(_ arriving: Set<String>, in wanted: [String], numbers: [[Double]]) -> [String] {
        let real = Set(realOrder)
        let steady = wanted.indices.filter { real.contains(wanted[$0]) && !numbers[$0].isEmpty }
        return wanted.indices.filter { index in
            guard arriving.contains(wanted[index]), !real.contains(wanted[index]),
                  let low = numbers[index].min(), let high = numbers[index].max() else {
                return false
            }
            let left = steady.last { $0 < index }.flatMap { numbers[$0].min() } ?? .infinity
            let right = steady.first { $0 > index }.flatMap { numbers[$0].max() } ?? -1
            return high >= left || low <= right
        }.map { wanted[$0] }
    }

    /// The icons that stand elsewhere in the menu bar than in `wanted`, so that one of them has to
    /// move. Never one Ice 2 can't move.
    private func misplaced(wanted: [String], suspects: Set<String>) -> Set<String> {
        OrderCheck.misplaced(real: realOrder, wanted: shownOrder(of: wanted), suspects: suspects, fixed: unmatched)
    }

    /// Looks at the menu bar for up to 2 seconds and reports what is there.
    private func check(
        _ wanted: [String], arriving: Set<String>, changed: Set<String>, as mine: Int, read: () async -> [String]?
    ) async {
        let start = now()
        while true {
            let real = await read()
            guard mine == action else {
                return
            }
            let isLast = now().timeIntervalSince(start) >= 2
            if let real {
                show(real)
                let wrong = misplaced(wanted: wanted, suspects: changed)
                if wrong.isEmpty, isLast || arriving.isSubset(of: real) {
                    set(iceIconIsOn ? .idle : .iceIconOff)
                    return
                }
                if isLast {
                    marked = wrong
                    set(.didNotMove(OrderCheck.places(of: wrong, in: real)))
                    return
                }
            } else if isLast {
                set(.cannotCheck)
                return
            }
            await sleep(0.1)
            guard mine == action else {
                return
            }
        }
    }

    /// Saves the numbers once, before the first change. False when that failed; then nothing may be written.
    private func saveCopy(of table: OrderTable) -> Bool {
        if let copy = OrderCopy(in: folder) {
            savedAt = copy.savedAt
            return true
        }
        originalIsLost = OrderCopy.isDamaged(in: folder)
        guard OrderCopy.setAside(in: folder) else {
            return false
        }
        let copy = OrderCopy(savedAt: now(), numbers: table.numbers)
        guard (try? copy.save(in: folder)) != nil, let saved = OrderCopy(in: folder), saved.numbers == copy.numbers else {
            return false
        }
        savedAt = saved.savedAt
        return true
    }

    // MARK: Reading

    /// The table, when macOS's preference service and the file's own bytes say the same. The service
    /// can give Ice 2 its own refused value back, so it alone is not believed.
    private func agreedTable() -> OrderTable? {
        guard
            let bytes = try? store.bytes(.order),
            let inFile = OrderTable(bytes: bytes),
            let table = OrderTable(store.read(.order)),
            table.isSame(as: inFile)
        else {
            return nil
        }
        return table
    }

    /// ``agreedTable()`` within a second.
    private func agreement() async -> OrderTable? {
        for _ in 0..<10 {
            if let table = agreedTable() {
                return table
            }
            await sleep(0.1)
        }
        return agreedTable()
    }

    /// Whether only the intended names differ after a write. If not, nothing is written until the next launch.
    private func judge(_ after: OrderTable, wanted: OrderTable, changed: Set<String>) -> Bool {
        let others = { (table: OrderTable) in table.entries.filter { !changed.contains($0.key) } as NSDictionary }
        stopped = !others(after).isEqual(others(wanted))
        return !stopped
    }

    private func names(of id: String, in table: OrderTable) -> [String] {
        let bundle = id.hasPrefix("bundle:") ? String(id.dropFirst("bundle:".count)) : nil
        return table.names(of: id, ownBundle: ownBundle, plainName: bundle.flatMap(plainName))
    }

    /// The names of all icons in a row, from left to right. An app that only shares its switch with a helper
    /// can have an old entry of its own and no icon, so the icons seen in the menu bar decide. Before any
    /// was seen, every app of the row that has names counts.
    private func names(ofRow row: String, in table: OrderTable) -> [String] {
        let seen = owners[row]
        let all = (seen ?? Set(helpers.filter { $0.value == row }.keys).union([row])).map { names(of: $0, in: table) }
        guard seen == nil || !all.contains([]) else {
            return []
        }
        return all.flatMap(\.self).sorted { (table.numbers[$0] ?? 0, $1) > (table.numbers[$1] ?? 0, $0) }
    }

    /// Takes the icons a read of the menu bar has.
    func see(_ icons: [String], helpers: [String: String]) {
        self.helpers = helpers
        let rows = Dictionary(grouping: Set(icons)) { helpers[$0] ?? $0 }.mapValues(Set.init)
        if rows.contains(where: { owners[$0.key] != $0.value }) {
            owners.merge(rows) { $1 }
            matchedFor = []
        }
    }

    private func match(_ ids: Set<String>, in table: OrderTable) {
        matchedFor = ids.union(realOrder)
        let new = matchedFor.filter { names(ofRow: $0, in: table).isEmpty }
        if unmatched != new {
            unmatched = new
        }
    }

    private func differ(_ ids: Set<String>) {
        if differing != ids {
            differing = ids
        }
    }

    private func show(_ real: [String]) {
        let real = OrderCheck.unique(real)
        if realOrder != real {
            realOrder = real
        }
    }

    /// Whether an order is being written, checked or put back, so that the menu bar shows Ice 2's
    /// own work.
    var isBusy: Bool { isApplying || isPuttingBack }

    /// The icons that may stand elsewhere than the profile has them, because macOS didn't move them
    /// or Ice 2 can't.
    var heldBack: Set<String> { marked.union(unmatched) }

    /// `wanted` as it can be (see ``OrderCheck/withFixed(_:in:real:)``). The strips show it like this,
    /// and the menu bar is compared with this, so that no difference goes unsaid.
    func shownOrder(of wanted: [String]) -> [String] {
        OrderCheck.withFixed(unmatched, in: wanted, real: realOrder)
    }

    /// Those of `folded`, icons whose places can't be seen, whose place macOS's numbers tell, from
    /// left to right. They stand left of `visible`, which is in the order seen.
    ///
    /// An icon is left out when nothing certain is known: without a number, with several that others
    /// stand between, or with one that would put it among the icons in sight. When the numbers of
    /// those don't say what is seen, macOS hasn't written its table yet, and all are left out.
    func places(of folded: [String], leftOf visible: [String]) -> [String] {
        guard hasAccess, !folded.isEmpty, let table = OrderTable(store.read(.order)) else {
            return []
        }
        let spans = spans(of: Set(folded + visible), in: table)
        guard let inSight = numbers(of: visible, spans) else {
            return []
        }
        return OrderCheck.unique(folded)
            .compactMap { id in spans[id].map { (id: id, number: $0.lowerBound) } }
            .filter { $0.number > inSight.first ?? -1 }
            .sorted { $0.number > $1.number }
            .map(\.id)
    }

    /// `real` with those of `hidden` that macOS has a number for where they stood when they were last shown.
    /// Nil when macOS's table can't be read.
    func placing(_ hidden: Set<String>, in real: [String]) -> [String]? {
        guard hasAccess, let table = OrderTable(store.read(.order)) else {
            return nil
        }
        // An app with several icons stands at its leftmost one.
        func numbers(_ ids: [String]) -> [String: Double] {
            let known = ids.compactMap { id in names(ofRow: id, in: table).first.flatMap { table.numbers[$0] }.map { (id, $0) } }
            return Dictionary(known) { first, _ in first }
        }
        return OrderCheck.placing(numbers(Array(hidden)), in: real, known: numbers(real))
    }

    /// Those of `moved`, icons the user moved, for which macOS's table may still have the old number:
    /// until it says the same as an order in which they are in sight. Not an icon that is gone, or
    /// that has no number at all.
    func unconfirmed(_ moved: Set<String>, visible: [String], folded: [String]) -> Set<String> {
        let moved = moved.intersection(visible + folded)
        guard hasAccess, !moved.isEmpty, let table = OrderTable(store.read(.order)) else {
            return moved
        }
        let spans = spans(of: Set(folded + visible), in: table)
        let agrees = numbers(of: visible, spans) != nil
        return moved.filter { id in
            !names(of: id, in: table).isEmpty && !(agrees && visible.contains(id) && spans[id] != nil)
        }
    }

    /// The numbers of each icon, without those that others stand between.
    private func spans(of ids: Set<String>, in table: OrderTable) -> [String: ClosedRange<Double>] {
        var spans: [String: ClosedRange<Double>] = [:]
        for id in ids {
            let numbers = names(of: id, in: table).compactMap { table.numbers[$0] }
            if let low = numbers.min(), let high = numbers.max() {
                spans[id] = low...high
            }
        }
        return spans.filter { id, span in
            !spans.contains { $0.key != id && $0.value.overlaps(span) }
        }
    }

    /// The numbers of the icons in sight, or nil when they don't say what is seen.
    private func numbers(of visible: [String], _ spans: [String: ClosedRange<Double>]) -> [Double]? {
        let numbers = visible.filter { !marked.contains($0) }.compactMap { spans[$0]?.lowerBound }
        return zip(numbers, numbers.dropFirst()).allSatisfy(>) ? numbers : nil
    }

    // MARK: Watching

    /// Takes a later read of the menu bar: which icons stand where the profile has them now. Never
    /// writes. What the user moved is in the profile by then (see ``OrderMoves``). With `isPending` it may
    /// not be yet, so nothing is said about another order.
    func observe(realOrder real: [String]?, wanted: [String], isFull: Bool, isPending: Bool = false) {
        let old = realOrder
        if let real {
            show(real)
        }
        if isMenuBarFull != isFull {
            isMenuBarFull = isFull
        }
        guard hasAccess, !isBusy, iceIconIsOn else {
            if !isBusy {
                differ([])
            }
            return
        }
        guard let real else {
            set(.cannotCheck)
            return
        }
        // The file is read again only when there is something new to find in it.
        let ids = Set(real).union(wanted)
        if !ids.isSubset(of: matchedFor) || (!unmatched.isEmpty && old != realOrder), let table = OrderTable(store.read(.order)) {
            match(ids, in: table)
        }
        let wrong = misplaced(wanted: wanted, suspects: marked)
        // In a bar that is too full only icons with a known place are in `real`, and nothing has a mark.
        differ(isPending ? [] : isFull ? wrong : wrong.subtracting(marked))
        guard !isFull else {
            set(.cannotCheck)
            return
        }
        marked.formIntersection(wrong)
        set(marked.isEmpty ? .idle : .didNotMove(OrderCheck.places(of: marked, in: real)))
    }
}
