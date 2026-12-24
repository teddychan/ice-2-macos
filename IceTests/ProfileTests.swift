import Foundation
import Testing
@testable import Ice_2

struct WeeklyScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        components.timeZone = TimeZone(secondsFromGMT: 0)
        return calendar.date(from: components)!
    }

    @Test func sameDayWindow() {
        let schedule = WeeklySchedule(weekdays: [2], startMinutes: 9 * 60, endMinutes: 17 * 60)
        #expect(schedule.isActive(at: date(day: 7, hour: 10), calendar: calendar))
        #expect(!schedule.isActive(at: date(day: 7, hour: 8), calendar: calendar))
        #expect(!schedule.isActive(at: date(day: 6, hour: 10), calendar: calendar))
    }

    @Test func overnightWindowUsesTheStartingDay() {
        let schedule = WeeklySchedule(weekdays: [2], startMinutes: 22 * 60, endMinutes: 6 * 60)
        #expect(schedule.isActive(at: date(day: 7, hour: 23), calendar: calendar))
        #expect(schedule.isActive(at: date(day: 8, hour: 5), calendar: calendar))
        #expect(!schedule.isActive(at: date(day: 8, hour: 7), calendar: calendar))
        #expect(!schedule.isActive(at: date(day: 7, hour: 21), calendar: calendar))
    }

    @Test func allDayIgnoresTheTimes() {
        let schedule = WeeklySchedule(weekdays: [2], isAllDay: true)
        #expect(schedule.isActive(at: date(day: 7, hour: 0), calendar: calendar))
        #expect(schedule.isActive(at: date(day: 7, hour: 23, minute: 59), calendar: calendar))
        #expect(!schedule.isActive(at: date(day: 8, hour: 12), calendar: calendar))
    }
}

struct ProfileConditionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar { Calendar(identifier: .gregorian) }

    private func power(level: Int?, connected: Bool, wifi: String? = nil) -> PowerState {
        PowerState(batteryLevel: level, isConnected: connected, wifiSSID: wifi)
    }

    @Test func batteryThresholds() {
        let below = ProfileCondition(kind: .batteryLevel(.below, 20))
        let above = ProfileCondition(kind: .batteryLevel(.above, 80))
        #expect(below.matches(now: now, inside: [], power: power(level: 15, connected: false), calendar: calendar))
        #expect(!below.matches(now: now, inside: [], power: power(level: 25, connected: false), calendar: calendar))
        #expect(!below.matches(now: now, inside: [], power: power(level: nil, connected: true), calendar: calendar))
        #expect(above.matches(now: now, inside: [], power: power(level: 90, connected: true), calendar: calendar))
        #expect(!above.matches(now: now, inside: [], power: power(level: 70, connected: true), calendar: calendar))
    }

    @Test func powerConditions() {
        let connected = ProfileCondition(kind: .powerSource(.wall))
        let disconnected = ProfileCondition(kind: .powerSource(.battery))
        #expect(connected.matches(now: now, inside: [], power: power(level: 50, connected: true), calendar: calendar))
        #expect(!connected.matches(now: now, inside: [], power: power(level: 50, connected: false), calendar: calendar))
        #expect(disconnected.matches(now: now, inside: [], power: power(level: 50, connected: false), calendar: calendar))
        #expect(!disconnected.matches(now: now, inside: [], power: power(level: 50, connected: true), calendar: calendar))
    }

    @Test func wifiNameIsCaseInsensitive() {
        let condition = ProfileCondition(kind: .wifi(ssid: "Office"))
        #expect(condition.matches(now: now, inside: [], power: power(level: nil, connected: true, wifi: "office"), calendar: calendar))
        #expect(!condition.matches(now: now, inside: [], power: power(level: nil, connected: true, wifi: "Home"), calendar: calendar))
        #expect(!condition.matches(now: now, inside: [], power: power(level: nil, connected: true, wifi: nil), calendar: calendar))
    }

    @Test func locationUsesTheConditionID() {
        let condition = ProfileCondition(kind: .location(ProfileLocation(latitude: 0, longitude: 0)))
        #expect(condition.matches(now: now, inside: [condition.id], power: power(level: nil, connected: true), calendar: calendar))
        #expect(!condition.matches(now: now, inside: [], power: power(level: nil, connected: true), calendar: calendar))
    }

    @Test func appConditions() {
        let running = ProfileCondition(kind: .appRunning(bundleIdentifier: "com.example.App"))
        let focused = ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.App", delaySeconds: 0))
        let delayed = ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.App", delaySeconds: 5))
        let settled = AppState(
            runningBundles: ["com.example.App"],
            frontmostBundle: "com.example.App",
            frontmostSince: now.addingTimeInterval(-6)
        )
        #expect(running.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: settled, calendar: calendar))
        #expect(focused.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: settled, calendar: calendar))
        #expect(delayed.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: settled, calendar: calendar))

        let justFocused = AppState(
            runningBundles: ["com.example.App"],
            frontmostBundle: "com.example.App",
            frontmostSince: now.addingTimeInterval(-2)
        )
        #expect(!delayed.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: justFocused, calendar: calendar))

        let other = AppState(
            runningBundles: [],
            frontmostBundle: "com.example.Other",
            frontmostSince: now
        )
        #expect(!running.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: other, calendar: calendar))
        #expect(!focused.matches(now: now, inside: [], power: power(level: nil, connected: true), apps: other, calendar: calendar))
    }
}

