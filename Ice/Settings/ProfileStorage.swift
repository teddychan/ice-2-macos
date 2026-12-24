//
//  ProfileStorage.swift
//  Ice
//

import DragonKit
import Foundation
import OSLog

/// Names the export a live set came from: the profile it was made for and the revision of the
/// ``ProfileBook`` at the time. 3.3.2 and older don't know it and drop it on any save, which is
/// how their saves are told apart.
struct ProfileTag: Codable, Equatable, Sendable {
    let profile: Profile.ID
    let revision: Int

    init(profile: Profile.ID, revision: Int) {
        self.profile = profile
        self.revision = revision
    }

    /// Never fails: a tag that can't be read becomes one that matches no book, so it doesn't
    /// cost the settings it is stored with.
    init(from decoder: any Decoder) {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        self.init(
            profile: (try? container?.decode(Profile.ID.self, forKey: .profile)) ?? "",
            revision: (try? container?.decode(Int.self, forKey: .revision)) ?? 0
        )
    }
}

/// Reads and writes the three stored values that make up the profiles, all in the settings suite.
///
/// The ``ProfileBook`` is the truth. The live set (``IceSettings``) is an export of the profile
/// that is on, for the hiding code and for older versions, tagged with where it came from. The
/// mark is the revision whose export finished. They are always written in that order, so
/// ``load()`` can tell where the app stopped, and whether an older version saved since.
struct ProfileStorage {
    /// The stored values by their keys, in the order they are written.
    enum Part: String, CaseIterable {
        case book = "profiles.v1"
        case liveSet = "settings.v1"
        case mark = "profiles.v1.exported"
    }

    /// What the app starts with.
    struct Start {
        var book: ProfileBook
        /// The live set: the choices of the profile that is on, and every setting outside the book.
        var settings: IceSettings
        /// What ``finish(_:)`` still has to write.
        var unwritten: Set<Part>
        /// Set when an older version's save was taken into the book.
        var olderSave: OlderSave?
    }

    /// What the caller needs to know about an older version's save to bring the added apps in
    /// line in the profiles that version didn't know.
    struct OlderSave: Equatable {
        /// Whether the added apps came from the save. False for 3.2.0 and older, which store
        /// none: the book kept its own.
        var storesAddedApps: Bool
        /// The added apps that were removed in the older version, by bundle identifier. An app
        /// that became part of another added app isn't one of them.
        var removedApps: [String: AddedApp]
    }

    private let defaults: UserDefaults
    private let liveSets: DragonSettingsStore<IceSettings>
    private let write: (Any, String) -> Void

    /// - Parameter write: stores one value under a key; tests pass one that stops.
    init(suiteName: String, write: ((Any, String) -> Void)? = nil) {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.defaults = defaults
        self.liveSets = DragonSettingsStore(
            suiteName: suiteName,
            defaultValue: Self.settingsWithoutLiveSet,
            key: Part.liveSet.rawValue
        )
        self.write = write ?? { defaults.set($0, forKey: $1) }
    }
}

// MARK: Loading

extension ProfileStorage {
    /// Whether this is a first launch, which may import 2.x settings: neither a live set nor a
    /// book is stored, readable or not. Import them with ``saveSettings(_:)`` before ``load()``,
    /// which then makes them Normal.
    var mayImportLegacySettings: Bool {
        defaults.object(forKey: Part.liveSet.rawValue) == nil && defaults.object(forKey: Part.book.rawValue) == nil
    }

    /// What to start with, by the first line of the spec's load table that fits. Nothing is
    /// written but a copy of a book that can't be read; call ``finish(_:)`` before anything else
    /// is saved.
    func load() -> Start {
        let (settings, hasLiveSet) = storedSettings()
        let mark = defaults.object(forKey: Part.mark.rawValue) as? Int
        let tag = settings.exportedFor

        // Line 1: no book.
        guard var book = storedBook() else {
            var book = ProfileBook(liveSet: settings)
            book.revision = Self.unusedRevision(tag: tag, mark: mark)
            return start(book, settings, unwritten: Set(Part.allCases))
        }
        // Revision 0 is a restored book without a usable one, so no export can match it.
        guard book.revision > 0 else {
            book.revision = Self.unusedRevision(tag: tag, mark: mark)
            return start(book, settings, unwritten: Set(Part.allCases))
        }
        // Line 3: the tag matches.
        if hasLiveSet, tag == Self.tag(for: book) {
            return Start(book: book, settings: settings, unwritten: mark == book.revision ? [] : [.mark])
        }
        // Line 5: an older version saved after the last export finished.
        if hasLiveSet, tag == nil, mark == book.revision {
            let olderSave = takeIn(settings, into: &book)
            book.revision += 1
            return start(book, settings, unwritten: Set(Part.allCases), olderSave: olderSave)
        }
        // Lines 2, 4 and 6: the live set is missing, or not known to be this book's.
        return start(book, settings, unwritten: [.liveSet, .mark])
    }

    private func start(
        _ book: ProfileBook,
        _ settings: IceSettings,
        unwritten: Set<Part>,
        olderSave: OlderSave? = nil
    ) -> Start {
        Start(book: book, settings: Self.export(book, into: settings), unwritten: unwritten, olderSave: olderSave)
    }

