//
//  MenuBarSwitches.swift
//  Ice
//

import Foundation
import Observation
import os

/// What a row says about its switch.
enum ItemSwitchNote: Equatable, Sendable {
    /// macOS has no switch for this app, or none that is certainly its own.
    case noSwitch
    /// A macOS item whose switch isn't known, or holds a value Ice 2 doesn't know.
    case cannotHide
    /// Set to Hide or Invisible, but in the menu bar (K6, K7).
    case showing
    /// Set to Show, but turned off in System Settings (K2).
    case offInSystemSettings
}

/// Hides menu bar items with the switches macOS has under System Settings ▸ Menu Bar.
///
/// macOS keeps a switch as it is when Ice 2 ends. So whatever Ice 2 turns off goes into the
/// record on disk first, and ``handBackAll()`` puts it back.
@MainActor @Observable final class MenuBarSwitches {
    /// Whether apps can be hidden. macOS's own items need no file.
    private(set) var access: FileAccess = .notChosen
    /// By ``MenuBarItem`` id.
    private(set) var notes: [String: ItemSwitchNote] = [:]
    /// Hidden items are off, and the record that would say whose doing that is was damaged or
    /// lost (K9). Nothing changes until ``turnOnUnknown()``, or until none of them is off.
    private(set) var recordNeedsAnswer = false
    /// Another copy of Ice 2 turns the switches, so this one doesn't.
    private(set) var otherCopyRunning = false
    /// The id of an app that another app's switch hides, with the id of the row it belongs to (M3).
    private(set) var groups: [String: String] = [:]

    /// None of the switches just turned off took effect: macOS's menu bar process has stopped
    /// following them. ``refreshMenuBar()`` helps.
    private(set) var menuBarIsStuck = false

    /// A switch Ice 2 turned, until the menu bar shows whether it followed.
    private struct Turn {
        let isOn: Bool, wasDrawn: Bool
        var time: Date
    }

    private struct Choices: Equatable {
        var hidden: Set<String>, shown: Set<String>, revealing: String?
    }

    /// How long an icon may take to leave the menu bar (K6).
    static let timeToLeave: TimeInterval = 2
    /// The menu bar process is ended at most once in this time.
    static let timeBetweenRefreshes: TimeInterval = 30

    @ObservationIgnored private let store: MacFileStore
    @ObservationIgnored private let ownBundles: Set<String>
    @ObservationIgnored private let file: SwitchRecordFile
    @ObservationIgnored private let lockURL: URL
    @ObservationIgnored private let now: () -> Date

    @ObservationIgnored private var lock: SwitchLock?
    /// Items hidden in any profile, from the launch on; nil before it.
    @ObservationIgnored private var hiddenAnywhere: Set<String>?
    @ObservationIgnored private var choices: Choices?
    @ObservationIgnored private var session = SwitchSession()
    /// When each switch was turned off.
    @ObservationIgnored private var turnedOffAt: [String: Date] = [:]
    @ObservationIgnored private var unseenTurns: [String: Turn] = [:]
    @ObservationIgnored private let restartMenuBar: () -> Bool
    @ObservationIgnored private var refreshedAt: Date?
    /// Hidden, switched off, and still in the menu bar (K6).
    @ObservationIgnored private var stuck: Set<String> = []
    @ObservationIgnored private var onScreen: Set<String> = []
    /// The app list as last read; nil when it can't be used.
    @ObservationIgnored private var list: AppSwitchList?
    /// The data ``list`` was made from, so that the same data isn't taken apart again.
    @ObservationIgnored private var listData: Data?
    @ObservationIgnored private var isFileOpen = false
    /// macOS refused a write. The preference service then gives this process its own refused
    /// value until it ends, so only the file's bytes count.
    @ObservationIgnored private var trustsOnlyBytes = false
    /// The last write of the app list didn't begin, because the file couldn't be confirmed. macOS
    /// does that at the first start of a new build, for some seconds (seen on 27.3.1).
    @ObservationIgnored private var listWaits = false
    /// How often ``check(onScreen:)`` asked for that write again.
    @ObservationIgnored private var listTries = 0
    static let maxListTries = 5
    @ObservationIgnored private let logger = Logger(subsystem: Constants.bundleIdentifier, category: "Switches")
    /// An entry changed in more than its switch with a write. The app list isn't written until
    /// the next launch, and ``access`` says so.
    @ObservationIgnored private var hasStoppedWriting = false

