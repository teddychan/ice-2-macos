//
//  FakeMenuBar.swift
//  IceTests
//

import Foundation
import os
@testable import Ice_2

/// Stands in for MenuBarAgent: hands out the queued snapshots (the last one repeats) and counts
/// the reads.
final class FakeMenuBarAgent: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [MenuBarAgentClient.Snapshot]
    private var readsBegun = 0
    private var trusted = true

    private var answering: (@Sendable () -> MenuBarAgentClient.Snapshot)?

    /// Answers reads instead of the queue, when set. Called without the lock, off the main actor.
    var answer: (@Sendable () -> MenuBarAgentClient.Snapshot)? {
        get { lock.withLock { answering } }
        set { lock.withLock { answering = newValue } }
    }

    init(_ snapshots: [MenuBarAgentClient.Snapshot] = [FakeMenuBarAgent.complete]) {
        queue = snapshots
    }

    var isTrusted: Bool {
        get { lock.withLock { trusted } }
        set { lock.withLock { trusted = newValue } }
    }

    var reads: Int {
        lock.withLock { readsBegun }
    }

    func setSnapshots(_ snapshots: [MenuBarAgentClient.Snapshot]) {
        lock.withLock { queue = snapshots }
    }

    /// While held, a read counts itself and then waits for ``releaseReads()``, so a test acts while
    /// one is surely in flight. A fixed delay let a slow runner wake the test after the read.
    private let gate = NSCondition()
    private var readsHeld = false
    private var readsBeforeHold = 0
    private var readsWaiting = 0

    var hasReadsWaiting: Bool {
        gate.withLock { readsWaiting > 0 }
    }

    /// `after` lets that many reads through first.
    func holdReads(after count: Int = 0) {
        gate.withLock {
            readsHeld = true
            readsBeforeHold = count
        }
    }

    func releaseReads() {
        gate.withLock {
            readsHeld = false
            gate.broadcast()
        }
    }

    private func next() -> MenuBarAgentClient.Snapshot {
        let (answer, queued) = lock.withLock {
            readsBegun += 1
            return (answering, answering == nil && queue.count > 1 ? queue.removeFirst() : queue[0])
        }
        let snapshot = answer?() ?? queued
        gate.withLock {
            if readsHeld, readsBeforeHold > 0 {
                readsBeforeHold -= 1
                return
            }
            readsWaiting += 1
            while readsHeld {
                gate.wait()
            }
            readsWaiting -= 1
        }
        return snapshot
    }

    /// Tells the controller made last what the user does in the menu bar.
    @MainActor private(set) var notice: (MenuBarAgentClient.Hint) -> Void = { _ in }

    func client(settle: Duration = .zero) -> MenuBarAgentClient {
        var client = MenuBarAgentClient(isTrusted: { [self] in isTrusted }, snapshot: { [self] _ in next() })
        client.settleTime = settle
        client.readRetryDelay = .milliseconds(20)
        client.arrivalTime = .zero
        client.secondLookDelay = .milliseconds(20)
        client.watchForDrags = { [self] in
            notice = $0
            return {}
        }
        // Long, so that a slow runner never ends a read a test holds.
        client.readWindow = .seconds(30)
        return client
    }

    /// A complete read of these icons, from left to right, with the clock at the end.
    static func bar(_ ids: [String]) -> MenuBarAgentClient.Snapshot {
        var rows = ids.enumerated().map { index, id in
            var row = ["name": id, "drawn": "1", "window": "1", "x": "\(100 + index * 30)", "right": "\(120 + index * 30)"]
            if let number = MenuBarItem(id: id, name: "")?.systemNumber {
                row["identifier"] = "com.apple.menuextra." + (MenuBarItem.systemKeys[number] ?? "")
            } else {
                row["bundle"] = String(id.dropFirst("bundle:".count))
            }
            return row
        }
        rows.append(["identifier": "com.apple.menuextra.clock", "name": "Clock", "drawn": "1", "window": "1", "x": "900"])
        return MenuBarAgentClient.Snapshot(rows: rows, isComplete: true)
    }

    /// ``bar(_:)`` that is too full: `folded` are stacked at macOS's button, left of the others.
    static func fullBar(folded: [String], visible: [String]) -> MenuBarAgentClient.Snapshot {
        var snapshot = bar(folded + visible)
        for index in folded.indices {
            // The wrong way round, and with one right edge.
            snapshot.rows[index]["x"] = "\(80 - index)"
            snapshot.rows[index]["right"] = "99"
        }
        snapshot.rows.append([
            "identifier": ICEOverflowIdentifier, "name": "", "drawn": "1", "window": "1", "x": "82", "right": "100",
        ])
        return snapshot
    }

    static let complete = bar([])
    static let withBluetooth = bar(["system:1"])
    static let incomplete = MenuBarAgentClient.Snapshot(rows: [], isComplete: false, reason: "test")
    /// Incomplete for a reason another read may not meet (a timeout, say).
    static let transient = MenuBarAgentClient.Snapshot(
        rows: [], isComplete: false, reason: "test", mayBeTransient: true
    )
}

/// Stands in for macOS's two files and the settings of its own items. Nothing here is on disk but
/// Ice 2's own record, in a temporary folder.
@MainActor
final class FakeMac {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("FakeMac-\(UUID().uuidString)")
    var folder: URL { home.appendingPathComponent("Support") }