struct TriggerMatchingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar { Calendar(identifier: .gregorian) }
    private let profileID = UUID()

    private func power(level: Int) -> PowerState {
        PowerState(batteryLevel: level, isConnected: false, wifiSSID: nil)
    }

    @Test func allRequiresEveryCondition() {
        let location = ProfileCondition(kind: .location(ProfileLocation(latitude: 0, longitude: 0)))
        let battery = ProfileCondition(kind: .batteryLevel(.below, 20))
        let trigger = ProfileTrigger(
            name: "Office",
            profileID: profileID,
            conditions: [location, battery],
            matchMode: .all
        )
        #expect(trigger.matches(now: now, inside: [location.id], power: power(level: 15), calendar: calendar))
        #expect(!trigger.matches(now: now, inside: [location.id], power: power(level: 50), calendar: calendar))
        #expect(!trigger.matches(now: now, inside: [], power: power(level: 15), calendar: calendar))
    }

    @Test func anyRequiresOneCondition() {
        let location = ProfileCondition(kind: .location(ProfileLocation(latitude: 0, longitude: 0)))
        let battery = ProfileCondition(kind: .batteryLevel(.below, 20))
        let trigger = ProfileTrigger(
            name: "Office",
            profileID: profileID,
            conditions: [location, battery],
            matchMode: .any
        )
        #expect(trigger.matches(now: now, inside: [], power: power(level: 15), calendar: calendar))
        #expect(trigger.matches(now: now, inside: [location.id], power: power(level: 50), calendar: calendar))
        #expect(!trigger.matches(now: now, inside: [], power: power(level: 50), calendar: calendar))
    }

    @Test func aDisabledTriggerNeverMatches() {
        let trigger = ProfileTrigger(
            name: "Off",
            profileID: profileID,
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 20))],
            isEnabled: false
        )
        #expect(!trigger.matches(now: now, inside: [], power: power(level: 15), calendar: calendar))
    }

    @Test func aTriggerWithNoConditionsNeverMatches() {
        let trigger = ProfileTrigger(name: "Empty", profileID: profileID)
        #expect(!trigger.matches(now: now, inside: [], power: power(level: 15), calendar: calendar))
    }
}