    init(
        store: MacFileStore,
        folder: URL,
        ownBundles: Set<String>,
        defaults: UserDefaults,
        restartMenuBar: @escaping () -> Bool = { false },
        record: SwitchRecordFile? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.ownBundles = ownBundles
        self.restartMenuBar = restartMenuBar
        file = record ?? SwitchRecordFile(folder: folder, defaults: defaults)
        lockURL = SwitchLock.url(for: folder)
        self.now = now
    }

    // MARK: Launch and end

    /// Takes the lock, reads the record and looks whether it needs an answer. Turns nothing.
    func start(hiddenInAnyProfile: Set<String>) {
        hiddenAnywhere = hiddenInAnyProfile
        if takeLock() { look() } else { readList() }
        updateNotes()
    }

    /// Lets another copy turn the switches. Changes none: ``handBackAll()`` comes first.
    func stop() {
        lock = nil
        hiddenAnywhere = nil
        choices = nil
        session = SwitchSession()
        unseenTurns = [:]
        turnedOffAt = [:]
        stuck = []
    }

    private func takeLock() -> Bool {
        guard hiddenAnywhere != nil else { return false }
        guard lock == nil else { return true }
        do {
            lock = try SwitchLock(lockURL)
            set(\.otherCopyRunning, false)
            // Only now: the other copy may have changed it until it ended.
            file.open()
            return true
        } catch {
            set(\.otherCopyRunning, error == .otherCopy)
            return false
        }
    }

    // MARK: Choices

    /// Makes the switches follow the choices, with at most one write of the app list (K5).
    /// `revealing` is the item open from the Ice Bar. `shown` are the items with a choice of
    /// Show: when icons share a switch, one of these keeps it on (M3).
    func apply(hidden: Set<String>, revealing: String?, shown: Set<String> = []) {
        let new = Choices(hidden: hidden, shown: shown, revealing: revealing)
        if new != choices { listTries = 0 }
        choices = new
        applyChoices()
    }

    private func applyChoices() {
        guard takeLock() else { return }
        look()
        defer { updateNotes() }
        guard let choices, !recordNeedsAnswer else { return }
        let wanted = wantedOff()
        session.refused = []
        session.keepOnly(wanted)
        let plan = makePlan(wanted)
        session.leftOn.formUnion(plan.leaveOn)
        session.revealed.subtract(plan.forget)
        forget(plan.forget)
        turn(off: plan.turnOff, on: plan.handBack.union(plan.reveal), keeping: plan.reveal)
        session.revealed.formIntersection(choices.revealing.flatMap { row(for: $0) }.map { [$0] } ?? [])
        noteSeenOff(wanted)
        turnedOffAt = turnedOffAt.filter { wanted.contains($0.key) }
        stuck.formIntersection(wanted)
    }

    /// Tries again to hide an item whose row says that it is showing (K6, K7).
    func hideAgain(_ id: String) {
        guard let row = row(for: id) else { return }
        // What is open from the Ice Bar stays known: if it is off, the user did that.
        session.seenOff.remove(row)
        session.leftOn.remove(row)
        if stuck.remove(row) != nil, takeLock(), !recordNeedsAnswer, file.record.values[row] != nil {
            // The switch is off already, so only turning it on and off again can do anything.
            turn(off: [], on: [row], keeping: [row])
        }
        applyChoices()
    }

    /// The row's button for an item that is off in System Settings; the same as choosing Show.
    func turnOn(_ id: String) {
        setToShowByHand(id)
    }

    /// The user set this item to Show: the one time a switch goes on that Ice 2 didn't turn off (K2).
    func setToShowByHand(_ id: String) {
        guard takeLock() else { return }
        look()
        guard let row = row(for: id), !isOwn(row) else { return updateNotes() }
        let members = members(of: row).union([id])
        choices?.hidden.subtract(members)
        choices?.shown.formUnion(members)
        session.forget(row)
        stuck.remove(row)
        let neededAnswer = recordNeedsAnswer
        if status(row) == .off { turn(off: [], on: [row]) }
        look()
        // It was the last one nobody could account for.
        if neededAnswer, !recordNeedsAnswer { return applyChoices() }
        updateNotes()
    }

