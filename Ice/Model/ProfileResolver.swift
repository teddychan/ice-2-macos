import Foundation

struct ProfileResolution: Equatable {
    var profileID: UUID?
    var clearManual: Bool
}

enum ProfileResolver {
    static func resolve(
        triggers: [ProfileTrigger],
        profiles: [IceProfile],
        defaultID: UUID?,
        fallback: NoMatchBehavior,
        inside: Set<UUID>,
        manualID: UUID?,
        power: PowerState,
        apps: AppState = .empty,
        now: Date,
        calendar: Calendar
    ) -> ProfileResolution {
        let validIDs = Set(profiles.map(\.id))

        let manualID = manualID.flatMap { validIDs.contains($0) ? $0 : nil }

        if let match = triggers.first(where: {
            validIDs.contains($0.profileID)
                && $0.matches(now: now, inside: inside, power: power, apps: apps, calendar: calendar)
        }) {
            return ProfileResolution(profileID: match.profileID, clearManual: manualID != nil)
        }

        if let manualID {
            return ProfileResolution(profileID: manualID, clearManual: false)
        }

        switch fallback {
        case .defaultProfile:
            let defaultID = defaultID.flatMap { validIDs.contains($0) ? $0 : nil }
            return ProfileResolution(profileID: defaultID, clearManual: false)
        case .keepCurrent:
            return ProfileResolution(profileID: nil, clearManual: false)
        }
    }
}