struct ProfileResolverTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar { Calendar(identifier: .gregorian) }

    private func power(level: Int) -> PowerState {
        PowerState(batteryLevel: level, isConnected: true, wifiSSID: nil)
    }

    private func resolve(
        triggers: [ProfileTrigger] = [],
        profiles: [IceProfile],
        defaultID: UUID? = nil,
        fallback: NoMatchBehavior = .keepCurrent,
        inside: Set<UUID> = [],
        manualID: UUID? = nil,
        power: PowerState
    ) -> ProfileResolution {
        ProfileResolver.resolve(
            triggers: triggers,
            profiles: profiles,
            defaultID: defaultID,
            fallback: fallback,
            inside: inside,
            manualID: manualID,
            power: power,
            now: now,
            calendar: calendar
        )
    }

    @Test func fallsBackToTheDefaultProfile() {
        let defaultProfile = IceProfile(name: "Default")
        let resolution = resolve(
            profiles: [defaultProfile],
            defaultID: defaultProfile.id,
            fallback: .defaultProfile,
            power: power(level: 50)
        )
        #expect(resolution.profileID == defaultProfile.id)
        #expect(!resolution.clearManual)
    }

    @Test func canKeepTheCurrentLayout() {
        let defaultProfile = IceProfile(name: "Default")
        let resolution = resolve(
            profiles: [defaultProfile],
            defaultID: defaultProfile.id,
            fallback: .keepCurrent,
            power: power(level: 50)
        )
        #expect(resolution.profileID == nil)
    }

    @Test func aManualChoiceWinsUntilATriggerMatches() {
        let manual = IceProfile(name: "Manual")
        let auto = IceProfile(name: "Auto")
        let trigger = ProfileTrigger(
            name: "Low battery",
            profileID: auto.id,
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 20))]
        )
        let manualResolution = resolve(
            triggers: [trigger],
            profiles: [manual, auto],
            manualID: manual.id,
            power: power(level: 50)
        )
        #expect(manualResolution.profileID == manual.id)
        #expect(!manualResolution.clearManual)

        let matchResolution = resolve(
            triggers: [trigger],
            profiles: [manual, auto],
            manualID: manual.id,
            power: power(level: 10)
        )
        #expect(matchResolution.profileID == auto.id)
        #expect(matchResolution.clearManual)
    }

    @Test func aDeletedManualProfileIsIgnored() {
        let resolution = resolve(
            profiles: [],
            manualID: UUID(),
            power: power(level: 50)
        )
        #expect(resolution.profileID == nil)
        #expect(!resolution.clearManual)
    }

    @Test func aTriggerForADeletedProfileIsIgnored() {
        let trigger = ProfileTrigger(
            name: "Missing",
            profileID: UUID(),
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 20))]
        )
        let resolution = resolve(
            triggers: [trigger],
            profiles: [],
            power: power(level: 10)
        )
        #expect(resolution.profileID == nil)
    }

    @Test func theFirstMatchingTriggerWins() {
        let first = IceProfile(name: "First")
        let second = IceProfile(name: "Second")
        let low = ProfileTrigger(
            name: "Low",
            profileID: first.id,
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 20))]
        )
        let alsoLow = ProfileTrigger(
            name: "Also low",
            profileID: second.id,
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 30))]
        )
        let resolution = resolve(
            triggers: [low, alsoLow],
            profiles: [first, second],
            power: power(level: 10)
        )
        #expect(resolution.profileID == first.id)
    }

    @Test func aDisabledTriggerIsIgnored() {
        let auto = IceProfile(name: "Auto")
        let trigger = ProfileTrigger(
            name: "Off",
            profileID: auto.id,
            conditions: [ProfileCondition(kind: .batteryLevel(.below, 20))],
            isEnabled: false
        )
        let resolution = resolve(
            triggers: [trigger],
            profiles: [auto],
            power: power(level: 10)
        )
        #expect(resolution.profileID == nil)
    }

    @Test func aTriggerWithNoConditionsNeverApplies() {
        let auto = IceProfile(name: "Auto")
        let trigger = ProfileTrigger(name: "Empty", profileID: auto.id)
        let resolution = resolve(
            triggers: [trigger],
            profiles: [auto],
            power: power(level: 10)
        )
        #expect(resolution.profileID == nil)
    }
}

@MainActor
struct ProfileApplyTests {
    @Test func applyingAProfileSetsTheLayoutAndKeepsTheItemOrder() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let hide = MenuBarItem(id: "bundle:com.example.hide", name: "Hide")!
        let invisible = MenuBarItem(id: "bundle:com.example.invisible", name: "Invisible")!
        model.update(discovered: [hide, invisible])
        let order = model.settings.order
        let names = model.settings.names
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        let profile = IceProfile(
            name: "Office",
            hidden: [hide.id, invisible.id],
            invisible: [invisible.id]
        )
        model.apply(profile)

