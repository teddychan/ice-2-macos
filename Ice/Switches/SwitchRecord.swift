//
//  SwitchRecord.swift
//  Ice
//

import Foundation

/// What Ice 2 turned off and hasn't handed back: each switch with the value it had.
struct SwitchRecord: Equatable {
    /// By the id of the row: `bundle:<the app the entry is listed under>`, or a macOS item's.
    var values: [String: SwitchValue] = [:]
    /// An earlier record was damaged or lost, and nobody has said yet what to do with the items
    /// that were off then (K9).
    var isUnanswered = false

    init() {}

    /// Nil when any part isn't understood: a record changed by hand can only name switches of the
    /// known kinds, with values macOS uses.
    init?(_ data: Data) {
        guard
            data.count <= PlistValue.maximumBytes,
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let unanswered = list["unanswered"], PlistValue.isBool(unanswered),
            let switches = list["switches"] as? [String: [String: Any]]
        else { return nil }
        isUnanswered = unanswered as? Bool == true
        for (id, entry) in switches {
            guard let was = SwitchValue(entry["was"]), Self.canHold(was, for: id) else { return nil }
            values[id] = was
        }
    }

    /// Whether this is a value a switch can have had before it was turned off.
    private static func canHold(_ was: SwitchValue, for id: String) -> Bool {
        if let item = MacItemSwitch.byItemID[id] {
            return was != item.off && item.judge(was.written) != nil
        }
        return !MacItemSwitch.withoutSwitch.contains(id) && id.hasPrefix("bundle:") && id.count > 7 && was == .flag(true)
    }

    func encoded() throws -> Data {
        let list: [String: Any] = [
            "unanswered": isUnanswered,
            // An entry without "was" had no value set.
            "switches": values.mapValues { value in
                value.written.map { ["was": $0] } ?? [:]
            },
        ]
        return try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }
}

/// The record on disk, next to the note in the settings that there is one.
final class SwitchRecordFile {
    /// The steps that change something on disk. Tests stop at each of them.
    enum Step: Equatable {
        case file(DurableFile.Step), keepUnreadable, note
    }

    /// Says that this Mac has had a record. It stays out of backups.
    static let noteKey = "SwitchRecordMade"

    let url: URL
    private(set) var record = SwitchRecord()
    /// The file on disk can't be read, and has to be moved aside before a new one is written.
    private var isUnreadable = false
    private let defaults: UserDefaults
    private let before: (Step) throws -> Void
    private let flush: ((Int32) -> Bool)?

    var unreadableURL: URL { url.deletingPathExtension().appendingPathExtension("unreadable.plist") }

    init(
        folder: URL,
        defaults: UserDefaults,
        flush: ((Int32) -> Bool)? = nil,
        before: @escaping (Step) throws -> Void = { _ in }
    ) {
        url = folder.appendingPathComponent("switches.plist")
        self.defaults = defaults
        self.before = before
        self.flush = flush
    }

    /// The record on disk, and nil when it is missing or can't be read.
    private func read() -> (exists: Bool, record: SwitchRecord?) {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return (false, nil) }
        guard
            status.st_mode & S_IFMT == S_IFREG, status.st_size <= PlistValue.maximumBytes,
            let data = try? Data(contentsOf: url)
        else { return (true, nil) }
        return (true, SwitchRecord(data))
    }

    /// An empty record in place of a missing or unreadable one. Without the note, a missing record
    /// is normal: this is the first launch.
    private func newRecord(exists: Bool) -> SwitchRecord {
        var record = SwitchRecord()
        record.isUnanswered = exists || defaults.bool(forKey: Self.noteKey)
        return record
    }

    /// What the record on disk says, without changing anything there.
    func peek() -> SwitchRecord {
        let (exists, found) = read()
        return found ?? newRecord(exists: exists)
    }

    /// Reads the record, or starts one. A record that can't be read is kept, one at most.
    func open() {
        let (exists, found) = read()
        if let found {
            record = found
            try? note()
            return
        }
        record = newRecord(exists: exists)
        do {
            isUnreadable = exists
            try write(record)
            try note()
        } catch {
            // Nothing is turned off as long as the record can't be written: every change tries again.
        }
    }

    /// Puts the changed record on disk, and only then takes it over (K1). Throws, with the record
    /// as it was, when it can't be written.
    func update(_ change: (inout SwitchRecord) -> Void) throws {
        var changed = record
        change(&changed)
        guard changed != record else { return }
        try write(changed)
        record = changed
        try note()
    }

    private func write(_ record: SwitchRecord) throws {
        if isUnreadable {
            // First, so that a crash right after the rename isn't taken for a first launch.
            try note()
            try before(.keepUnreadable)
            guard rename(url.path, unreadableURL.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            isUnreadable = false
        }
        let before = before
        if let flush {
            try DurableFile.write(record.encoded(), to: url, flush: flush, before: { try before(.file($0)) })
        } else {
            try DurableFile.write(record.encoded(), to: url, before: { try before(.file($0)) })
        }
    }

    private func note() throws {
        guard !defaults.bool(forKey: Self.noteKey) else { return }
        try before(.note)
        defaults.set(true, forKey: Self.noteKey)
    }
}
