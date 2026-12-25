//
//  SwitchesTestSupport.swift
//  IceTests
//

import Foundation
@testable import Ice_2

func switchKey(_ bundle: String) -> [String: Any] { ["bundle": ["_0": bundle]] }

func switchEntry(_ bundle: String, on: Any = true, programs: [String] = []) -> [String: Any] {
    [
        "isAllowed": on, "location": switchKey(bundle),
        "menuItemLocations": ([bundle] + programs).map(switchKey), "somethingNew": ["a": 1, "b": Data([1, 2])] as [String: Any],
    ]
}

func packedPlist(_ value: Any) -> Data {
    // A made-up property list always encodes.
    // swiftlint:disable:next force_try
    try! PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}

/// Settings in memory, so that no test leaves a suite behind.
final class MemoryDefaults: UserDefaults {
    var values: [String: Bool] = [:]
    override func bool(forKey name: String) -> Bool { values[name] ?? false }
    override func set(_ value: Bool, forKey name: String) { values[name] = value }
}

/// A made-up Mac: its app list, the settings of its own items, and Ice 2's folder.
@MainActor final class SwitchMac {
    enum Hand { case ice, user, unknown }
    enum Refusal { case none, ignored, givesOwnValueBack }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("IceTests.switches.\(UUID().uuidString)")
    let defaults = MemoryDefaults()
    /// The app list in the file, as macOS keeps it.
    var list: [Any] = []
    /// What the file holds in place of the list, for the bad cases.
    var otherValue: Any?
    var settings: [MacSetting: Any] = [:]
    var hasBookmark = true
    var isReadable = true
    /// Whether the file's own bytes can be read; the preference service answers anyway.
    var isFileReadable = true
    var refusal = Refusal.none
    var isFolderExpected = true
    var clock = Date(timeIntervalSince1970: 0)

    /// Who turned each switch off.
    private(set) var offBy: [String: Hand] = [:]
    private(set) var listWrites = 0
    private(set) var settingWrites = 0
    private(set) var restarts = 0
    /// Every switch Ice 2 turned on although the user had turned it off.
    private(set) var takenFromUser: [String] = []
    /// Every write that changed more than flags.
    private(set) var wrongWrites = 0
    /// Runs right after a write reached the file.
    var duringWrite: (() -> Void)?

    /// The number of changes until this copy of Ice 2 dies; nil when it lives.
    var stepsLeft: Int?
    private(set) var isDead = false
    private(set) var steps = 0
    private var ownRefusedValue: Any?
    /// The preference service gives this copy nothing but its own refused value.
    var isMisled: Bool { ownRefusedValue != nil }
    private(set) var ice: MenuBarSwitches!