    // MARK: A damaged or lost record

    /// Turns on every hidden item that is off and that nobody can account for, and then follows
    /// the choices, now with a record (K9).
    func turnOnUnknown() {
        // The click answers only a question that was on screen.
        guard recordNeedsAnswer, takeLock() else { return }
        look()
        guard recordNeedsAnswer else { return updateNotes() }
        let rows = unaccountedFor()
        rows.forEach { session.forget($0) }
        turn(off: [], on: rows)
        applyChoices()
    }

    private func unaccountedFor(_ record: SwitchRecord? = nil) -> Set<String> {
        let record = record ?? file.record
        let rows = Set((hiddenAnywhere ?? []).compactMap { row(for: $0) })
        return rows.filter { record.values[$0] == nil && !isOwn($0) && status($0) == .off }
    }

    // MARK: Handing back

    /// Puts back everything Ice 2 turned off, and returns the ids of what isn't back. Without the
    /// lock nothing is turned, but what the record on disk holds is still off.
    @discardableResult func handBackAll() -> [String] {
        guard lock != nil else {
            let record = file.peek()
            readList()
            return Set(record.values.keys).union(record.isUnanswered ? unaccountedFor(record) : []).sorted()
        }
        choices = nil
        look()
        let plan = makePlan([])
        forget(plan.forget)
        turn(off: [], on: plan.handBack)
        session = SwitchSession(leftOn: session.leftOn)
        turnedOffAt = [:]
        stuck = []
        updateNotes()
        return Set(file.record.values.keys).union(recordNeedsAnswer ? unaccountedFor() : []).sorted()
    }

    // MARK: Looking

    /// Compares a read of the menu bar, by item id, with the choices (K6, K7). Turns nothing.
    /// Returns whether there is now something to apply: an app got its switch, the other copy
    /// ended, or the question about the record is settled.
    @discardableResult func check(onScreen: Set<String>) -> Bool {
        self.onScreen = onScreen
        let hadLock = lock != nil, neededAnswer = recordNeedsAnswer
        guard takeLock() else { return false }
        look()
        defer { updateNotes() }
        guard let choices, !recordNeedsAnswer else { return false }
        guard hadLock, !neededAnswer else { return true }
        let wanted = wantedOff()
        noteSeenOff(wanted)
        let plan = makePlan(wanted)
        session.leftOn.formUnion(plan.leaveOn)
        session.revealed.subtract(plan.forget)
        forget(plan.forget)

        let drawn = Set(onScreen.compactMap { row(for: $0) })
        let latest = now().addingTimeInterval(-Self.timeToLeave)
        stuck = wanted.filter { row in
            drawn.contains(row) && row != choices.revealing.flatMap { self.row(for: $0) } && file.record.values[row] != nil
                && status(row) == .off && (turnedOffAt[row] ?? .distantPast) <= latest
        }
        followTurns(drawn: drawn, latest: latest)
        if listWaits, listTries < Self.maxListTries, wanted.contains(where: { Self.isApp($0) && status($0) == .on }) {
            listTries += 1
            return true
        }
        return plan.turnOff.contains { MacItemSwitch.byItemID[$0] != nil || canWriteList }
    }

    /// Works out from the switches turned lately whether the menu bar follows them at all.
    private func followTurns(drawn: Set<String>, latest: Date) {
        let followed = unseenTurns.filter { $0.value.wasDrawn != $0.value.isOn && drawn.contains($0.key) == $0.value.isOn }
        if let last = followed.values.map(\.time).max() {
            set(\.menuBarIsStuck, false)
            // The others of that time are icons that don't follow, not a menu bar that doesn't.
            unseenTurns = unseenTurns.filter { $0.value.time > last }
        }
        // An icon that wasn't there before and isn't now says nothing.
        unseenTurns = unseenTurns.filter { !$0.value.isOn || !$0.value.wasDrawn }
        if unseenTurns.contains(where: { !$0.value.isOn && drawn.contains($0.key) && $0.value.time <= latest }) {
            set(\.menuBarIsStuck, true)
        }
    }

