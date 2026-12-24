//
//  ProfileRule.swift
//  Ice
//

import Foundation

/// A rule that turns a profile on while all of its conditions are true.
struct ProfileRule: Codable, Equatable, Identifiable, Sendable {
    let id: String
    /// The id of the profile it turns on. A rule may use Normal.
    var profile: Profile.ID
    var conditions: [RuleCondition]

    init(id: String = UUID().uuidString, profile: Profile.ID, conditions: [RuleCondition]) {
        self.id = id
        self.profile = profile
        self.conditions = conditions
    }

    /// Whether the rule can be saved: it has a condition, and every condition holds possible
    /// values. A rule with no condition would always match.
    var isValid: Bool {
        !id.isEmpty && !conditions.isEmpty && conditions.allSatisfy(\.isValid)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case profile
        case conditions
    }
}

/// One thing a rule waits for.
enum RuleCondition: Codable, Equatable, Sendable {
    /// From `start` up to, but not including, `end` (minutes after midnight, 0 to 1439), on
    /// `days`. An end at or before the start is on the next day, and the day is the one it
    /// starts on.
    case time(start: Int, end: Int, days: Set<RuleWeekday>)
    /// The battery is below or above a level, 5 to 95 percent.
    case batteryLevel(BatteryComparison, percent: Int)
    case powerSource(PowerSource)
    case appRunning(RuleApp)
    case appInFront(RuleApp)

    enum BatteryComparison: String, Codable, Sendable {
        case below
        case above
    }

    enum PowerSource: String, Codable, Sendable {
        case battery
        case adapter
    }

    /// Whether every value is possible.
    var isValid: Bool {
        switch self {
        case let .time(start, end, days):
            (0..<1440).contains(start) && (0..<1440).contains(end) && !days.isEmpty
        case let .batteryLevel(_, percent):
            (5...95).contains(percent)
        case .powerSource:
            true
        case let .appRunning(app), let .appInFront(app):
            !app.bundle.isEmpty
        }
    }
}

// MARK: Stored form

/// Stored flat, with the kind beside its values: `{"kind":"batteryLevel","comparison":"below",
/// "percent":30}`. Reading throws for a kind this version doesn't know, and for a missing or
/// unknown value, so the whole rule is dropped: a rule less one condition would match more often.
extension RuleCondition {
    private enum CodingKeys: String, CodingKey {
        case kind
        case start
        case end
        case days
        case comparison
        case percent
        case source
    }

    private enum Kind: String, Codable {
        case time
        case batteryLevel
        case powerSource
        case appRunning
        case appInFront
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .time:
            self = try .time(
                start: container.decode(Int.self, forKey: .start),
                end: container.decode(Int.self, forKey: .end),
                days: Set(container.decode([RuleWeekday].self, forKey: .days))
            )
        case .batteryLevel:
            self = try .batteryLevel(
                container.decode(BatteryComparison.self, forKey: .comparison),
                percent: container.decode(Int.self, forKey: .percent)
            )
        case .powerSource:
            self = try .powerSource(container.decode(PowerSource.self, forKey: .source))
        case .appRunning:
            self = try .appRunning(RuleApp(from: decoder))
        case .appInFront:
            self = try .appInFront(RuleApp(from: decoder))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .time(start, end, days):
            try container.encode(Kind.time, forKey: .kind)
            try container.encode(start, forKey: .start)
            try container.encode(end, forKey: .end)
            try container.encode(RuleWeekday.allCases.filter(days.contains), forKey: .days)
        case let .batteryLevel(comparison, percent):
            try container.encode(Kind.batteryLevel, forKey: .kind)
            try container.encode(comparison, forKey: .comparison)
            try container.encode(percent, forKey: .percent)
        case let .powerSource(source):
            try container.encode(Kind.powerSource, forKey: .kind)
            try container.encode(source, forKey: .source)
        case let .appRunning(app):
            try container.encode(Kind.appRunning, forKey: .kind)
            try app.encode(to: encoder)
        case let .appInFront(app):
            try container.encode(Kind.appInFront, forKey: .kind)
            try app.encode(to: encoder)
        }
    }
}

/// The app a condition names.
struct RuleApp: Codable, Equatable, Sendable {
    /// Its bundle identifier.
    var bundle: String
    /// Its name when it was picked, shown when the app is gone.
    var name: String

    private enum CodingKeys: String, CodingKey {
        case bundle
        case name
    }
}

/// A day of the week, Monday first. Stored by name, so no calendar's numbering matters.
enum RuleWeekday: String, Codable, CaseIterable, Sendable {
    case monday = "mon"
    case tuesday = "tue"
    case wednesday = "wed"
    case thursday = "thu"
    case friday = "fri"
    case saturday = "sat"
    case sunday = "sun"
}