        #expect(model.settings.hidden == [hide.id, invisible.id])
        #expect(model.settings.invisible == [invisible.id])
        #expect(model.settings.order == order)
        #expect(model.settings.names == names)
        #expect(model.activeProfileID == profile.id)
        #expect(changes > 0)
    }

    @Test func applyingAProfileAppliesItsSpacers() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        model.addSpacer()
        let visible = model.spacers[0]
        let hidden = model.spacers[1]
        model.setSpacerWidth(50, for: visible)
        let profile = IceProfile(
            name: "Office",
            spacers: [ProfileSpacer(id: visible.id, visibility: .invisible)]
        )
        model.apply(profile)
        #expect(model.spacers[0].width == 50)
        #expect(model.spacers[0].name == visible.name)
        #expect(model.spacers[0].visibility == .invisible)
        #expect(model.spacers[1].visibility == .hide)
        #expect(model.spacers[1].name == hidden.name)
    }

    @Test func aLegacyProfileLeavesCurrentSpacersAlone() throws {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        let spacer = model.spacers[0]
        let legacy = try JSONDecoder().decode(IceProfile.self, from: Data(#"{"name":"Old"}"#.utf8))

        model.apply(legacy)

        #expect(model.spacers == [spacer])
    }

    @Test func applyingAProfileAppliesItsSpacerOrder() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        let item = MenuBarItem(id: "bundle:com.example.item", name: "Item")!
        model.update(discovered: [item])
        model.addSpacer()
        let spacer = model.spacers[0]
        model.setAllowsMenuBarReordering(true)

        let profile = IceProfile(
            name: "Ordered",
            order: [spacer.itemID, item.id],
            spacers: [ProfileSpacer(id: spacer.id, visibility: .show)]
        )
        model.apply(profile)

        #expect(model.settings.order == [spacer.itemID, item.id])
    }

    @Test func newProfileCapturesCurrentSpacers() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()

        let profile = model.newProfile()

        #expect(profile.spacers == [ProfileSpacer(id: model.spacers[0].id, visibility: .show)])
        #expect(profile.order.contains(model.spacers[0].itemID))
    }

    @Test func applyingAProfileAppliesItsOrder() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        let second = MenuBarItem(id: "bundle:com.example.second", name: "Second")!
        let third = MenuBarItem(id: "bundle:com.example.third", name: "Third")!
        model.update(discovered: [first, second, third])
        model.setAllowsMenuBarReordering(true)

        let profile = IceProfile(name: "Ordered", order: [third.id, first.id, second.id])
        model.apply(profile)

        #expect(model.settings.order == [third.id, first.id, second.id])
    }

    @Test func applyingAProfileKeepsItemsOutsideItsOrder() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        let second = MenuBarItem(id: "bundle:com.example.second", name: "Second")!
        let third = MenuBarItem(id: "bundle:com.example.third", name: "Third")!
        let fourth = MenuBarItem(id: "bundle:com.example.fourth", name: "Fourth")!
        model.update(discovered: [first, second, third, fourth])
        model.setAllowsMenuBarReordering(true)

        let profile = IceProfile(name: "Ordered", order: [third.id, first.id])
        model.apply(profile)

        #expect(model.settings.order == [third.id, first.id, second.id, fourth.id])
    }

    @Test func applyingAProfileDoesNotReorderWhenDisabled() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        let second = MenuBarItem(id: "bundle:com.example.second", name: "Second")!
        let third = MenuBarItem(id: "bundle:com.example.third", name: "Third")!
        model.update(discovered: [first, second, third])
        model.setAllowsMenuBarReordering(false)
        let order = model.settings.order
        var changes = 0
        model.onProfileOrderChange = { _ in changes += 1 }

        let profile = IceProfile(name: "Ordered", order: [third.id, first.id, second.id])
        model.apply(profile)

        #expect(model.settings.order == order)
        #expect(changes == 0)
    }

    @Test func applyingAProfileReordersWhenEnabled() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        let second = MenuBarItem(id: "bundle:com.example.second", name: "Second")!
        let third = MenuBarItem(id: "bundle:com.example.third", name: "Third")!
        model.update(discovered: [first, second, third])
        model.setAllowsMenuBarReordering(true)
        var change: ProfileOrderChange?
        model.onProfileOrderChange = { change = $0 }

        let profile = IceProfile(name: "Ordered", order: [third.id, first.id, second.id])
        model.apply(profile)

        #expect(model.settings.order == [third.id, first.id, second.id])
        #expect(change?.order == [third.id, first.id, second.id])
    }

    @Test func applyingAProfileArrangesWhenItsOrderIsAlreadyStored() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        let second = MenuBarItem(id: "bundle:com.example.second", name: "Second")!
        model.update(discovered: [first, second])
        model.setAllowsMenuBarReordering(true)
        let order = model.settings.order
        var change: ProfileOrderChange?
        model.onProfileOrderChange = { change = $0 }

        model.apply(IceProfile(name: "Same", order: order))

        #expect(change?.order == order)
    }

    @Test func reapplyingTheActiveProfileOnlyArrangesManually() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let first = MenuBarItem(id: "bundle:com.example.first", name: "First")!
        model.update(discovered: [first])
        model.setAllowsMenuBarReordering(true)
        let profile = IceProfile(name: "Same", order: model.settings.order)
        model.apply(profile)

        var changes = 0
        model.onProfileOrderChange = { _ in changes += 1 }
        model.apply(profile)
        #expect(changes == 0)

        model.applyManually(profile)
        #expect(changes == 1)
    }

    @Test func focusedDelaysIgnoreDisabledAndOrphanedTriggers() {
        let valid = UUID()
        let orphaned = UUID()
        let trigger = ProfileTrigger(
            name: "Valid",
            profileID: valid,
            conditions: [
                ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.app", delaySeconds: 2)),
            ]
        )
        let disabled = ProfileTrigger(
            name: "Disabled",
            profileID: valid,
            conditions: [
                ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.app", delaySeconds: 20)),
            ],
            isEnabled: false
        )
        let orphan = ProfileTrigger(
            name: "Orphan",
            profileID: orphaned,
            conditions: [
                ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.app", delaySeconds: 30)),
            ]
        )
        let delays = ProfileController.focusedDelays(
            for: "com.example.app",
            triggers: [trigger, disabled, orphan],
            profileIDs: [valid]
        )
        #expect(delays == [2])
    }

    @Test func addingAProfileSavesIt() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let profile = model.newProfile()
        model.updateProfile(profile)

        #expect(model.profiles.contains { $0.id == profile.id })
    }

    @Test func addingATriggerSavesIt() throws {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let profile = model.newProfile()
        model.updateProfile(profile)
        let trigger = try #require(model.newTrigger())
        model.updateTrigger(trigger)

        #expect(model.triggers.contains { $0.id == trigger.id })
    }

    @Test func aJustShownItemStaysListed() {
        let (_, suite) = ScratchDefaults.make(label: "Profiles")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

        let item = MenuBarItem(id: "bundle:com.example.item", name: "Item")!
        model.update(discovered: [item])
        model.setVisibility(.hide, for: item)
        model.update(discovered: [])

        model.apply(IceProfile(name: "Show"))

        #expect(model.listedItems.map(\.id).contains(item.id))
    }
}