    /// Ends macOS's menu bar process, which starts again by itself and then follows the switches.
    /// Only for the user's click. Returns false when nothing was done.
    @discardableResult func refreshMenuBar() -> Bool {
        let time = now()
        if let refreshedAt, abs(time.timeIntervalSince(refreshedAt)) < Self.timeBetweenRefreshes { return false }
        guard restartMenuBar() else { return false }
        refreshedAt = time
        // Every icon gets its time to leave again.
        for row in turnedOffAt.keys { turnedOffAt[row] = time }
        for row in unseenTurns.keys { unseenTurns[row]?.time = time }
        stuck = []
        updateNotes()
        return true
    }

    private func look() {
        readList()
        guard file.record.isUnanswered else {
            set(\.recordNeedsAnswer, false)
            return
        }
        let isOpen = !unaccountedFor().isEmpty
        set(\.recordNeedsAnswer, isOpen)
        // Without the file, the apps are still to be looked at.
        if !isOpen, access == .allowed { try? file.update { $0.isUnanswered = false } }
    }

    private func noteSeenOff(_ wanted: Set<String>) {
        session.seenOff.formUnion(wanted.filter { !session.revealed.contains($0) && status($0) == .off })
        // An app whose entry is new gets its choice applied, whatever was there before.
        session.seenOff = session.seenOff.filter { status($0) != .gone }
        session.leftOn = session.leftOn.filter { status($0) != .gone }
    }

    private func makePlan(_ wanted: Set<String>) -> SwitchPlan {
        SwitchPlan(
            wanted: wanted,
            revealing: choices?.revealing.flatMap { row(for: $0) },
            record: file.record.values,
            session: session,
            status: status
        )
    }

    /// The rows whose switch the choices want off.
    private func wantedOff() -> Set<String> {
        guard let choices else { return [] }
        let shown = Set(choices.shown.subtracting(choices.hidden).compactMap { row(for: $0) })
        return Set(choices.hidden.compactMap { row(for: $0) }).subtracting(shown).filter { !isOwn($0) }
    }

    /// The row whose switch hides this item, when that is certain.
    private func row(for id: String) -> String? {
        if MacItemSwitch.byItemID[id] != nil { return id }
        guard !MacItemSwitch.withoutSwitch.contains(id), let app = Self.app(id) else { return nil }
        return list?.entry(for: app).map(Self.id)
    }

    private func members(of row: String) -> Set<String> {
        Set(groups.filter { $0.value == row }.keys).union([row])
    }

    /// Whether the switch would take Ice 2's own icon along (M4).
    private func isOwn(_ row: String) -> Bool {
        guard MacItemSwitch.byItemID[row] == nil, let app = Self.app(row) else { return false }
        return !(list?.programs(of: app) ?? [app]).filter { ownBundles.contains($0) || Constants.isIceBundleID($0) }.isEmpty
    }

    private func status(_ row: String) -> SwitchStatus {
        if let item = MacItemSwitch.byItemID[row] {
            guard let value = item.judge(store.readSetting(item.setting)) else { return .unclear }
            return value == item.off ? .off : .on
        }
        guard let list, let app = Self.app(row) else { return .unclear }
        return list.status(of: app)
    }

    private static func app(_ id: String) -> String? { id.hasPrefix("bundle:") ? String(id.dropFirst(7)) : nil }
    private static func isApp(_ row: String) -> Bool { MacItemSwitch.byItemID[row] == nil }
    private static func id(_ app: String) -> String { "bundle:\(app)" }

    // MARK: Turning

