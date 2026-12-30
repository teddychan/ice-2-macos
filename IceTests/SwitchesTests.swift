//
//  SwitchesTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// Hiding with the switches of a made-up Mac: rules M3, M4, K1 to K9, F2 and the lock.
@MainActor struct SwitchesTests {
    private let wifi = "system:6"

    // MARK: Hiding and handing back

    @Test func hidesInOneWriteAndHandsBack() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: ["bundle:a"])
        #expect(mac.listWrites == 0)
        ice.apply(hidden: ["bundle:a", "bundle:b", wifi], revealing: nil)
        #expect(mac.isOn("bundle:a") == false && mac.isOn("bundle:b") == false && mac.isOn("bundle:c") == true)
        #expect(mac.isOn(wifi) == false)
        #expect(mac.listWrites == 1 && mac.settingWrites == 1)
        #expect(mac.recorded == ["bundle:a", "bundle:b", wifi])

        ice.apply(hidden: ["bundle:a", "bundle:b", wifi], revealing: nil)
        #expect(mac.listWrites == 1 && mac.settingWrites == 1)
        // Another profile: one write for all of it.
        ice.apply(hidden: ["bundle:b", "bundle:c"], revealing: nil)
        #expect(mac.listWrites == 2)
        #expect(mac.isOn("bundle:a") == true && mac.isOn("bundle:b") == false && mac.isOn("bundle:c") == false)

        #expect(ice.handBackAll().isEmpty)
        #expect(mac.offBy.isEmpty && mac.recorded.isEmpty && mac.wrongWrites == 0)
        #expect(FileManager.default.fileExists(atPath: mac.recordURL.path))
    }

    @Test(arguments: [2, 18, nil] as [Int?]) func macItemsGetTheirExactValueBack(old: Int?) throws {
        let mac = SwitchMac()
        let setting = try #require(MacItemSwitch.byItemID[wifi]).setting
        mac.settings[setting] = old
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: [wifi], revealing: nil)
        #expect(mac.settings[setting] as? Int == 8)
        ice.handBackAll()
        #expect(mac.settings[setting] as? Int == old)
    }

    @Test func unknownValueOfMacItemIsLeftAlone() throws {
        let mac = SwitchMac()
        let setting = try #require(MacItemSwitch.byItemID[wifi]).setting
        mac.settings[setting] = 24
        let ice = mac.launch(hiddenAnywhere: [wifi])
        ice.apply(hidden: [wifi], revealing: nil)
        #expect(mac.settings[setting] as? Int == 24)
        #expect(ice.notes[wifi] == .cannotHide)
        #expect(mac.recorded.isEmpty)
    }

    /// Read on a MacBook on 25 December: `Battery` and `KeyboardBrightness`, 2 while shown. A user of
    /// 3.3.2 may have them hidden already.
    @Test(arguments: [("system:0", "Battery"), ("system:4", "KeyboardBrightness")])
    func batteryAndKeyboardBrightnessAreHiddenAndComeBack(id: String, key: String) {
        let mac = SwitchMac()
        let setting = MacSetting(domain: "com.apple.controlcenter", key: key, thisMacOnly: true)
        let others = ["BatteryShowPercentage", "BatteryShowEnergyMode"]
            .map { MacSetting(domain: "com.apple.controlcenter", key: $0, thisMacOnly: true) }
        mac.settings[setting] = 2
        for other in others { mac.settings[other] = 1 }
        let ice = mac.launch(hiddenAnywhere: [id])
        ice.apply(hidden: [id], revealing: nil)
        #expect(mac.settings[setting] as? Int == 8 && mac.settingWrites == 1)
        #expect(ice.notes[id] == nil)
        ice.handBackAll()
        #expect(mac.settings[setting] as? Int == 2)
        for other in others { #expect(mac.settings[other] as? Int == 1) }
    }

    @Test(arguments: [2, 18, nil] as [Int?]) func userSwitcherIsHiddenAndComesBack(old: Int?) {
        let mac = SwitchMac()
        let setting = MacSetting(domain: "com.apple.controlcenter", key: "UserSwitcher", thisMacOnly: true)
        mac.settings[setting] = old
        let ice = mac.launch(hiddenAnywhere: ["system:9"])
        ice.apply(hidden: ["system:9"], revealing: nil)
        #expect(mac.settings[setting] as? Int == 8 && mac.settingWrites == 1)
        #expect(ice.notes["system:9"] == nil)
        ice.handBackAll()
        #expect(mac.settings[setting] as? Int == old)
    }

    /// Their icons don't follow a setting on macOS 27.3.1, so nothing is written, not even to an
    /// entry macOS may add for them.
    @Test func macItemsWithoutWorkingSwitchAreLeftAlone() {
        let mac = SwitchMac(apps: ["com.apple.weather.menu"])
        let ids: Set<String> = [
            "bundle:com.apple.weather.menu", "bundle:com.apple.TextInputMenuAgent", "bundle:com.apple.campo",
            "bundle:com.apple.Spotlight",
        ]
        let ice = mac.launch(hiddenAnywhere: ids)
        ice.apply(hidden: ids, revealing: nil)
        ice.check(onScreen: ids)
        for id in ids { #expect(ice.notes[id] == .cannotHide) }
        #expect(mac.settingWrites == 0 && mac.listWrites == 0 && mac.recorded.isEmpty && !ice.menuBarIsStuck)
    }

    @Test func itemsTheUserTurnedOffStayTheirs() {
        let mac = SwitchMac()
        mac.userTurns("bundle:a", on: false)
        mac.userTurns("bundle:b", on: false)
        let ice = mac.launch(hiddenAnywhere: ["bundle:a"])
        #expect(!ice.recordNeedsAnswer)
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.recorded.isEmpty)
        #expect(ice.notes["bundle:a"] == nil && ice.notes["bundle:b"] == .offInSystemSettings)
        ice.apply(hidden: ["bundle:a"], revealing: "bundle:a")
        ice.apply(hidden: [], revealing: nil)
        ice.handBackAll()
        #expect(mac.isOn("bundle:a") == false && mac.listWrites == 0)
        ice.apply(hidden: [], revealing: nil)
        ice.turnOn("bundle:b")
        #expect(mac.isOn("bundle:b") == true && ice.notes["bundle:b"] == nil)
        ice.setToShowByHand("bundle:a")
        #expect(mac.isOn("bundle:a") == true)
    }

    @Test func ownSwitchIsNeverTurnedOff() {
        let mac = SwitchMac(apps: ["own", "com.dragonapp.ice.debug"])
        mac.add("host", programs: ["own"])
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:own", "bundle:com.dragonapp.ice.debug", "bundle:host"], revealing: nil)
        #expect(mac.listWrites == 0)
    }

    @Test func iconsOfOneAppGoTogether() {
        let mac = SwitchMac(apps: [])
        mac.add("app", programs: ["helper"])
        let ice = mac.launch(hiddenAnywhere: [])
        #expect(ice.groups == ["bundle:helper": "bundle:app"])
        ice.apply(hidden: ["bundle:helper"], revealing: nil, shown: ["bundle:app"])
        #expect(mac.isOn("bundle:app") == true)
        ice.apply(hidden: ["bundle:helper"], revealing: nil)
        #expect(mac.isOn("bundle:app") == false)
        ice.setToShowByHand("bundle:helper")
        #expect(mac.isOn("bundle:app") == true)
    }

    @Test func openingFromTheIceBarKeepsTheRecord() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
        for id in ["bundle:a", wifi] {
            ice.apply(hidden: ["bundle:a", wifi], revealing: id)
            #expect(mac.isOn(id) == true && mac.recorded == ["bundle:a", wifi])
            ice.check(onScreen: [id])
            #expect(ice.notes[id] == nil)
            ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
            #expect(mac.isOn(id) == false && mac.recorded == ["bundle:a", wifi])
        }
        // Quitting with an item open.
        ice.apply(hidden: ["bundle:a", wifi], revealing: "bundle:a")
        #expect(ice.handBackAll().isEmpty)
        #expect(mac.offBy.isEmpty && mac.recorded.isEmpty)
    }

    // MARK: K6, K7, K8

    @Test func iconThatStaysIsReportedAfterTwoSeconds() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.check(onScreen: ["bundle:a", wifi])
        // Wi-Fi goes, so the menu bar does follow.
        ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
        ice.check(onScreen: ["bundle:a"])
        #expect(ice.notes["bundle:a"] == nil)
        mac.clock += 2
        #expect(!ice.check(onScreen: ["bundle:a"]))
        #expect(ice.notes["bundle:a"] == .showing && mac.listWrites == 1)
        ice.hideAgain("bundle:a")
        #expect(mac.isOn("bundle:a") == false && mac.listWrites == 3 && mac.recorded == ["bundle:a", wifi])
        mac.clock += 2
        ice.check(onScreen: [])
        #expect(ice.notes["bundle:a"] == nil)
    }

    @Test func menuBarThatFollowsNoSwitchIsReportedAndRefreshed() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        let all: Set<String> = ["bundle:a", "bundle:b", "bundle:c"]
        ice.check(onScreen: all)
        ice.apply(hidden: ["bundle:a", "bundle:b", "bundle:not.running"], revealing: nil)
        mac.clock += 1
        ice.check(onScreen: all)
        #expect(!ice.menuBarIsStuck)
        mac.clock += 1
        ice.check(onScreen: all)
        #expect(ice.menuBarIsStuck && ice.notes["bundle:a"] == nil && mac.restarts == 0)

        #expect(ice.refreshMenuBar())
        mac.clock += 29
        #expect(!ice.refreshMenuBar() && mac.restarts == 1)
        ice.check(onScreen: all)
        #expect(ice.menuBarIsStuck)
        mac.clock += 1
        #expect(ice.refreshMenuBar() && mac.restarts == 2)
        ice.check(onScreen: ["bundle:c"])
        #expect(!ice.menuBarIsStuck && mac.recorded == ["bundle:a", "bundle:b"])
    }

    @Test func oneIconThatStaysIsNoStuckMenuBar() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.check(onScreen: ["bundle:a", "bundle:b"])
        ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        for _ in 0..<3 {
            mac.clock += 2
            ice.check(onScreen: ["bundle:a"])
            #expect(!ice.menuBarIsStuck && ice.notes["bundle:a"] == .showing && ice.notes["bundle:b"] == nil)
        }
    }

    @Test func iconThatComesBackShowsThatTheMenuBarFollows() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        mac.clock += 2
        ice.check(onScreen: ["bundle:a"])
        #expect(ice.menuBarIsStuck)
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        ice.check(onScreen: ["bundle:a", "bundle:b"])
        #expect(!ice.menuBarIsStuck && ice.notes["bundle:a"] == .showing)
    }

    @Test func switchTurnedOnFromOutsideStaysOnUntilTheNextLaunch() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
        mac.userTurns("bundle:a", on: true)
        mac.userTurns(wifi, on: true)
        #expect(!ice.check(onScreen: ["bundle:a"]))
        ice.apply(hidden: ["bundle:a", wifi, "bundle:b"], revealing: nil)
        #expect(mac.isOn("bundle:a") == true && mac.isOn(wifi) == true && mac.recorded == ["bundle:b"])
        #expect(ice.notes["bundle:a"] == .showing && ice.notes[wifi] == .showing)
        ice.hideAgain(wifi)
        #expect(mac.isOn(wifi) == false)
        // Off again by the user: now it is theirs.
        mac.userTurns("bundle:a", on: false)
        ice.handBackAll()
        #expect(mac.isOn("bundle:a") == false)

        mac.userTurns("bundle:a", on: true)
        mac.launch(hiddenAnywhere: ["bundle:a"]).apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.isOn("bundle:a") == false)
    }

    @Test func newEntryGetsItsChoice() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:new"], revealing: nil)
        #expect(ice.notes["bundle:new"] == .noSwitch)
        mac.add("new")
        #expect(ice.check(onScreen: ["bundle:new"]))
        #expect(mac.isOn("bundle:new") == true)
        ice.apply(hidden: ["bundle:new"], revealing: nil)
        #expect(mac.isOn("bundle:new") == false)
        #expect(!ice.check(onScreen: []))
    }

    @Test func goesOnFromTheRecordAfterCrash() {
        let mac = SwitchMac()
        mac.launch(hiddenAnywhere: []).apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        mac.userTurns("bundle:b", on: true)
        mac.remove("c")
        let ice = mac.launch(hiddenAnywhere: ["bundle:a", "bundle:b"])
        #expect(!ice.recordNeedsAnswer)
        ice.apply(hidden: ["bundle:b"], revealing: nil)
        #expect(mac.isOn("bundle:a") == true && mac.isOn("bundle:b") == false && mac.recorded == ["bundle:b"])
        mac.remove("b")
        #expect(ice.handBackAll().isEmpty && mac.recorded.isEmpty)
    }

    // MARK: K9

    @Test func damagedRecordAsksAlsoAfterRestart() throws {
        let mac = SwitchMac()
        mac.launch(hiddenAnywhere: []).apply(hidden: ["bundle:a", wifi], revealing: nil)
        try mac.damageRecord()
        let writes = mac.listWrites
        for _ in 0..<2 {
            let ice = mac.launch(hiddenAnywhere: ["bundle:a", wifi, "bundle:c"])
            ice.apply(hidden: ["bundle:a", wifi, "bundle:c"], revealing: nil)
            #expect(ice.recordNeedsAnswer && mac.record?.isUnanswered == true)
            #expect(mac.listWrites == writes && mac.isOn("bundle:c") == true)
            #expect(try Data(contentsOf: mac.unreadableURL) == Data("damaged".utf8))
            #expect(ice.handBackAll() == ["bundle:a", wifi])
        }
        let ice = mac.launch(hiddenAnywhere: ["bundle:a", wifi])
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        ice.turnOnUnknown()
        #expect(!ice.recordNeedsAnswer && mac.record?.isUnanswered == false)
        #expect(mac.isOn(wifi) == true && mac.isOn("bundle:a") == false && mac.recorded == ["bundle:a"])
        #expect(ice.handBackAll().isEmpty && mac.offBy.isEmpty)
    }

    @Test func lostRecordAsksOnlyWhenThereWasOne() throws {
        let mac = SwitchMac()
        mac.userTurns("bundle:a", on: false)
        #expect(!mac.launch(hiddenAnywhere: ["bundle:a"]).recordNeedsAnswer)
        #expect(mac.defaults.bool(forKey: SwitchRecordFile.noteKey))
        try FileManager.default.removeItem(at: mac.recordURL)
        #expect(!mac.launch(hiddenAnywhere: ["bundle:b"]).recordNeedsAnswer)
        try FileManager.default.removeItem(at: mac.recordURL)
        let ice = mac.launch(hiddenAnywhere: ["bundle:a"])
        #expect(ice.recordNeedsAnswer)
        ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        #expect(mac.listWrites == 0)
        // Gone as soon as none of them is off any more.
        mac.userTurns("bundle:a", on: true)
        #expect(ice.check(onScreen: []))
        #expect(!ice.recordNeedsAnswer && mac.record?.isUnanswered == false)
    }

    @Test func appsAreCheckedOnceAccessIsThere() throws {
        let mac = SwitchMac()
        mac.launch(hiddenAnywhere: []).apply(hidden: ["bundle:a"], revealing: nil)
        try mac.damageRecord()
        mac.hasBookmark = false
        #expect(!mac.launch(hiddenAnywhere: ["bundle:a"]).recordNeedsAnswer)
        let ice = mac.launch(hiddenAnywhere: ["bundle:a"])
        #expect(!ice.recordNeedsAnswer && ice.access == .notChosen && mac.record?.isUnanswered == true)
        #expect(ice.choose(mac.store.folder(.switches)))
        #expect(ice.recordNeedsAnswer && ice.access == .allowed)
    }

    // MARK: Files that fail

    @Test func refusedRecordMeansNoSwitchIsTurned() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        mac.stepsLeft = 0
        ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
        #expect(mac.isOn("bundle:a") == true && mac.isOn(wifi) == true)
        #expect(ice.notes["bundle:a"] == .showing)
    }

    @Test(arguments: [SwitchMac.Refusal.ignored, .givesOwnValueBack]) func refusedWriteCountsAsNotTurned(_ refusal: SwitchMac.Refusal) {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        mac.refusal = refusal
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.isOn("bundle:a") == true && ice.notes["bundle:a"] == .showing)
        #expect(!ice.check(onScreen: ["bundle:a"]))
        #expect(mac.recorded.isEmpty && ice.notes["bundle:a"] == .showing)
        #expect(ice.handBackAll().isEmpty)
    }

    /// The first start of a new build (27.3.1): for some seconds the file can't be confirmed.
    @Test func listThatCantBeConfirmedYetIsWrittenAtALaterLook() {
        let mac = SwitchMac()
        mac.isFileReadable = false
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.listWrites == 0 && mac.recorded.isEmpty && ice.notes["bundle:a"] == .showing)
        #expect(ice.check(onScreen: ["bundle:a"]))
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.listWrites == 0)
        mac.isFileReadable = true
        #expect(ice.check(onScreen: ["bundle:a"]))
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(mac.isOn("bundle:a") == false && mac.recorded == ["bundle:a"] && ice.notes["bundle:a"] == nil)
        #expect(mac.listWrites == 1 && !ice.check(onScreen: []))
    }

    @Test func listThatIsNeverConfirmedIsAskedForOnlySoOften() {
        let mac = SwitchMac()
        mac.isFileReadable = false
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        var asked = 0
        for _ in 0..<20 where ice.check(onScreen: ["bundle:a"]) {
            asked += 1
            ice.apply(hidden: ["bundle:a"], revealing: nil)
        }
        #expect(asked == MenuBarSwitches.maxListTries && mac.listWrites == 0)
    }

    @Test func quittingWithRefusedWritesKeepsTheRecord() {
        for refusal in [SwitchMac.Refusal.ignored, .givesOwnValueBack] {
            let mac = SwitchMac()
            let ice = mac.launch(hiddenAnywhere: [])
            ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
            mac.refusal = refusal
            #expect(ice.handBackAll() == ["bundle:a", "bundle:b"])
            #expect(mac.recorded == ["bundle:a", "bundle:b"])
            mac.refusal = .none
            #expect(mac.launch(hiddenAnywhere: []).handBackAll().isEmpty)
            #expect(mac.offBy.isEmpty)
        }
    }

    @Test func lostAccessKeepsTheRecord() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
        mac.isReadable = false
        #expect(ice.handBackAll() == ["bundle:a"])
        #expect(ice.access == .lost && mac.isOn(wifi) == true && mac.recorded == ["bundle:a"])
        mac.isReadable = true
        #expect(ice.handBackAll().isEmpty && mac.offBy.isEmpty)
    }

    @Test func unknownContentsWriteNothing() {
        for value: Any in ["text", 5, Data("x".utf8), packedPlist([switchKey("a")]), Data(count: PlistValue.maximumBytes + 1)] {
            let mac = SwitchMac()
            mac.otherValue = value
            let ice = mac.launch(hiddenAnywhere: [])
            ice.apply(hidden: ["bundle:a", wifi], revealing: nil)
            #expect(ice.access == .unknownContents && mac.listWrites == 0)
            #expect(mac.isOn(wifi) == false)
        }
    }

    @Test func writeThatChangedSomethingElseIsTheLast() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        mac.duringWrite = { mac.changeAnotherField(of: "c") }
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        // Something else changed with the write, so nothing is written until the next launch.
        #expect(mac.isOn("bundle:a") == false)
        ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        #expect(mac.isOn("bundle:b") == true && ice.notes["bundle:b"] == .showing && ice.access == .unknownContents)
        #expect(ice.handBackAll() == ["bundle:a"] && mac.recorded == ["bundle:a"])
        let next = mac.launch(hiddenAnywhere: [])
        #expect(next.access == .allowed && next.handBackAll().isEmpty)
        #expect(mac.offBy.isEmpty)
    }

    @Test func entriesThatComeAndGoDuringWriteAreNoDamage() {
        let mac = SwitchMac()
        let ice = mac.launch(hiddenAnywhere: [])
        mac.duringWrite = { mac.add("late") }
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        mac.duringWrite = { mac.remove("c") }
        ice.apply(hidden: ["bundle:a", "bundle:b"], revealing: nil)
        #expect(ice.access == .allowed && mac.isOn("bundle:a") == false && mac.isOn("bundle:b") == false)
        // Also the very entry that was turned.
        mac.duringWrite = { mac.remove("a") }
        ice.apply(hidden: ["bundle:b"], revealing: nil)
        #expect(ice.access == .allowed && ice.handBackAll().isEmpty && mac.offBy.isEmpty && mac.recorded.isEmpty)
    }

    /// Something in the way of the lock file: nothing is turned, but what an earlier copy left off
    /// isn't reported as back.
    @Test func withoutLockFileTheRecordStillCounts() throws {
        let mac = SwitchMac()
        mac.launch(hiddenAnywhere: []).apply(hidden: ["bundle:a", wifi], revealing: nil)
        mac.ice.stop()
        let lock = SwitchLock.url(for: mac.folder)
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        let writes = mac.listWrites
        var ice = mac.launch(hiddenAnywhere: ["bundle:a", wifi])
        ice.apply(hidden: [], revealing: nil)
        #expect(!ice.otherCopyRunning && ice.handBackAll() == ["bundle:a", wifi] && mac.listWrites == writes)
        try mac.damageRecord()
        #expect(ice.handBackAll() == ["bundle:a", wifi])
        #expect(try Data(contentsOf: mac.recordURL) == Data("damaged".utf8))

        try FileManager.default.removeItem(at: lock)
        ice = mac.launch(hiddenAnywhere: ["bundle:a", wifi])
        ice.turnOnUnknown()
        #expect(ice.handBackAll().isEmpty && mac.offBy.isEmpty)
    }

    // MARK: Access and copies

    @Test func wrongFolderIsNotRemembered() {
        let mac = SwitchMac()
        mac.hasBookmark = false
        let ice = mac.launch(hiddenAnywhere: [])
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        #expect(!ice.choose(URL(fileURLWithPath: "/tmp")) && !ice.choose(mac.store.url(.switches)))
        mac.isFolderExpected = false
        #expect(!ice.choose(mac.store.folder(.switches)))
        #expect(!mac.hasBookmark && ice.access == .notChosen && mac.listWrites == 0)
        mac.isFolderExpected = true
        #expect(ice.useWithoutPicking())
        #expect(mac.isOn("bundle:a") == false)
    }

    @Test func secondCopyWaits() {
        let mac = SwitchMac()
        let first = mac.launch(hiddenAnywhere: [])
        first.apply(hidden: ["bundle:a"], revealing: nil)
        let second = MenuBarSwitches(store: mac.store, folder: mac.folder, ownBundles: [], defaults: mac.defaults)
        second.start(hiddenInAnyProfile: ["bundle:b"])
        second.apply(hidden: ["bundle:b"], revealing: nil)
        #expect(second.otherCopyRunning && !first.otherCopyRunning)
        #expect(mac.isOn("bundle:b") == true && second.handBackAll() == ["bundle:a"] && mac.isOn("bundle:a") == false)
        first.handBackAll()
        first.stop()
        #expect(second.check(onScreen: []))
        second.apply(hidden: ["bundle:b"], revealing: nil)
        #expect(!second.otherCopyRunning && mac.isOn("bundle:b") == false && mac.recorded == ["bundle:b"])
    }

    @Test func nothingHappensBeforeStart() {
        let mac = SwitchMac()
        let ice = MenuBarSwitches(store: mac.store, folder: mac.folder, ownBundles: [], defaults: mac.defaults)
        ice.apply(hidden: ["bundle:a"], revealing: nil)
        ice.setToShowByHand("bundle:a")
        #expect(mac.listWrites == 0 && !FileManager.default.fileExists(atPath: mac.folder.path))
    }
}
