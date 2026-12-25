//
//  ProfileBook.swift
//  Ice
//

import Foundation

/// The Show, Hide and Invisible choices and the order of one profile. Each field means what the
/// field of the same name in ``IceSettings`` means.
struct ProfileSet: Equatable, Sendable {
    var hidden: Set<String> = []
    var invisible: Set<String> = []
    var order: [String] = []
}

extension ProfileSet {
    /// The choices the live set holds now.
    init(liveSet settings: IceSettings) {
        self.init(hidden: settings.hidden, invisible: settings.invisible, order: Self.withoutRepeats(settings.order))
    }

    /// `order` with the first of each id. A restored one can repeat an id, and a move is refused
    /// in an order that does.
    private static func withoutRepeats(_ order: [String]) -> [String] {
        var seen = Set<String>()
        return order.filter { seen.insert($0).inserted }
    }
}

/// A named set of choices.
struct Profile: Equatable, Identifiable, Sendable {
    /// The id of Normal, the profile everyone has. It can't be renamed or deleted. People see it
    /// as Default; Normal is its name in the code and in stored data.
    static let normalID = "normal"

    /// The name stored for Normal. Never shown: screens show "Default" in the current language (see
    /// ``displayName``).
    static let normalName = "Normal"

    let id: String
    fileprivate(set) var name: String
    fileprivate(set) var set: ProfileSet

    /// The most characters a name has.
    static let maxNameLength = 50

    /// `name` as it is kept, whether typed or stored: line breaks and other control characters
    /// become spaces, only the first of several spaces in a row stays, none is left at either end,
    /// and what is over ``maxNameLength`` is cut off. Empty when nothing is left.
    static func cleaned(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }
        var single = ""
        for character in String(scalars) where !(character.isWhitespace && single.last?.isWhitespace == true) {
            single.append(character)
        }
        // Trimmed again, because the cut can fall right after a space.
        return trimmed(String(trimmed(single).prefix(maxNameLength)))
    }

    private static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normal always gets its own name, whatever `name` says. Any other name is ``cleaned(_:)``.
    init(id: String = UUID().uuidString, name: String, set: ProfileSet) {
        self.id = id
        self.name = id == Self.normalID ? Self.normalName : Self.cleaned(name)
        self.set = set
    }

    var isNormal: Bool {
        id == Self.normalID
    }
}

/// What the user chose: a profile by hand, or Automatic, which lets the rules decide.
enum ProfileChoice: Equatable, Sendable {
    case automatic
    case profile(Profile.ID)
}

/// Every profile, the added apps they share, the choice and the rules: the only truth for which
/// choices apply. The fields of the same name in ``IceSettings`` are an export of the profile
/// that is on (see ``exported(into:)``).
///
/// Whatever a book is made from, Normal is in it, every id it names is a profile in it, a
/// profile chosen by hand is the one that is on, and Automatic is chosen only while there are
/// rules. Changes don't raise ``revision``; whoever saves the book does.
struct ProfileBook: Equatable, Sendable {
    /// The format this version writes, and the only one it reads.
    static let format = 1

    /// The most profiles a book holds, Normal included.
    static let maxProfiles = 200

    /// Raised with each saved change, so an export can be matched to its book.
    var revision: Int

    /// In the order they are listed, Normal included.
    private(set) var profiles: [Profile]

    /// The apps added in Settings, shared by all profiles (see ``IceSettings/addedApps``).
    var addedApps: [String: AddedApp]

    private(set) var choice: ProfileChoice

    /// The id of the profile that is on.
    private(set) var active: Profile.ID

    /// Whether anyone ever chose a profile. Until then Normal is on because it always was.
    private(set) var hasChosenByHand: Bool

    /// The rules, highest first.
    private(set) var rules: [ProfileRule]

    /// The id of the profile Automatic uses when no rule matches.
    private(set) var noMatchProfile: Profile.ID

    /// Whether the switch for moving the real menu bar icons is on.
    var allowsReordering: Bool

    /// Whether Normal's order was already saved for reordering, which happens only once.
    var hasSavedNormalOrder: Bool