    /// Turns switches, the ones to turn off only once they are safely in the record (K1). What is
    /// on afterwards leaves the record, except `keeping`.
    private func turn(off: Set<String>, on: Set<String>, keeping: Set<String> = []) {
        guard !off.isEmpty || !on.isEmpty else { return }
        // Without the file, an app's switch can't be turned, so there is nothing to record.
        var off = off.filter { MacItemSwitch.byItemID[$0] != nil || canWriteList }
        var found: [String: SwitchValue] = [:]
        for row in off {
            if let item = MacItemSwitch.byItemID[row] {
                found[row] = item.judge(store.readSetting(item.setting))
            } else {
                found[row] = .flag(true)
            }
        }
        off = off.filter { found[$0] != nil }
        do {
            try file.update { $0.values.merge(found) { $1 } }
        } catch {
            session.refused.formUnion(off)
            off = []
        }

        var flags: [String: Bool] = [:], turned: Set<String> = []
        for row in off.union(on) {
            let isOn = on.contains(row)
            if let item = MacItemSwitch.byItemID[row] {
                let value = isOn ? file.record.values[row] ?? item.shown : item.off
                if turn(item, to: value, from: isOn ? item.off : found[row]) { turned.insert(row) }
            } else if let app = Self.app(row) {
                flags[app] = isOn
            }
        }
        turned.formUnion(writeList(flags).map(Self.id))

        var done: Set<String> = []
        let drawn = Set(onScreen.compactMap { row(for: $0) }), time = now()
        for row in off {
            session.revealed.remove(row)
            switch status(row) {
            case .off where turned.contains(row):
                turnedOffAt[row] = time
                unseenTurns[row] = Turn(isOn: false, wasDrawn: drawn.contains(row), time: time)
            case .off:
                // The user was faster, so it is theirs.
                done.insert(row)
            case .on where !trustsOnlyBytes || MacItemSwitch.byItemID[row] != nil:
                session.refused.insert(row)
                done.insert(row)
            default:
                // Perhaps the write still arrives. The record keeps it until the next look.
                session.refused.insert(row)
            }
        }
        for row in on {
            let now = status(row)
            if keeping.contains(row) {
                if now == .on { session.revealed.insert(row) }
            } else if now == .on || now == .gone {
                done.insert(row)
            }
            if now == .on {
                session.seenOff.remove(row)
                stuck.remove(row)
                if turned.contains(row) { unseenTurns[row] = Turn(isOn: true, wasDrawn: drawn.contains(row), time: time) }
            }
        }
        forget(done)
    }

    private func turn(_ item: MacItemSwitch, to value: SwitchValue, from old: SwitchValue?) -> Bool {
        // Someone else may have changed it since it was looked at.
        guard item.judge(store.readSetting(item.setting)) == old else { return false }
        store.writeSetting(value.written, item.setting)
        return true
    }

    private func forget(_ rows: Set<String>) {
        guard !rows.isEmpty else { return }
        // When this fails, the record names a switch that is on, and the next look drops it.
        try? file.update { record in rows.forEach { record.values[$0] = nil } }
    }

    // MARK: The app list

    private var canWriteList: Bool { access == .allowed && !hasStoppedWriting }

    /// Turns these apps' switches in one write, and returns the ones it wrote. The list is read
    /// right before, and nothing happens between that read and the write.
    private func writeList(_ flags: [String: Bool]) -> [String] {
        guard !flags.isEmpty, canWriteList else { return [] }
        listWaits = false
        for _ in 0..<3 {
            guard let data = settledData(), let old = AppSwitchList(data) else { break }
            let changes = flags.filter { old.status(of: $0.key) == ($0.value ? .off : .on) }
            guard !changes.isEmpty else {
                take(data)
                return []
            }
            guard let new = old.setting(changes).encoded() else { return [] }
            guard store.read(.switches) as? Data == data else { continue }
            store.write(new, .switches)

            guard let after = settledData() else {
                logger.error("macOS didn't take a write of the app list")
                trustsOnlyBytes = true
                readList()
                return Array(changes.keys)
            }
            take(after)
            // Whether the write arrived or not, no entry may differ in anything but these switches.
            if let list, let wanted = AppSwitchList(new), !list.setting(changes).keepsEntries(of: wanted) {
                hasStoppedWriting = true
                set(\.access, .unknownContents)
            }
            if !changes.allSatisfy({ list?.status(of: $0.key) == ($0.value ? .on : .off) }) {
                logger.error("a write of the app list didn't arrive")
            }
            return Array(changes.keys)
        }
        let canRead = store.read(.switches) != nil, canReadFile = (try? store.bytes(.switches)) != nil
        logger.error("the app list isn't settled, nothing written (service \(canRead), file \(canReadFile))")
        listWaits = true
        readList()
        return []
    }

