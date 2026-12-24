import Foundation

struct ProfileSpacer: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var visibility: ItemVisibility = .show

    init(id: UUID, visibility: ItemVisibility = .show) {
        self.id = id
        self.visibility = visibility
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case visibility
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        visibility = try container.decodeIfPresent(ItemVisibility.self, forKey: .visibility) ?? .show
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(visibility, forKey: .visibility)
    }
}

struct IceProfile: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var hidden: Set<String> = []
    var invisible: Set<String> = []
    var order: [String] = []
    var spacers: [ProfileSpacer] = []
    /// Whether `spacers` is part of this profile. False for profiles saved before
    /// profiles carried spacers, so applying one leaves the current spacers alone.
    var managesSpacers = true

    init(
        id: UUID = UUID(),
        name: String,
        hidden: Set<String> = [],
        invisible: Set<String> = [],
        order: [String] = [],
        spacers: [ProfileSpacer] = [],
        managesSpacers: Bool = true
    ) {
        self.id = id
        self.name = name
        self.hidden = hidden
        self.invisible = invisible
        self.order = order
        self.spacers = spacers
        self.managesSpacers = managesSpacers
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case hidden
        case invisible
        case order
        case spacers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        invisible = try container.decodeIfPresent(Set<String>.self, forKey: .invisible) ?? []
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let decodedSpacers = try container.decodeIfPresent([ProfileSpacer].self, forKey: .spacers)
        spacers = decodedSpacers ?? []
        managesSpacers = decodedSpacers != nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(hidden, forKey: .hidden)
        try container.encode(invisible, forKey: .invisible)
        try container.encode(order, forKey: .order)
        if managesSpacers {
            try container.encode(spacers, forKey: .spacers)
        }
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

extension ProfileCondition.Kind {
    private enum CodingKeys: String, CodingKey {
        case location
        case schedule
        case batteryLevel
        case powerSource
        case wifi
        case appRunning
        case appFocused
        case batteryBelow
        case batteryAbove
        case powerConnected
        case powerDisconnected
    }

    private enum ValueKey: String, CodingKey {
        case value = "_0"
    }

    private enum BatteryKeys: String, CodingKey {
        case comparison = "_0"
        case level = "_1"
    }

    private enum WiFiKeys: String, CodingKey {
        case ssid
    }

    private enum AppRunningKeys: String, CodingKey {
        case bundleIdentifier
    }

    private enum AppFocusedKeys: String, CodingKey {
        case bundleIdentifier
        case delaySeconds
    }

    private struct WiFi: Decodable {
        let ssid: String
    }

    private struct AppRunning: Decodable {
        let bundleIdentifier: String
    }

    private struct AppFocused: Decodable {
        let bundleIdentifier: String
        let delaySeconds: Int
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.location) {
            let nested = try container.nestedContainer(keyedBy: ValueKey.self, forKey: .location)
            self = .location(try nested.decode(ProfileLocation.self, forKey: .value))
            return
        }
        if container.contains(.schedule) {
            let nested = try container.nestedContainer(keyedBy: ValueKey.self, forKey: .schedule)
            self = .schedule(try nested.decode(WeeklySchedule.self, forKey: .value))
            return
        }
        if container.contains(.batteryLevel) {
            let nested = try container.nestedContainer(keyedBy: BatteryKeys.self, forKey: .batteryLevel)
            let comparison = try nested.decode(BatteryComparison.self, forKey: .comparison)
            let level = try nested.decode(Int.self, forKey: .level)
            self = .batteryLevel(comparison, level)
            return
        }
        if container.contains(.batteryBelow) {
            let nested = try container.nestedContainer(keyedBy: ValueKey.self, forKey: .batteryBelow)
            self = .batteryLevel(.below, try nested.decode(Int.self, forKey: .value))
            return
        }
        if container.contains(.batteryAbove) {
            let nested = try container.nestedContainer(keyedBy: ValueKey.self, forKey: .batteryAbove)
            self = .batteryLevel(.above, try nested.decode(Int.self, forKey: .value))
            return
        }
        if container.contains(.powerSource) {
            let nested = try container.nestedContainer(keyedBy: ValueKey.self, forKey: .powerSource)
            self = .powerSource(try nested.decode(PowerSourceKind.self, forKey: .value))
            return
        }
        if container.contains(.powerConnected) {
            self = .powerSource(.wall)
            return
        }
        if container.contains(.powerDisconnected) {
            self = .powerSource(.battery)
            return
        }
        if container.contains(.wifi) {
            self = .wifi(ssid: try container.decode(WiFi.self, forKey: .wifi).ssid)
            return
        }
        if container.contains(.appRunning) {
            self = .appRunning(bundleIdentifier: try container.decode(AppRunning.self, forKey: .appRunning).bundleIdentifier)
            return
        }
        if container.contains(.appFocused) {
            let value = try container.decode(AppFocused.self, forKey: .appFocused)
            self = .appFocused(bundleIdentifier: value.bundleIdentifier, delaySeconds: value.delaySeconds)
            return
        }
        throw DecodingError.dataCorrupted(.init(
            codingPath: decoder.codingPath,
            debugDescription: "Unknown profile condition"
        ))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .location(let value):
            var nested = container.nestedContainer(keyedBy: ValueKey.self, forKey: .location)
            try nested.encode(value, forKey: .value)
        case .schedule(let value):
            var nested = container.nestedContainer(keyedBy: ValueKey.self, forKey: .schedule)
            try nested.encode(value, forKey: .value)
        case .batteryLevel(let comparison, let level):
            var nested = container.nestedContainer(keyedBy: BatteryKeys.self, forKey: .batteryLevel)
            try nested.encode(comparison, forKey: .comparison)
            try nested.encode(level, forKey: .level)
        case .powerSource(let source):
            var nested = container.nestedContainer(keyedBy: ValueKey.self, forKey: .powerSource)
            try nested.encode(source, forKey: .value)
        case .wifi(let ssid):
            var nested = container.nestedContainer(keyedBy: WiFiKeys.self, forKey: .wifi)
            try nested.encode(ssid, forKey: .ssid)
        case .appRunning(let bundle):
            var nested = container.nestedContainer(keyedBy: AppRunningKeys.self, forKey: .appRunning)
            try nested.encode(bundle, forKey: .bundleIdentifier)
        case .appFocused(let bundle, let delay):
            var nested = container.nestedContainer(keyedBy: AppFocusedKeys.self, forKey: .appFocused)
            try nested.encode(bundle, forKey: .bundleIdentifier)
            try nested.encode(delay, forKey: .delaySeconds)
        }
    }
}