    /// Puts a book together, leaving out what can't be used: a profile with no id or name, or
    /// with an id already taken; those over ``maxProfiles``, but never Normal; a rule that isn't
    /// valid or is for a profile that isn't there. An unknown choice or "no rule matches" profile
    /// becomes Normal.
    init(
        revision: Int = 0,
        profiles: [Profile],
        addedApps: [String: AddedApp] = [:],
        choice: ProfileChoice = .profile(Profile.normalID),
        active: Profile.ID = Profile.normalID,
        hasChosenByHand: Bool = false,
        rules: [ProfileRule] = [],
        noMatchProfile: Profile.ID = Profile.normalID,
        allowsReordering: Bool = false,
        hasSavedNormalOrder: Bool = false
    ) {
        var ids = Set<Profile.ID>()
        var usable = profiles.filter { profile in
            !profile.id.isEmpty && !profile.name.isEmpty && ids.insert(profile.id).inserted
        }
        if ids.insert(Profile.normalID).inserted {
            usable.insert(Profile(id: Profile.normalID, name: Profile.normalName, set: ProfileSet()), at: 0)
        }
        if usable.count > Self.maxProfiles {
            let others = usable.filter { !$0.isNormal }.prefix(Self.maxProfiles - 1)
            ids = Set(others.map(\.id)).union([Profile.normalID])
            usable.removeAll { !ids.contains($0.id) }
        }
        var ruleIDs = Set<ProfileRule.ID>()
        self.revision = revision
        self.profiles = usable
        self.addedApps = addedApps
        self.active = active
        self.hasChosenByHand = hasChosenByHand
        self.rules = rules.filter { rule in
            rule.isValid && ids.contains(rule.profile) && ruleIDs.insert(rule.id).inserted
        }
        self.noMatchProfile = ids.contains(noMatchProfile) ? noMatchProfile : Profile.normalID
        self.allowsReordering = allowsReordering
        self.hasSavedNormalOrder = hasSavedNormalOrder
        if case let .profile(id) = choice, !ids.contains(id) {
            self.choice = .profile(Profile.normalID)
        } else {
            self.choice = choice
        }
        settle()
    }
}

// MARK: The live set

extension ProfileBook {
    /// The first book: today's choices become Normal, which is on. No other profiles, no rules.
    init(liveSet settings: IceSettings) {
        self.init(
            profiles: [Profile(id: Profile.normalID, name: Profile.normalName, set: ProfileSet(liveSet: settings))],
            addedApps: settings.addedApps
        )
    }

    /// `settings` with the choices of the profile that is on, and the added apps. Every other
    /// setting stays as it is.
    func exported(into settings: IceSettings) -> IceSettings {
        guard let set = profile(active)?.set else {
            return settings
        }
        var settings = settings
        settings.hidden = set.hidden
        settings.invisible = set.invisible
        settings.order = set.order
        settings.addedApps = addedApps
        return settings
    }
}

// MARK: Profiles

extension ProfileBook {
    func profile(_ id: Profile.ID) -> Profile? {
        profiles.first { $0.id == id }
    }

    /// Changes one profile's choices and order. Nothing changes when the profile is gone.
    mutating func replaceSet(of id: Profile.ID, with set: ProfileSet) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        profiles[index].set = set
    }

    /// Runs `update` on the choices and order of every profile.
    mutating func updateSets(_ update: (Profile.ID, inout ProfileSet) -> Void) {
        for index in profiles.indices {
            update(profiles[index].id, &profiles[index].set)
        }
    }

    /// Turns a profile on by hand. It stays on, whatever the rules say, until another choice.
    /// Nothing changes when the profile is gone.
    mutating func choose(_ id: Profile.ID) {
        guard profile(id) != nil else {
            return
        }
        choice = .profile(id)
        active = id
        hasChosenByHand = true
    }

    /// Whether there is room for another profile.
    var canAddProfile: Bool {
        profiles.count < Self.maxProfiles
    }

    /// Adds a profile at the end, with a copy of the choices on now, and returns its id. It is
    /// not turned on. Nil, and no profile, when the name is empty or the book is full. `reserved`
    /// is as for ``availableName(_:reserved:for:)``.
    mutating func addProfile(named name: String, reserved: [String]) -> Profile.ID? {
        guard canAddProfile, let name = availableName(name, reserved: reserved), let set = profile(active)?.set else {
            return nil
        }
        let profile = Profile(name: name, set: set)
        profiles.append(profile)
        return profile.id
    }

    /// Renames a profile. False, and no change, for Normal, an empty name or a profile that is
    /// gone. `reserved` is as for ``availableName(_:reserved:for:)``.
    @discardableResult
    mutating func rename(_ id: Profile.ID, to name: String, reserved: [String]) -> Bool {
        guard
            id != Profile.normalID,
            let index = profiles.firstIndex(where: { $0.id == id }),
            let name = availableName(name, reserved: reserved, for: id)
        else {
            return false
        }
        profiles[index].name = name
        return true
    }

    /// Deletes a profile and its rules. Nothing changes for Normal or a profile that is gone.
    ///
    /// When the profile that is on goes and Automatic decides, `automaticProfile` is on next:
    /// the profile the remaining rules ask for now. Without one it is the "no rule matches"
    /// profile. To say beforehand what will be on, delete from a copy and read ``active``.
    mutating func delete(_ id: Profile.ID, automaticProfile: Profile.ID? = nil) {
        guard id != Profile.normalID, let index = profiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        profiles.remove(at: index)
        rules.removeAll { $0.profile == id }
        if noMatchProfile == id {
            noMatchProfile = Profile.normalID
        }
        if choice == .profile(id) {
            choice = rules.isEmpty ? .profile(Profile.normalID) : .automatic
        }
        settle(automaticProfile: automaticProfile)
    }

    /// Brings the rules, the choice and the profile that is on in line with the profiles there
    /// are.
    private mutating func settle(automaticProfile: Profile.ID? = nil) {
        // With Normal alone, rules can only use Normal, and no screen shows them.
        if profiles.allSatisfy(\.isNormal) {
            rules = []
        }
        if choice == .automatic, rules.isEmpty {
            choice = .profile(noMatchProfile)
        }
        if case let .profile(chosen) = choice {
            active = chosen
        } else if profile(active) == nil {
            active = automaticProfile.flatMap(profile)?.id ?? noMatchProfile
        }
    }
}