    /// The switches in the file for hiding.
    /// Helper → the app whose switch it shares.
    var helpers: [String: String] = [:] {
        didSet { listData = nil }
    }
    private(set) var apps: [(bundle: String, isOn: Bool)] = [] {
        didSet {
            listData = nil
            redraw()
        }
    }
    /// Packed once per change: packing the same entries again may give other bytes.
    private var listData: Data?
    /// The apps drawn in the menu bar, from left to right, for a read from any thread.
    nonisolated let bar = OSAllocatedUnfairLock(initialState: [String]())
    private var isChosen: Set<MacFile> = []
    var canOpen = true
    private var settings: [MacSetting: Any] = [:]
    private var positions: [String: Any] = ["module:Clock": 0, "module:Bluetooth": 100] {
        didSet { redraw() }
    }
    /// What macOS makes of an order right after it was written.
    var afterOrderWrite: ((inout [String: Any]) -> Void)?
    /// Every write, in order: `apps`, `order`, or a setting's key and value.
    private(set) var writes: [String] = []

    /// How often macOS's menu bar process was asked to start afresh.
    private(set) var restarts = 0

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// Lets Ice 2 use the file for hiding, with a switch that is on for each of `bundles`.
    func allowSwitches(_ bundles: [String]) {
        apps = bundles.map { ($0, true) }
        isChosen.insert(.switches)
    }

    /// Lets Ice 2 use the order's file, with these apps from left to right.
    func allowOrder(_ bundles: [String]) {
        for (index, bundle) in bundles.reversed().enumerated() {
            positions["status:\(bundle)::Item-0"] = 200 + index * 100
        }
        isChosen.insert(.order)
    }

    /// The apps with a place in the table, from left to right.
    var order: [String] {
        let numbers = positions.compactMapValues { ($0 as? NSNumber)?.doubleValue }
        return numbers.filter { $0.key.hasPrefix("status:") }.sorted { $0.value > $1.value }
            .map { String($0.key.dropFirst("status:".count).prefix { $0 != ":" }) }
    }

    private func redraw() {
        let ids = order.filter { isOn($0) ?? true }.map { "bundle:\($0)" }
        bar.withLock { $0 = ids }
    }

    /// As macOS or the user in System Settings turns it.
    func set(_ bundle: String, _ isOn: Bool) {
        apps.removeAll { $0.bundle == bundle }
        apps.append((bundle, isOn))
    }

    func isOn(_ bundle: String) -> Bool? {
        apps.first { $0.bundle == bundle }?.isOn
    }

    private static let bluetooth = MacSetting(domain: "com.apple.controlcenter", key: "Bluetooth", thisMacOnly: true)

    /// Bluetooth's switch, which needs no file: 8 is off.
    var bluetooth: Int? {
        get { settings[Self.bluetooth] as? Int }
        set { settings[Self.bluetooth] = newValue }
    }

    var hidesBluetooth: Bool { bluetooth == 8 }

    private var list: Data {
        get {
            if let listData {
                return listData
            }
            let entries = apps.flatMap { app -> [Any] in
                let key: [String: Any] = ["bundle": ["_0": app.bundle]]
                let programs = helpers.filter { $0.value == app.bundle }.keys.sorted().map { ["bundle": ["_0": $0]] }
                return [key, ["isAllowed": app.isOn, "menuItemLocations": [key] + programs] as [String: Any]]
            }
            let data = try! PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            listData = data
            return data
        }
        set {
            let entries = try! PropertyListSerialization.propertyList(from: newValue, format: nil) as! [Any]
            apps = stride(from: 0, to: entries.count, by: 2).map { index in
                let key = entries[index] as! [String: [String: String]]
                return (key["bundle"]!["_0"]!, (entries[index + 1] as! [String: Any])["isAllowed"] as! Bool)
            }
            listData = newValue
        }
    }

    private func value(_ file: MacFile) -> Any {
        file == .switches ? list : positions
    }

    var store: MacFileStore {
        var store = MacFileStore(home: home.path, bookmarks: folder)
        store.read = { [self] file in canOpen && isChosen.contains(file) ? value(file) : nil }
        store.write = { [self] new, file in
            switch file {
            case .switches:
                list = new as! Data
                writes.append("apps")
            case .order:
                positions = new as! [String: Any]
                writes.append("order")
                afterOrderWrite?(&positions)
            }
        }
        store.bytes = { [self] file in
            guard canOpen, isChosen.contains(file) else {
                throw CocoaError(.fileReadNoPermission)
            }
            return try PropertyListSerialization.data(fromPropertyList: [file.key: value(file)], format: .binary, options: 0)
        }
        store.isOrdinaryFile = { _ in true }
        store.isOrdinaryFolder = { _ in true }
        store.hasBookmark = { [self] in isChosen.contains($0) }
        store.saveBookmark = { [self] in isChosen.insert($0) }
        store.resolveBookmark = { [self] in canOpen && isChosen.contains($0) }
        store.removeBookmark = { [self] in isChosen.remove($0) }
        store.readSetting = { [self] in settings[$0] }
        store.writeSetting = { [self] new, setting in
            settings[setting] = new
            writes.append("\(setting.key)=\(new.map { "\($0)" } ?? "not set")")
        }
        store.pause = { _ in }
        return store
    }

    func controller(model: SettingsModel, client: MenuBarAgentClient) -> MenuBarController {
        MenuBarController(
            model: model,
            client: client,
            switches: MenuBarSwitches(
                store: store, folder: folder, ownBundles: HidingPolicy.ownBundles,
                // The note that a record exists goes where the settings of the test go.
                defaults: UserDefaults(suiteName: noteSuite)!,
                restartMenuBar: { [self] in
                    restarts += 1
                    return true
                }
            ),
            order: MenuBarOrder(store: store, folder: folder, ownBundle: Constants.bundleIdentifier, plainName: { $0 }),
            defaults: UserDefaults(suiteName: noteSuite)!
        )
    }

    /// The suite for the note that a record exists. A test sets its own, which it destroys.
    var noteSuite = "IceTests.FakeMac"
}