struct IceProfileCodableTests {
    @Test func aProfileWithoutOrderStillDecodes() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","name":"Old","hidden":[],"invisible":[]}
        """
        let profile = try JSONDecoder().decode(IceProfile.self, from: Data(json.utf8))
        #expect(profile.id == id)
        #expect(profile.name == "Old")
        #expect(profile.order.isEmpty)
        #expect(!profile.managesSpacers)
    }

    @Test func profileSpacersRoundTrip() throws {
        let spacerID = UUID()
        let entry = ProfileSpacer(id: spacerID, visibility: .invisible)
        let profile = IceProfile(
            name: "With Spacer",
            order: [MenuBarSpacer.itemIDPrefix + spacerID.uuidString],
            spacers: [entry]
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(IceProfile.self, from: data)
        #expect(decoded == profile)
        #expect(decoded.managesSpacers)
        #expect(decoded.spacers == [entry])
    }

    @Test func oldSpacerWithoutVisibilityShows() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","name":"Spacer 1","width":30}
        """
        let spacer = try JSONDecoder().decode(MenuBarSpacer.self, from: Data(json.utf8))
        #expect(spacer.id == id)
        #expect(spacer.width == 30)
        #expect(spacer.visibility == .show)
    }

    @Test func oldBatteryConditionsDecode() throws {
        let below = """
        {"id":"\(UUID().uuidString)","kind":{"batteryBelow":{"_0":20}}}
        """
        let above = """
        {"id":"\(UUID().uuidString)","kind":{"batteryAbove":{"_0":80}}}
        """
        let belowCondition = try JSONDecoder().decode(ProfileCondition.self, from: Data(below.utf8))
        let aboveCondition = try JSONDecoder().decode(ProfileCondition.self, from: Data(above.utf8))
        #expect(belowCondition.kind == .batteryLevel(.below, 20))
        #expect(aboveCondition.kind == .batteryLevel(.above, 80))
    }

    @Test func oldPowerConditionsDecode() throws {
        let connected = """
        {"id":"\(UUID().uuidString)","kind":{"powerConnected":{}}}
        """
        let disconnected = """
        {"id":"\(UUID().uuidString)","kind":{"powerDisconnected":{}}}
        """
        let connectedCondition = try JSONDecoder().decode(ProfileCondition.self, from: Data(connected.utf8))
        let disconnectedCondition = try JSONDecoder().decode(ProfileCondition.self, from: Data(disconnected.utf8))
        #expect(connectedCondition.kind == .powerSource(.wall))
        #expect(disconnectedCondition.kind == .powerSource(.battery))
    }

    @Test func conditionsRoundTrip() throws {
        let conditions: [ProfileCondition] = [
            ProfileCondition(kind: .location(ProfileLocation(latitude: 1, longitude: 2))),
            ProfileCondition(kind: .schedule(WeeklySchedule())),
            ProfileCondition(kind: .batteryLevel(.below, 20)),
            ProfileCondition(kind: .powerSource(.wall)),
            ProfileCondition(kind: .wifi(ssid: "Office")),
            ProfileCondition(kind: .appRunning(bundleIdentifier: "com.example.App")),
            ProfileCondition(kind: .appFocused(bundleIdentifier: "com.example.App", delaySeconds: 5)),
        ]
        let profile = IceProfile(name: "All", hidden: ["a"], invisible: ["a"], order: ["a"])
        let trigger = ProfileTrigger(name: "Trigger", profileID: profile.id, conditions: conditions)
        let data = try JSONEncoder().encode(trigger)
        let decoded = try JSONDecoder().decode(ProfileTrigger.self, from: data)
        #expect(decoded == trigger)
    }
}