// MARK: Items new to the book

extension ProfileBook {
    /// Adds each id to the end of every profile whose order doesn't hold it, hidden there when
    /// `hidden` ("Default for new items" as it is now). A profile that holds the id keeps its
    /// choice and place. An added app's helpers never belong in `ids`: they follow their app.
    mutating func join(_ ids: [String], hidden: Bool) {
        for index in profiles.indices {
            var known = Set(profiles[index].set.order)
            for id in ids where known.insert(id).inserted {
                profiles[index].set.order.append(id)
                if hidden {
                    profiles[index].set.hidden.insert(id)
                }
            }
        }
    }

    /// Takes in the live set an older version saved, which knows only the profile that was on.
    /// Its choices and order become that profile's, its added apps become the book's, and items
    /// the other profiles don't hold join them with its "Default for new items". Nothing else
    /// changes; bringing the helpers in line with their apps in the other profiles is left to
    /// the caller.
    mutating func takeIn(olderSave settings: IceSettings) {
        replaceSet(of: active, with: ProfileSet(liveSet: settings))
        addedApps = settings.addedApps
        join(settings.order, hidden: settings.hideNewItems)
    }
}

// MARK: Names

extension ProfileBook {
    /// `typed` as it can be stored: cleaned (see ``Profile/cleaned(_:)``), and with the next free
    /// number when the name is in use or `reserved` ("Work" and "Work 2" both become "Work 3"
    /// while those two are taken). A long name is shortened to make room for the number.
    /// Nil when it is empty. Capitals don't make a name different. `reserved` holds the words
    /// for Normal and Automatic in the current language; `id` is the profile being renamed,
    /// which may keep its own name.
    func availableName(_ typed: String, reserved: [String], for id: Profile.ID? = nil) -> String? {
        let name = Profile.cleaned(typed)
        guard !name.isEmpty else {
            return nil
        }
        let taken = reserved + profiles.filter { !$0.isNormal && $0.id != id }.map(\.name)
        func isTaken(_ candidate: String) -> Bool {
            taken.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
        }
        var candidate = name
        var (base, number) = Self.numbered(name)
        while isTaken(candidate) {
            number += 1
            let suffix = " \(number)"
            candidate = Profile.cleaned(String(base.prefix(Profile.maxNameLength - suffix.count))) + suffix
        }
        return candidate
    }

    /// "Work 2" as "Work" and 2. A name without a number at its end counts as the first, and so
    /// does one whose number is too long to be meant as a count.
    private static func numbered(_ name: String) -> (base: String, number: Int) {
        guard
            let space = name.lastIndex(of: " "),
            case let digits = name[name.index(after: space)...],
            digits.count <= 9, digits.allSatisfy(\.isNumber),
            let number = Int(digits)
        else {
            return (name, 1)
        }
        return (String(name[..<space]), number)
    }
}

// MARK: Stored form

// Ice 2 3.4.0 fixed this format. Every later version must read it, and `ProfileBookCodingTests`
// holds what 3.4.0 wrote. Data is read as untrusted, because a backup can hold anything: a part
// that can't be used is left out, and only a book that isn't one at all is refused. A change that
// an older version must not read as this format needs a new format number.
// So does a later field that must survive a visit to 3.4.0, which drops fields it doesn't know.

extension ProfileBook {
    /// What stored data turned out to be.
    enum Reading: Equatable, Sendable {
        case book(ProfileBook)
        /// Written by a later version in a format this one doesn't know (its number). Nothing
        /// was read from it.
        case newerFormat(Int)
        case unreadable
    }

    /// Reads stored data, without changing or logging it.
    static func read(_ data: Data) -> Reading {
        do {
            return try .book(JSONDecoder().decode(ProfileBook.self, from: data))
        } catch let error as NewerFormat {
            return .newerFormat(error.format)
        } catch {
            return .unreadable
        }
    }