    private func readList() {
        if !isFileOpen {
            guard store.hasBookmark(.switches) else { return lose(.notChosen) }
            guard store.resolveBookmark(.switches) else { return lose(.lost) }
            isFileOpen = true
        }
        if trustsOnlyBytes {
            // Nil when the file can't be opened.
            guard let bytes = try? store.bytes(.switches) else { return lose(.lost) }
            return take(Self.value(in: bytes))
        }
        guard let value = store.read(.switches) else {
            return lose((try? store.bytes(.switches)) == nil ? .lost : .unknownContents)
        }
        take(value as? Data)
    }

    private func take(_ data: Data?) {
        // After a write that went wrong the list is still read, for the notes, but not written.
        let access = hasStoppedWriting ? FileAccess.unknownContents : .allowed
        if let data, data == listData, list != nil {
            set(\.access, access)
            return
        }
        guard let data, let found = AppSwitchList(data) else { return lose(.unknownContents) }
        list = found
        listData = data
        set(\.access, access)
        set(\.groups, Dictionary(uniqueKeysWithValues: found.helpers.map { (Self.id($0.key), Self.id($0.value)) }))
    }

    private func lose(_ access: FileAccess) {
        list = nil
        listData = nil
        set(\.access, access)
        set(\.groups, [:])
    }

    /// The list once the preference service and the file's own bytes agree; nil when they don't
    /// for a second.
    private func settledData() -> Data? {
        let tries = trustsOnlyBytes ? 1 : 20
        for attempt in 1...tries {
            if let data = store.read(.switches) as? Data, let bytes = try? store.bytes(.switches), data == Self.value(in: bytes) {
                trustsOnlyBytes = false
                return data
            }
            if attempt < tries { store.pause(0.05) }
        }
        return nil
    }

    private static func value(in bytes: Data) -> Data? {
        (try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])?[MacFile.switches.key] as? Data
    }

    // MARK: Access

    /// Takes the user's answer from the file window, remembers it, and applies the choices.
    /// Returns false, with nothing remembered, for anything but the expected folder (F2).
    func choose(_ url: URL) -> Bool {
        guard store.accepts(url, as: .switches), (try? store.saveBookmark(.switches)) != nil else { return false }
        guard store.resolveBookmark(.switches) else {
            store.removeBookmark(.switches)
            return false
        }
        isFileOpen = true
        if hiddenAnywhere == nil { readList() } else { applyChoices() }
        return true
    }

    /// For "Continue" when the user gave Full Disk Access: then nothing needs picking (F5). The
    /// file is looked at only here, never before the click.
    func useWithoutPicking() -> Bool {
        guard (try? store.bytes(.switches)) != nil else { return false }
        return choose(store.folder(.switches))
    }

    // MARK: Notes

    private func updateNotes() {
        var notes: [String: ItemSwitchNote] = [:]
        let hidden = choices?.hidden ?? [], wanted = wantedOff()
        var ids = hidden.union(choices?.shown ?? []).union(onScreen).union(MacItemSwitch.all.map(\.id))
        ids.formUnion(MacItemSwitch.withoutSwitch)
        if let list {
            ids.formUnion(list.apps.map(Self.id))
            ids.formUnion(groups.keys)
        }
        // Each switch is read once, however many ids share it.
        var known: [String: SwitchStatus] = [:]
        for id in ids {
            if MacItemSwitch.withoutSwitch.contains(id) {
                notes[id] = .cannotHide
                continue
            }
            guard let row = row(for: id) else {
                if list != nil, let app = Self.app(id), !ownBundles.contains(app), !Constants.isIceBundleID(app) {
                    notes[id] = .noSwitch
                }
                continue
            }
            let now = known[row] ?? status(row)
            known[row] = now
            if now == .unclear {
                notes[id] = MacItemSwitch.byItemID[id] == nil ? .noSwitch : .cannotHide
            } else if wanted.contains(row) {
                let isLeftOn = now == .on && (hasStoppedWriting && Self.isApp(row) || session.leftOn.contains(row) || session.refused.contains(row))
                if isLeftOn || (stuck.contains(row) && !menuBarIsStuck) { notes[id] = .showing }
            } else if now == .off, file.record.values[row] == nil, !isOwn(row), choices != nil {
                notes[id] = .offInSystemSettings
            }
        }
        set(\.notes, notes)
    }

    /// Tells observers only about real changes.
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<MenuBarSwitches, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}