    /// The stored book, or nil when there is none this version can read. The bytes of one it
    /// can't read are kept.
    private func storedBook() -> ProfileBook? {
        guard let stored = defaults.object(forKey: Part.book.rawValue) else {
            return nil
        }
        if let data = stored as? Data, case let .book(book) = ProfileBook.read(data) {
            return book
        }
        keepAside(stored)
        return nil
    }

    /// Copies an unreadable book to a key of its own, where nothing replaces or deletes it. A
    /// newer version's book can come back changed, so a different one gets the next number.
    private func keepAside(_ stored: Any) {
        let firstKey = "\(Part.book.rawValue).unreadable"
        var key = firstKey
        var number = 1
        while let kept = defaults.object(forKey: key) {
            if (kept as AnyObject).isEqual(stored) {
                return
            }
            number += 1
            key = "\(firstKey).\(number)"
        }
        defaults.set(stored, forKey: key)
    }

    /// Takes the live set an older version saved into the profile that was on. A field that
    /// version doesn't store says nothing about the user's choice, so the book keeps its own.
    private func takeIn(_ settings: IceSettings, into book: inout ProfileBook) -> OlderSave {
        let fields = storedFields()
        let known = book.addedApps
        var settings = settings
        if !fields.contains("invisible") {
            settings.invisible = (book.profile(book.active)?.set.invisible ?? []).intersection(settings.hidden)
        }
        let storesAddedApps = fields.contains("addedApps")
        if !storesAddedApps {
            settings.addedApps = known
            // It listed each helper as an item of its own.
            let helpers = Set(settings.helperOwners.keys.map { "bundle:\($0)" })
            settings.order.removeAll(where: helpers.contains)
        }
        book.takeIn(olderSave: settings)
        let owners = settings.helperOwners
        return OlderSave(
            storesAddedApps: storesAddedApps,
            removedApps: known.filter { settings.addedApps[$0.key] == nil && owners[$0.key] == nil }
        )
    }

    /// The names of the fields in the stored live set.
    private func storedFields() -> Set<String> {
        let data = defaults.data(forKey: Part.liveSet.rawValue)
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return Set((object ?? [:]).keys)
    }

    /// Stands for a hidden set or order that wasn't stored. No item has this id.
    private static let missingID = "missing"

    private static let settingsWithoutLiveSet: IceSettings = {
        var settings = IceSettings()
        settings.hidden = [missingID]
        settings.order = [missingID]
        return settings
    }()

    /// The stored settings, and whether they hold a live set. The settings store gives defaults
    /// for a value that is missing or unreadable without saying so. Every version stores what is
    /// hidden and the order, so getting the default for either means no live set was read.
    private func storedSettings() -> (settings: IceSettings, hasLiveSet: Bool) {
        var settings = liveSets.load()
        let missing = Self.settingsWithoutLiveSet
        let hasHidden = settings.hidden != missing.hidden
        let hasOrder = settings.order != missing.order
        if !hasHidden {
            settings.hidden = []
        }
        if !hasOrder {
            settings.order = []
        }
        return (settings, hasHidden && hasOrder)
    }

    /// A revision above those still stored, so nothing left from a lost book matches a new one.
    private static func unusedRevision(tag: ProfileTag?, mark: Int?) -> Int {
        let stored = [tag?.revision, mark].compactMap { $0 }
        // The book reads no higher one (see `ProfileBook.init(from:)`).
        return (stored.filter { (0..<Int.max / 2).contains($0) }.max() ?? 0) + 1
    }
}

// MARK: Writing

extension ProfileStorage {
    /// Saves a change: the book, whose revision the caller has raised, then the live set of the
    /// profile that is on, then the mark. Returns the live set, which keeps every setting of
    /// `settings` outside the book.
    @discardableResult
    func save(_ book: ProfileBook, settings: IceSettings) -> IceSettings {
        write(Set(Part.allCases), of: book, settings)
    }

    /// Writes what `start` left to write, and returns the live set. After an older version's save
    /// the caller may change `start.book` first; it is written as one change.
    @discardableResult
    func finish(_ start: Start) -> IceSettings {
        write(start.unwritten, of: start.book, start.settings)
    }

    /// Saves a change to a setting outside the book, such as the language. The tag in `settings`
    /// stays, so the live set still counts as the book's.
    func saveSettings(_ settings: IceSettings) {
        guard let data = try? JSONEncoder().encode(settings) else {
            Logger.default.error("The settings could not be encoded, so they were not saved")
            return
        }
        write(data, Part.liveSet.rawValue)
    }

    private func write(_ parts: Set<Part>, of book: ProfileBook, _ settings: IceSettings) -> IceSettings {
        let settings = Self.export(book, into: settings)
        // Both before the first write, so a failure can't leave half a change.
        guard let bookData = try? book.encoded(), let settingsData = try? JSONEncoder().encode(settings) else {
            Logger.default.error("The profiles could not be encoded, so they were not saved")
            return settings
        }
        for part in Part.allCases where parts.contains(part) {
            let value: Any = switch part {
            case .book: bookData
            case .liveSet: settingsData
            case .mark: book.revision
            }
            write(value, part.rawValue)
        }
        return settings
    }

    private static func export(_ book: ProfileBook, into settings: IceSettings) -> IceSettings {
        var settings = book.exported(into: settings)
        settings.exportedFor = tag(for: book)
        return settings
    }

    private static func tag(for book: ProfileBook) -> ProfileTag {
        ProfileTag(profile: book.active, revision: book.revision)
    }
}