    init(apps: [String] = ["a", "b", "c"]) {
        for app in apps { add(app) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: The Mac

    func add(_ app: String, on: Any = true, programs: [String] = []) {
        list += [switchKey(app), switchEntry(app, on: on, programs: programs)] as [Any]
        if on as? Bool == false { offBy["bundle:\(app)"] = .user }
    }

    func remove(_ app: String) {
        guard let index = place(app) else { return }
        list.removeSubrange(index...index + 1)
        offBy["bundle:\(app)"] = nil
    }

    func changeAnotherField(of app: String) {
        guard let place = place(app), var entry = list[place + 1] as? [String: Any] else { return }
        entry["somethingNew"] = 2
        list[place + 1] = entry
    }

    private func place(_ app: String) -> Int? {
        stride(from: 0, to: list.count, by: 2).first { PlistValue.same(list[$0], switchKey(app)) }
    }

    func isOn(_ id: String) -> Bool? {
        if let item = MacItemSwitch.byItemID[id] { return !PlistValue.same(settings[item.setting], item.off.written) }
        guard let place = place(String(id.dropFirst(7))) else { return nil }
        return (list[place + 1] as? [String: Any])?["isAllowed"] as? Bool
    }

    /// The user turns a switch in System Settings.
    func userTurns(_ id: String, on: Bool) {
        guard let was = isOn(id), was != on else { return }
        if let item = MacItemSwitch.byItemID[id] {
            settings[item.setting] = on ? item.shown.written : item.off.written
        } else if let place = place(String(id.dropFirst(7))), var entry = list[place + 1] as? [String: Any] {
            entry["isAllowed"] = on
            list[place + 1] = entry
        }
        offBy[id] = on ? nil : .user
    }

    func loseTrack() {
        for (id, hand) in offBy where hand == .ice { offBy[id] = .unknown }
    }

    /// The user asked for this one to go on.
    func letGo(_ ids: [String]) { ids.forEach { offBy[$0] = offBy[$0] == nil ? nil : .unknown } }

    var fileValue: Any { otherValue ?? packedPlist(list) }

    // MARK: Ice 2

    struct Died: Error {}

    /// Counts one change; false once this copy is dead.
    private func step() -> Bool {
        guard !isDead else { return false }
        if let left = stepsLeft {
            guard left > 0 else {
                isDead = true
                return false
            }
            stepsLeft = left - 1
        }
        steps += 1
        return true
    }

    private func iceTurned(_ id: String, on: Bool) {
        if on, offBy[id] == .user { takenFromUser.append(id) }
        offBy[id] = on ? nil : .ice
    }

    private func take(_ value: Any) {
        guard step() else { return }
        listWrites += 1
        switch refusal {
        case .none: break
        case .ignored: return
        case .givesOwnValueBack:
            ownRefusedValue = value
            return
        }
        guard let data = value as? Data,
              let new = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              new.count == list.count else {
            wrongWrites += 1
            return
        }
        for index in stride(from: 0, to: list.count, by: 2) {
            let old = list[index + 1] as? [String: Any], now = new[index + 1] as? [String: Any]
            var same = old
            same?["isAllowed"] = now?["isAllowed"]
            if !PlistValue.same(list[index], new[index]) || !PlistValue.same(same, now) { wrongWrites += 1 }
            let app = ((list[index] as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String ?? ""
            if let was = old?["isAllowed"] as? Bool, let isOn = now?["isAllowed"] as? Bool, was != isOn {
                iceTurned("bundle:\(app)", on: isOn)
            }
        }
        list = new
        duringWrite?()
        duringWrite = nil
    }

    var store: MacFileStore {
        let url = folder.appendingPathComponent("made-up/group.plist")
        return MacFileStore(
            read: { [unowned self] _ in isReadable ? ownRefusedValue ?? fileValue : nil },
            write: { [unowned self] value, _ in take(value) },
            bytes: { [unowned self] file in
                guard isReadable, isFileReadable else { throw CocoaError(.fileReadNoPermission) }
                return packedPlist([file.key: fileValue, "other": 1] as [String: Any])
            },
            url: { _ in url },
            isOrdinaryFile: { [unowned self] _ in isFolderExpected },
            isOrdinaryFolder: { [unowned self] _ in isFolderExpected },
            hasBookmark: { [unowned self] _ in hasBookmark },
            saveBookmark: { [unowned self] _ in hasBookmark = true },
            resolveBookmark: { [unowned self] _ in isReadable },
            removeBookmark: { [unowned self] _ in hasBookmark = false },
            readSetting: { [unowned self] in settings[$0] },
            writeSetting: { [unowned self] value, setting in
                guard step() else { return }
                settingWrites += 1
                guard refusal == .none, let item = MacItemSwitch.all.first(where: { $0.setting == setting }) else { return }
                let was = isOn(item.id)
                settings[setting] = value
                if let now = isOn(item.id), now != was { iceTurned(item.id, on: now) }
            },
            pause: { _ in }
        )
    }

    /// Starts a new copy; the last one ends here at the latest.
    @discardableResult func launch(hiddenAnywhere: Set<String>, dyingAfter: Int? = nil) -> MenuBarSwitches {
        ice?.stop()
        isDead = false
        stepsLeft = dyingAfter
        ownRefusedValue = nil
        ice = MenuBarSwitches(
            store: store, folder: folder, ownBundles: ["own"], defaults: defaults,
            restartMenuBar: { [unowned self] in
                restarts += 1
                return true
            },
            record: SwitchRecordFile(folder: folder, defaults: defaults, flush: { _ in true }) { [unowned self] _ in
                // The copy dies in the middle of this step, with a new file that is there but empty.
                guard step() else { throw Died() }
            },
            now: { [unowned self] in clock }
        )
        ice.start(hiddenInAnyProfile: hiddenAnywhere)
        return ice
    }

    var recordURL: URL { folder.appendingPathComponent("switches.plist") }
    var unreadableURL: URL { folder.appendingPathComponent("switches.unreadable.plist") }
    /// The record as it is on disk.
    var record: SwitchRecord? { (try? Data(contentsOf: recordURL)).flatMap(SwitchRecord.init) }
    var recorded: Set<String> { Set(record?.values.keys.map { $0 } ?? []) }

    func damageRecord() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: recordURL)
        loseTrack()
    }
}