    /// The bytes to store. The same book always gives the same bytes.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private struct NewerFormat: Error {
        let format: Int
    }
}

extension ProfileBook: Codable {
    private enum CodingKeys: String, CodingKey {
        case format
        case revision
        case profiles
        case addedApps
        case choice
        case active
        case hasChosenByHand = "everChosenByHand"
        case rules
        case noMatchProfile
        case allowsReordering = "reorderingAllowed"
        case hasSavedNormalOrder = "normalOrderSaved"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let format = try container.decode(Int.self, forKey: .format)
        guard format <= Self.format else {
            throw NewerFormat(format: format)
        }
        guard format == Self.format else {
            throw DecodingError.dataCorruptedError(forKey: .format, in: container, debugDescription: "No such format")
        }
        func value<Value: Decodable>(_ key: CodingKeys, or fallback: Value) -> Value {
            (try? container.decode(Value.self, forKey: key)) ?? fallback
        }
        let profiles = try container.decode([Readable<Profile>].self, forKey: .profiles).compactMap(\.value)
        let addedApps = value(.addedApps, or: [String: Readable<AddedApp>]()).compactMapValues(\.value)
        let revision = value(.revision, or: 0)
        self.init(
            // One that can't be raised, or was never written, matches no export.
            revision: (0..<Int.max / 2).contains(revision) ? revision : 0,
            profiles: profiles,
            addedApps: Self.eligible(addedApps),
            choice: value(.choice, or: .profile(Profile.normalID)),
            active: value(.active, or: Profile.normalID),
            hasChosenByHand: value(.hasChosenByHand, or: false),
            rules: value(.rules, or: [Readable<ProfileRule>]()).compactMap(\.value),
            noMatchProfile: value(.noMatchProfile, or: Profile.normalID),
            allowsReordering: value(.allowsReordering, or: false),
            hasSavedNormalOrder: value(.hasSavedNormalOrder, or: false)
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.format, forKey: .format)
        try container.encode(revision, forKey: .revision)
        try container.encode(profiles, forKey: .profiles)
        try container.encode(addedApps, forKey: .addedApps)
        try container.encode(choice, forKey: .choice)
        try container.encode(active, forKey: .active)
        try container.encode(hasChosenByHand, forKey: .hasChosenByHand)
        try container.encode(rules, forKey: .rules)
        try container.encode(noMatchProfile, forKey: .noMatchProfile)
        try container.encode(allowsReordering, forKey: .allowsReordering)
        try container.encode(hasSavedNormalOrder, forKey: .hasSavedNormalOrder)
    }

    /// The apps and helpers Settings could have added. A restored helper id would otherwise
    /// reach every profile's hidden items with its app, Ice 2's own id included.
    private static func eligible(_ apps: [String: AddedApp]) -> [String: AddedApp] {
        apps.filter { AddedAppEligibility(bundle: $0.key) == .eligible }.mapValues { app in
            var app = app
            app.helpers.removeAll { AddedAppEligibility(bundle: $0) != .eligible }
            return app
        }
    }
}

extension Profile: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case set
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(
            id: id,
            name: id == Self.normalID ? Self.normalName : try container.decode(String.self, forKey: .name),
            set: (try? container.decode(ProfileSet.self, forKey: .set)) ?? ProfileSet()
        )
    }
}

extension ProfileSet: Codable {
    private enum CodingKeys: String, CodingKey {
        case hidden
        case invisible
        case order
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        /// The stored ids that name something Ice can hide, or `other`.
        func ids(_ key: CodingKeys, or other: String? = nil) -> [String] {
            let stored = (try? container.decode([Readable<String>].self, forKey: key)) ?? []
            return stored.compactMap(\.value).filter { $0 == other || MenuBarItem(id: $0, name: "") != nil }
        }
        // The Ice icon has a place among the others, and no choice.
        self.init(
            hidden: Set(ids(.hidden)),
            invisible: Set(ids(.invisible)),
            order: Self.withoutRepeats(ids(.order, or: SettingsModel.iceIconID))
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hidden.sorted(), forKey: .hidden)
        try container.encode(invisible.sorted(), forKey: .invisible)
        try container.encode(order, forKey: .order)
    }
}

extension ProfileChoice: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case profile
    }

    private enum Kind: String, Codable {
        case automatic
        case profile
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .automatic:
            self = .automatic
        case .profile:
            self = try .profile(container.decode(Profile.ID.self, forKey: .profile))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .automatic:
            try container.encode(Kind.automatic, forKey: .kind)
        case let .profile(id):
            try container.encode(Kind.profile, forKey: .kind)
            try container.encode(id, forKey: .profile)
        }
    }
}

/// One entry of a stored list: nil when it can't be read, so that one bad entry doesn't cost the
/// others.
private struct Readable<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) {
        value = try? Value(from: decoder)
    }
}
