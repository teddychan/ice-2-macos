//
//  SwitchesValueTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// The app list, the settings of macOS items, the record and the plan, as plain values.
struct SwitchesValueTests {
    private func list(_ entries: Any...) -> AppSwitchList? { AppSwitchList(packedPlist(entries)) }

    // MARK: The list

    @Test func onlyTheFlagChanges() throws {
        let values: [Any] = [
            switchKey("a"), switchEntry("a", programs: ["a.helper"]), switchKey("b"), switchEntry("b", on: false),
            ["path": ["_0": "/x"]], ["isAllowed": true, "odd": 3] as [String: Any],
        ]
        let old = try #require(AppSwitchList(packedPlist(values)))
        let data = try #require(old.setting(["a": false, "b": true, "missing": false]).encoded())
        let new = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [Any])
        var a = switchEntry("a", programs: ["a.helper"]), b = switchEntry("b", on: false)
        a["isAllowed"] = false
        b["isAllowed"] = true
        #expect(PlistValue.same(new, [values[0], a, values[2], b, values[4], values[5]]))
    }

    @Test func badListsAreRefused() {
        #expect(AppSwitchList(nil) == nil)
        #expect(AppSwitchList("text") == nil)
        #expect(AppSwitchList(Data("no list".utf8)) == nil)
        #expect(AppSwitchList(packedPlist(["a": 1])) == nil)
        #expect(list(switchKey("a")) == nil)
        #expect(list(switchKey("a"), 5) == nil)
        #expect(list("a", switchEntry("a")) == nil)
        var large = switchEntry("a")
        large["large"] = Data(count: PlistValue.maximumBytes)
        #expect(list(switchKey("a"), large) == nil)
        large["large"] = Data(count: PlistValue.maximumBytes - 5000)
        #expect(list(switchKey("a"), large) != nil)
    }

    @Test func matchesOnlyForCertain() throws {
        let path: [String: Any] = ["path": ["_0": "/x"]]
        let switches = try #require(list(
            switchKey("a"), switchEntry("a", programs: ["a.helper", "shared", "own.entry"]),
            switchKey("b"), switchEntry("b", programs: ["shared", "in.path"]),
            switchKey("own.entry"), switchEntry("own.entry"),
            switchKey("twice"), switchEntry("twice"), switchKey("twice"), switchEntry("twice"),
            switchKey("number"), switchEntry("number", on: 1, programs: ["number.helper"]),
            switchKey("none"), ["location": switchKey("none")],
            path, ["isAllowed": true, "menuItemLocations": [switchKey("in.path"), switchKey("only.path")]] as [String: Any]
        ))
        #expect(switches.entry(for: "a") == "a")
        #expect(switches.entry(for: "a.helper") == "a")
        #expect(switches.entry(for: "own.entry") == "own.entry")
        for app in ["shared", "twice", "number", "number.helper", "none", "in.path", "only.path", "unknown"] {
            #expect(switches.entry(for: app) == nil, "\(app)")
        }
        #expect(switches.helpers == ["a.helper": "a"])
        #expect(switches.status(of: "a") == .on)
        #expect(switches.status(of: "unknown") == .gone)
        #expect(switches.status(of: "twice") == .unclear)
        #expect(switches.status(of: "number") == .unclear)
        #expect(PlistValue.same(switches.setting(["twice": false, "number": false, "none": false]).list, switches.list))
    }

    // MARK: macOS items

    @Test func knownValuesOfMacItems() throws {
        let wifi = try #require(MacItemSwitch.byItemID["system:6"])
        for value in [2, 8, 18] { #expect(wifi.judge(value)?.written as? Int == value) }
        #expect(wifi.judge(nil) == .notSet)
        #expect(SwitchValue.notSet.written == nil)
        for value: Any in [0, 24, -8, 2.5, Double.nan, Double.infinity, true, "8"] { #expect(wifi.judge(value) == nil) }
    }

    @Test func userSwitcherUsesItsControlCenterSetting() throws {
        let switcher = try #require(MacItemSwitch.byItemID["system:9"])
        #expect(switcher.setting == MacSetting(domain: "com.apple.controlcenter", key: "UserSwitcher", thisMacOnly: true))
        #expect(switcher.off == .number(8))
        #expect(switcher.shown == .number(2))
        for value in [2, 8, 18] { #expect(switcher.judge(value)?.written as? Int == value) }
    }

    /// Every macOS item 3.3.2 can hide either has a switch or is known to have none.
    @Test func everySystemItemIsCovered() {
        let covered = Set(MacItemSwitch.byItemID.keys).union(MacItemSwitch.withoutSwitch)
        for number in MenuBarItem.systemKeys.keys { #expect(covered.contains("system:\(number)")) }
    }

    // MARK: The record

    @Test func recordComesBackTheSame() throws {
        var record = SwitchRecord()
        #expect(try SwitchRecord(record.encoded()) == record)
        record.isUnanswered = true
        record.values = ["bundle:a": .flag(true), "system:6": .number(18), "system:5": .notSet]
        #expect(try SwitchRecord(record.encoded()) == record)
    }

    @Test func recordChangedByHandIsRefused() {
        func read(_ switches: Any, unanswered: Any? = false) -> SwitchRecord? {
            var list: [String: Any] = ["switches": switches]
            list["unanswered"] = unanswered
            return SwitchRecord(packedPlist(list))
        }
        #expect(read(["bundle:a": ["was": true]]) != nil)
        #expect(read(["bundle:a": ["was": false]]) == nil)
        #expect(read(["bundle:a": ["was": 1]]) == nil)
        #expect(read(["bundle:a": [String: Any]()]) == nil)
        #expect(read(["bundle:": ["was": true]]) == nil)
        #expect(read(["something": ["was": true]]) == nil)
        #expect(read(["system:6": ["was": 8]]) == nil)
        #expect(read(["system:6": ["was": 99]]) == nil)
        #expect(read(["system:2": ["was": 2]]) == nil)
        #expect(read(["bundle:com.apple.Spotlight": ["was": true]]) == nil)
        #expect(read("text") == nil)
        #expect(read([String: Any](), unanswered: nil) == nil)
        #expect(read([String: Any](), unanswered: 1) == nil)
    }

    // MARK: The plan

    private func plan(
        _ wanted: Set<String> = ["x"], revealing: String? = nil, recorded: Bool = false,
        session: SwitchSession = SwitchSession(), now: SwitchStatus
    ) -> SwitchPlan {
        SwitchPlan(wanted: wanted, revealing: revealing, record: recorded ? ["x": .flag(true)] : [:], session: session) { _ in now }
    }

    @Test func planFollowsTheRules() {
        // K8: on is turned off, whatever the record says.
        #expect(plan(now: .on).turnOff == ["x"])
        #expect(plan(recorded: true, now: .on).turnOff == ["x"])
        // K2, and nothing to do.
        #expect(plan(now: .off) == plan([], now: .off))
        #expect(plan(recorded: true, now: .off) == plan(now: .off))
        #expect(plan(now: .gone) == plan(now: .off))
        #expect(plan(now: .unclear) == plan(now: .off))
        // K3.
        #expect(plan([], recorded: true, now: .off).handBack == ["x"])
        #expect(plan([], recorded: true, now: .on).forget == ["x"])
        #expect(plan([], recorded: true, now: .gone).forget == ["x"])
        #expect(plan([], recorded: true, now: .unclear) == plan(now: .off))
        // K7.
        let seen = plan(recorded: true, session: SwitchSession(seenOff: ["x"]), now: .on)
        #expect(seen.leaveOn == ["x"] && seen.forget == ["x"] && seen.turnOff.isEmpty)
        // Opening from the Ice Bar, and closing.
        #expect(plan(revealing: "x", recorded: true, now: .off).reveal == ["x"])
        #expect(plan(revealing: "x", now: .off) == plan(now: .off))
        let outside = plan(revealing: "x", recorded: true, session: SwitchSession(seenOff: ["x"]), now: .on)
        #expect(outside.leaveOn == ["x"] && outside.forget == ["x"])
        let open = SwitchSession(revealed: ["x"])
        #expect(plan(recorded: true, session: open, now: .on).turnOff == ["x"])
        #expect(plan(revealing: "x", recorded: true, session: open, now: .off).forget == ["x"])
        #expect(plan([], recorded: true, session: open, now: .off).forget == ["x"])
    }

    // MARK: The menu bar process

    @Test func onlyTheMenuBarProcessOfThisUserIsEnded() {
        typealias Program = MenuBarAgentRestart.Program
        let path = MenuBarAgentRestart.path
        let right = Program(id: 500, path: path, user: 501)
        let others = [
            Program(id: 400, path: path, user: 502), Program(id: 1, path: path, user: 501),
            Program(id: -1, path: path, user: 501), Program(id: 0, path: path, user: 501),
            Program(id: 401, path: "/tmp" + path, user: 501), Program(id: 402, path: path + "2", user: 501),
            Program(id: 403, path: "/Applications/MenuBarAgent.app/Contents/MacOS/MenuBarAgent", user: 501),
        ]
        #expect(MenuBarAgentRestart.target(in: others + [right], user: 501) == 500)
        #expect(MenuBarAgentRestart.target(in: others, user: 501) == nil)
        #expect(MenuBarAgentRestart.target(in: [right, Program(id: 501, path: path, user: 501)], user: 501) == nil)
    }

    // MARK: The files

    @Test func placesOfTheFiles() {
        let folder = MacFile.switches.folder(home: "/h")
        #expect(folder.path == "/h/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
        #expect(MacFile.switches.url(home: "/h").path == folder.path + "/group.com.apple.controlcenter.plist")
        #expect(MacFile.order.url(home: "/h").path
            == "/h/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist")
    }

    @Test func durableFileIsPrivateAndIgnoresLinks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("IceTests.durable.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("f"), victim = folder.appendingPathComponent("victim")
        try Data("mine".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: url.appendingPathExtension("new"), withDestinationURL: victim)
        try DurableFile.write(Data("new".utf8), to: url)
        #expect(try Data(contentsOf: url) == Data("new".utf8))
        #expect(try Data(contentsOf: victim) == Data("mine".utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func onlyTheExpectedFolderIsAccepted() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("IceTests.home.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = MacFileStore(home: home.path, bookmarks: home, application: { home.path + "/" + $0 })
        let folder = store.folder(.switches)
        #expect(!store.accepts(folder, as: .switches))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(!store.accepts(folder, as: .switches))
        try Data().write(to: store.url(.switches))
        #expect(store.accepts(folder, as: .switches))
        #expect(!store.accepts(store.url(.switches), as: .switches))
        #expect(!store.accepts(folder.deletingLastPathComponent(), as: .switches))
        #expect(!store.accepts(folder, as: .order))
        // A link in the file's place, then one in the folder's place.
        let moved = home.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: store.url(.switches), to: moved)
        try FileManager.default.createSymbolicLink(at: store.url(.switches), withDestinationURL: moved)
        #expect(!store.accepts(folder, as: .switches))
        try FileManager.default.removeItem(at: store.url(.switches))
        try FileManager.default.moveItem(at: moved, to: store.url(.switches))
        let real = home.appendingPathComponent("real")
        try FileManager.default.moveItem(at: folder, to: real)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: real)
        #expect(!store.accepts(folder, as: .switches))
    }

    @Test func everyBuildUsesOneLock() {
        let support = URL(fileURLWithPath: "/s", isDirectory: true)
        #expect(SwitchLock.url(for: support.appendingPathComponent("com.dragonapp.ice.debug")).path
            == SwitchLock.url(for: support.appendingPathComponent("com.dragonapp.ice")).path)
    }
}