@MainActor
struct MenuBarSpacerTests {
    @Test func addingASpacerUsesTheNextNameAndDefaultWidth() {
        withEnglish {
            let (_, suite) = ScratchDefaults.make(label: "Spacers")
            defer { ScratchDefaults.destroy(suite) }
            let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)

            model.addSpacer()
            model.addSpacer()

            #expect(model.spacers.count == 2)
            #expect(model.spacers[0].name == "Spacer 1")
            #expect(model.spacers[1].name == "Spacer 2")
            #expect(model.spacers.allSatisfy { $0.width == 25 })
            #expect(model.spacers.allSatisfy { $0.visibility == .show })
            #expect(model.spacers.allSatisfy { $0.autosaveName.hasPrefix(MenuBarSpacer.autosaveNamePrefix) })
        }
    }

    @Test func spacersSurviveAReload() {
        let (_, suite) = ScratchDefaults.make(label: "Spacers")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        model.setSpacerName("Gap", for: model.spacers[0])
        model.setSpacerWidth(50, for: model.spacers[0])
        model.setSpacerVisibility(.hide, for: model.spacers[0])
        #expect(model.spacers[0].name == "Gap")
        #expect(model.spacers[0].visibility == .hide)

        let reloaded = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        #expect(reloaded.spacers == model.spacers)
    }

    @Test func deletingASpacerRemovesItFromProfiles() {
        let (_, suite) = ScratchDefaults.make(label: "Spacers")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        let spacer = model.spacers[0]
        model.updateProfile(IceProfile(
            name: "With Spacer",
            order: [spacer.itemID],
            spacers: [ProfileSpacer(id: spacer.id)]
        ))

        model.deleteSpacer(spacer)

        #expect(model.spacers.isEmpty)
        #expect(!model.settings.order.contains(spacer.itemID))
        #expect(model.profiles[0].spacers.isEmpty)
        #expect(!model.profiles[0].order.contains(spacer.itemID))
    }

    @Test func profileOrderKeepsSpacersInTheirSlots() {
        let spacers: Set<String> = ["spacer:1", "spacer:2"]
        let desired = MenuBarController.desiredOrder(
            current: ["a", "spacer:1", "b", "spacer:2", "c"],
            order: ["c", "b", "a"],
            spacers: spacers
        )
        #expect(desired == ["c", "spacer:1", "b", "spacer:2", "a"])
        #expect(MenuBarController.desiredOrder(
            current: ["a", "ice"],
            order: ["a"],
            spacers: []
        ) == ["a", "ice"])
        #expect(MenuBarController.desiredOrder(
            current: ["a", "spacer:1", "b"],
            order: ["b", "spacer:1", "a"],
            spacers: []
        ) == ["b", "spacer:1", "a"])
    }

    @Test func spacerFramesAreTrackedApartFromTheIceIcon() {
        let spacerID = UUID()
        let rows = [
            [
                "bundle": Constants.releaseBundleIdentifier,
                "identifier": Constants.iceIconIdentifier,
                "name": "Ice 2",
                "frame": "10.00,0.00,20.00,24.00",
            ],
            [
                "bundle": Constants.releaseBundleIdentifier,
                "identifier": MenuBarSpacer.autosaveNamePrefix + spacerID.uuidString,
                "name": "Ice 2",
                "frame": "40.00,0.00,24.00,24.00",
            ],
            [
                "bundle": "com.example.app",
                "name": "Example",
                "frame": "80.00,0.00,20.00,24.00",
                "count": "1",
            ],
        ]
        let result = MenuBarController.frames(
            from: rows,
            hasSpacers: true,
            main: CGRect(x: 0, y: 0, width: 1000, height: 40)
        )
        #expect(result.frames[MenuBarController.iceItemID]?.midX == 20)
        #expect(result.frames[MenuBarController.spacerFramePrefix + spacerID.uuidString]?.midX == 52)
        #expect(result.frames["bundle:com.example.app"]?.midX == 90)
        #expect(result.anchors.isEmpty)
    }

    @Test func spacerWidthIsClamped() {
        let (_, suite) = ScratchDefaults.make(label: "Spacers")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        let spacer = model.spacers[0]

        model.setSpacerWidth(0, for: spacer)
        #expect(model.spacers[0].width == 0)
        model.setSpacerWidth(4, for: spacer)
        #expect(model.spacers[0].width == 5)
        model.setSpacerWidth(120, for: spacer)
        #expect(model.spacers[0].width == 80)
        model.setSpacerWidth(32, for: spacer)
        #expect(model.spacers[0].width == 30)
    }

    @Test func deletingASpacerRemovesIt() {
        let (_, suite) = ScratchDefaults.make(label: "Spacers")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        model.addSpacer()
        model.addSpacer()
        let first = model.spacers[0]

        model.deleteSpacer(first)

        #expect(model.spacers.count == 1)
        #expect(model.spacers[0].name == "Spacer 2")
    }

    @Test func spacerChangesNotify() {
        let (_, suite) = ScratchDefaults.make(label: "Spacers")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        var changes = 0
        model.onSpacersChange = { changes += 1 }

        model.addSpacer()
        #expect(changes == 1)
        model.setSpacerWidth(40, for: model.spacers[0])
        #expect(changes == 2)
        model.deleteSpacer(model.spacers[0])
        #expect(changes == 3)
    }
}
