import Foundation

struct IceProfile: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var hidden: Set<String> = []
    var invisible: Set<String> = []
    var order: [String] = []

    init(
        id: UUID = UUID(),
        name: String,
        hidden: Set<String> = [],
        invisible: Set<String> = [],
        order: [String] = []
    ) {
        self.id = id
        self.name = name
        self.hidden = hidden
        self.invisible = invisible
        self.order = order
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case hidden
        case invisible
        case order
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        invisible = try container.decodeIfPresent(Set<String>.self, forKey: .invisible) ?? []
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(hidden, forKey: .hidden)
        try container.encode(invisible, forKey: .invisible)
        try container.encode(order, forKey: .order)
    }

    mutating func moveItem(_ id: String, onto target: String) {
        guard id != target,
              let from = order.firstIndex(of: id),
              let to = order.firstIndex(of: target)
        else {
            return
        }
        order.remove(at: from)
        order.insert(id, at: to)
    }
}

struct ProfileTrigger: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var profileID: UUID
    var conditions: [ProfileCondition] = []
    var matchMode: ConditionMatchMode = .all
    var isEnabled = true

    func matches(now: Date, inside: Set<UUID>, power: PowerState, apps: AppState = .empty, calendar: Calendar) -> Bool {
        guard isEnabled, !conditions.isEmpty else {
            return false
        }
        let results = conditions.map {
            $0.matches(now: now, inside: inside, power: power, apps: apps, calendar: calendar)
        }
        switch matchMode {
        case .all:
            return results.allSatisfy { $0 }
        case .any:
            return results.contains(true)
        }
    }
}

struct ProfileCondition: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var kind: Kind

    enum Kind: Codable, Equatable, Sendable {
        case location(ProfileLocation)
        case schedule(WeeklySchedule)
        case batteryLevel(BatteryComparison, Int)
        case powerSource(PowerSourceKind)
        case wifi(ssid: String)
        case appRunning(bundleIdentifier: String)
        case appFocused(bundleIdentifier: String, delaySeconds: Int)
    }

    func matches(now: Date, inside: Set<UUID>, power: PowerState, apps: AppState = .empty, calendar: Calendar) -> Bool {
        switch kind {
        case .location:
            return inside.contains(id)
        case .schedule(let schedule):
            return schedule.isActive(at: now, calendar: calendar)
        case .batteryLevel(let comparison, let level):
            guard let battery = power.batteryLevel else {
                return false
            }
            switch comparison {
            case .below:
                return battery < level
            case .above:
                return battery > level
            }
        case .powerSource(let source):
            switch source {
            case .battery:
                return !power.isConnected
            case .wall:
                return power.isConnected
            }
        case .wifi(let ssid):
            guard !ssid.isEmpty, let current = power.wifiSSID else {
                return false
            }
            return current.caseInsensitiveCompare(ssid) == .orderedSame
        case .appRunning(let bundle):
            return apps.runningBundles.contains(bundle)
        case .appFocused(let bundle, let delaySeconds):
            guard apps.frontmostBundle == bundle else {
                return false
            }
            guard delaySeconds > 0 else {
                return true
            }
            guard let since = apps.frontmostSince else {
                return false
            }
            return now.timeIntervalSince(since) >= TimeInterval(delaySeconds)
        }
    }
}

struct ProfileLocation: Codable, Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var radius: Double = 250
}

struct WeeklySchedule: Codable, Equatable, Sendable {
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var startMinutes = 9 * 60
    var endMinutes = 17 * 60
    var isAllDay = false

    func isActive(at date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        if isAllDay {
            return weekdays.contains(weekday)
        }
        guard startMinutes != endMinutes else {
            return false
        }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let now = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if startMinutes < endMinutes {
            return weekdays.contains(weekday) && now >= startMinutes && now < endMinutes
        }
        if weekdays.contains(weekday), now >= startMinutes {
            return true
        }
        return weekdays.contains(previous(weekday)) && now < endMinutes
    }

    private func previous(_ weekday: Int) -> Int {
        weekday == 1 ? 7 : weekday - 1
    }
}

struct PowerState: Equatable, Sendable {
    var batteryLevel: Int?
    var isConnected: Bool
    var wifiSSID: String?
}

struct AppState: Equatable, Sendable {
    var runningBundles: Set<String> = []
    var frontmostBundle: String?
    var frontmostSince: Date?

    static let empty = AppState()
}

enum BatteryComparison: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case below
    case above

    var id: String { rawValue }
    var labelKey: String { "app.profiles.battery.\(rawValue)" }
}

enum PowerSourceKind: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case battery
    case wall

    var id: String { rawValue }
    var labelKey: String { "app.profiles.power.\(rawValue)" }
}

enum ConditionMatchMode: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case all
    case any

    var id: String { rawValue }
    var labelKey: String { "app.profiles.match.\(rawValue)" }
}

enum TriggerCheckInterval: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case fiveSeconds = "5s"
    case tenSeconds = "10s"
    case thirtySeconds = "30s"
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case thirtyMinutes = "30m"
    case oneHour = "1h"

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .fiveSeconds: 5
        case .tenSeconds: 10
        case .thirtySeconds: 30
        case .oneMinute: 60
        case .fiveMinutes: 300
        case .fifteenMinutes: 900
        case .thirtyMinutes: 1800
        case .oneHour: 3600
        }
    }

    var labelKey: String { "app.profiles.interval.\(rawValue)" }
}

enum NoMatchBehavior: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case defaultProfile
    case keepCurrent

    var id: String { rawValue }
    var labelKey: String { "app.profiles.fallback.\(rawValue)" }
}
