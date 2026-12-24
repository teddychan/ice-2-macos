//
//  ProfileUpgradeTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// Ice 2 with profiles after another version, and around a backup: what an upgrade from 3.3.2
/// gives, what 3.3.2 saving between two runs changes, and what a restore does.
@MainActor
final class ProfileUpgradeTests {
    private let normal = Profile.normalID
    private let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
    private let sound = MenuBarItem(id: "system:5", name: "Sound")!
    private let studioID = "bundle:com.example.studio"
    private let studioHelperIDs = ["bundle:com.example.studio.agent", "bundle:com.example.studio.launcher"]

    private let defaults: UserDefaults
    private let suite: String
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ProfileUpgrade")
    }

    deinit {
        ScratchDefaults.destroy(suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func put(_ stored: String) {
        defaults.set(Data(stored.utf8), forKey: "settings.v1")
    }

    private func launch() -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        return model
    }

    /// Everything in the settings suite.
    private var stored: NSDictionary {
        NSDictionary(dictionary: defaults.persistentDomain(forName: suite) ?? [:])
    }

    private func set(_ profile: Profile.ID, in model: SettingsModel) -> ProfileSet? {
        model.book.profile(profile)?.set
    }

    // MARK: Upgrade from 3.3.2

    @Test(arguments: Settings332Fixture.all)
    func anUpgradeMakesTodaysChoicesNormalAndChangesNothing(_ stored: String) {
        put(stored)
        let old = IceSettings332.store(suiteName: suite).load()

        let model = launch()

        #expect(model.book.profiles.map(\.id) == [normal])
        #expect(model.book.choice == .profile(normal))
        #expect(!model.book.hasChosenByHand)
        #expect(set(normal, in: model) == ProfileSet(hidden: old.hidden, invisible: old.invisible, order: old.order))
        // The live set, and every other setting.
        #expect(model.settings.hidden == old.hidden)
        #expect(model.settings.invisible == old.invisible)
        #expect(model.settings.order == old.order)
        #expect(Set(model.settings.addedApps.keys) == Set(old.addedApps.keys))
        #expect(model.settings.names == old.names)
        #expect(model.settings.appsMacOSHides == old.appsMacOSHides)
        #expect(model.settings.language == old.language)
        #expect(model.settings.launchAtLogin == old.launchAtLogin)
        #expect(model.settings.showInMenuBar == old.showInMenuBar)
        #expect(model.settings.hideNewItems == old.hideNewItems)
        #expect(model.settings.pausesHidingForAppsMacOSHides == old.pausesHidingForAppsMacOSHides)
        #expect(!model.hasPendingShown)
        // 3.3.2 still finds the same settings.
        #expect(IceSettings332.store(suiteName: suite).load() == old)
        // And so does the next launch, with nothing more to write.
        let book = model.book
        #expect(launch().book == book)
    }

    @Test func anUpgradeAsksTheMenuBarToHideWhatItHid() throws {
        put(Settings332Fixture.addedApps)
        let bundles = ["com.example.studio.agent", "com.example.vault", "com.example.clock", "com.example.notes"]

        let model = launch()

        let mac = FakeMac()
        mac.noteSuite = suite
        mac.allowSwitches(bundles)
        let controller = mac.controller(model: model, client: FakeMenuBarAgent().client())
        controller.start()
        defer { controller.quit() }
        #expect(bundles.filter { mac.isOn($0) == true } == ["com.example.clock", "com.example.notes"])
        #expect(mac.writes == ["apps"], "and no item of macOS's own")
    }

    /// An older build may have hidden an added app without its helpers.
    @Test func anUpgradeBringsAnAddedAppsHelpersInLine() {
        put(#"""
        {"hidden":["bundle:com.example.studio"],"order":["bundle:com.example.studio"],"addedApps":{"com.example.studio":{"path":"/nowhere/Studio.app","helpers":["com.example.studio.agent"]}}}
        """#)

        #expect(launch().settings.hidden == [studioID, "bundle:com.example.studio.agent"])
        #expect(launch().book.profile(normal)?.set.hidden == [studioID, "bundle:com.example.studio.agent"])
    }

    // MARK: 3.3.2 saves between two runs

    /// Upgrades the fixture with added apps (Studio hidden, Vault invisible, Clock shown), adds
    /// Work and turns it on. Work is a copy in which Sound is hidden too.
    private func upgradedWithWorkOn(newItemsHidden: Bool = false) throws -> SettingsModel {
        put(Settings332Fixture.addedApps)
        let model = launch()
        model.hideNewItems = newItemsHidden
        var draft = ProfileDraft(newIn: model.book, rows: model.listedItems)
        draft.name = "Work"
        let work = try #require(model.save(draft))
        model.choose(work)
        model.setVisibility(.hide, for: sound, in: work)
        return model
    }

    /// Ice 2 3.3.2 loads the settings, someone changes them, and it saves.
    private func save332(_ change: (inout IceSettings332) -> Void) {
        let store = IceSettings332.store(suiteName: suite)
        var settings = store.load()
        change(&settings)
        store.save(settings)
    }

    @Test func whatVersion332SavedGoesIntoTheProfileThatWasOn() throws {
        let before = try upgradedWithWorkOn()
        let work = before.book.active
        let normalSet = set(normal, in: before)
        save332 {
            $0.hidden.insert("bundle:com.example.notes")
            $0.hidden.remove("system:5")
            $0.language = "fr"
        }

        let model = launch()

        #expect(model.book.active == work)
        #expect(model.settings.isHidden("bundle:com.example.notes"))
        #expect(!model.settings.isHidden("system:5"))
        #expect(model.settings.language == "fr")
        #expect(set(work, in: model) == ProfileSet(liveSet: model.settings))
        #expect(set(normal, in: model) == normalSet)
        #expect(launch().book == model.book, "it was stored")
    }

    @Test func whatVersion332SavedIsDroppedWhenTheLastExportDidNotFinish() throws {
        let before = try upgradedWithWorkOn()
        let book = before.book
        // The app ended before the last write, the mark.
        defaults.set(book.revision - 1, forKey: "profiles.v1.exported")
        save332 {
            $0.hidden = ["bundle:com.example.notes"]
            $0.addedApps = [:]
            $0.language = "fr"
        }

        let model = launch()

        #expect(model.book == book)
        #expect(ProfileSet(liveSet: model.settings) == set(book.active, in: before))
        #expect(model.settings.addedApps == book.addedApps)
        #expect(model.settings.language == "fr", "its other settings stay")
        let next = launch()
        #expect(next.book == model.book)
        #expect(next.settings == model.settings)
    }

    @Test func anAppVersion332AddedHasItsHelpersInLineInEveryProfile() throws {
        let before = try upgradedWithWorkOn(newItemsHidden: true)
        save332 {
            $0.addedApps["com.example.radio"] = AddedApp332(path: "/Applications/Radio.app", helpers: ["com.example.radio.agent"])
            $0.order.append("bundle:com.example.radio")
            // Shown in the profile that is on.
        }

        let model = launch()

        #expect(set(before.book.active, in: model)?.visibility(of: "bundle:com.example.radio") == .show)
        #expect(set(before.book.active, in: model)?.visibility(of: "bundle:com.example.radio.agent") == .show)
        // New to Normal, so it took the default there, and its helper with it.
        #expect(set(normal, in: model)?.visibility(of: "bundle:com.example.radio") == .hide)
        #expect(set(normal, in: model)?.visibility(of: "bundle:com.example.radio.agent") == .hide)
        #expect(launch().book == model.book)
    }

    @Test func anAppVersion332RemovedIsShownInEveryProfile() throws {
        let before = try upgradedWithWorkOn()
        let ids = [studioID] + studioHelperIDs
        #expect(ids.allSatisfy { set(normal, in: before)?.visibility(of: $0) == .hide })
        save332 {
            $0.addedApps["com.example.studio"] = nil
            $0.hidden.subtract(ids)
        }

        let model = launch()

        #expect(model.book.addedApps.keys.sorted() == ["com.example.clock", "com.example.vault"])
        for profile in model.book.profiles {
            #expect(ids.allSatisfy { profile.set.visibility(of: $0) == .show })
            #expect(profile.set.visibility(of: "bundle:com.example.vault") == .invisible)
        }
        #expect(launch().book == model.book)
    }

    /// An added app's helper has no place. Once 3.3.2 removed the app, the helper is a row of its own,
    /// here because it is off in System Settings.
    @Test(arguments: [true, false])
    func aHelperOfAnAppVersion332RemovedHasAPlaceInEveryProfile(inTheProfileThatIsOn isOn: Bool) throws {
        let before = try upgradedWithWorkOn()
        let helper = try #require(MenuBarItem(id: "bundle:com.example.studio.agent", name: ""))
        #expect(before.book.addedApps["com.example.studio"] != nil)
        save332 {
            $0.addedApps["com.example.studio"] = nil
            $0.hidden.subtract([studioID] + studioHelperIDs)
        }

        let model = launch()
        model.currentNotes = { [helper.id: .offInSystemSettings] }

        let profile = isOn ? model.book.active : normal
        #expect(model.book.active != normal)
        func rows() -> [String] { model.listedItems(in: profile).map(\.id) }
        func hiddenWithoutRow() -> Set<String>? {
            // An added app's helpers follow its row.
            set(profile, in: model)?.hidden
                .subtracting(rows())
                .subtracting(model.settings.helperOwners.keys.map { "bundle:\($0)" })
        }
        let order = try #require(set(profile, in: model)?.order)
        let app = try #require(order.firstIndex(of: studioID))
        #expect(order.dropFirst(app + 1).first == helper.id, "right after its app")
        #expect(set(profile, in: model)?.visibility(of: helper.id) == .show)
        #expect(hiddenWithoutRow() == [])

        let listed = rows()
        #expect(listed.contains(helper.id))
        let last = try #require(listed.last)
        model.move(ProfileMove(profile: profile, item: last, place: .before(listed[0])))
        #expect(rows() == [last] + listed.dropLast())

        model.setVisibility(.hide, for: helper, in: profile)
        model.currentNotes = { [:] }
        #expect(hiddenWithoutRow() == [], "nothing could show it again")
        #expect(launch().book == model.book)
    }

    /// The helper is hidden when 3.4.0 opens again.
    @Test func aHelperHiddenIn332AfterItsAppWasRemovedKeepsARow() throws {
        let before = try upgradedWithWorkOn()
        let work = before.book.active
        let helperID = "bundle:com.example.studio.agent"
        save332 {
            $0.addedApps["com.example.studio"] = nil
            $0.hidden.subtract([studioID] + studioHelperIDs)
            $0.hidden.insert(helperID)
        }

        let model = launch()

        #expect(set(work, in: model)?.visibility(of: helperID) == .hide)
        #expect(set(normal, in: model)?.visibility(of: helperID) == .show)
        for profile in [work, normal] {
            let order = try #require(set(profile, in: model)?.order)
            let app = try #require(order.firstIndex(of: studioID))
            #expect(order[(app + 1)...].prefix(2) == ["bundle:com.example.studio.agent", "bundle:com.example.studio.launcher"])
            #expect(model.rowProblems(in: profile) == [])
        }
        model.update(discovered: [sound])
        #expect([work, normal].flatMap(model.rowProblems) == [])
        #expect([work, normal].flatMap(launch().rowProblems) == [])
    }

    /// Before the update, 3.3.2 learned Radio's helper as an item of its own, then Radio was added,
    /// which took the helper's place, and removed. If the helper was then hidden, it needs a row. If
    /// it was only learned, nothing about it is to be shown any more.
    @Test(arguments: [true, false], [true, false])
    func aHelper332LeftWithoutAPlaceHasOneAfterTheFirstRead(
        inTheProfileThatIsOn isOn: Bool, isHiddenAndForgotten: Bool
    ) throws {
        let helperID = "bundle:com.example.radio.agent"
        var old = IceSettings332()
        old.order = ["bundle:com.example.radio", sound.id, bluetooth.id]
        old.hidden = isHiddenAndForgotten ? [bluetooth.id, helperID] : [bluetooth.id]
        old.appsMacOSHides = isHiddenAndForgotten ? [:] : ["com.example.radio.agent": "1"]
        IceSettings332.store(suiteName: suite).save(old)
        let model = launch()
        var draft = model.newProfileDraft()
        draft.name = "Work"
        let work = try #require(model.save(draft))
        let profile = isOn ? normal : work
        #expect(model.book.active == normal)

        model.update(discovered: [sound])

        #expect(model.listedItems(in: profile).map(\.id).contains(helperID) == isHiddenAndForgotten)
        #expect(set(profile, in: model)?.visibility(of: helperID) == (isHiddenAndForgotten ? .hide : .show))
        #expect(model.rowProblems(in: profile) == [])
        #expect(launch().rowProblems(in: profile) == [])
    }

    /// The same between two runs of 3.4.0, which had the helper as an item of its own.
    @Test func aHelperThatLostItsPlaceIn332HasOneAfterTheFirstRead() throws {
        let before = try upgradedWithWorkOn()
        let work = before.book.active
        let helper = try #require(MenuBarItem(id: "bundle:com.example.radio.agent", name: "Radio"))
        before.update(discovered: [sound, helper])
        save332 {
            $0.order = $0.order.map { $0 == helper.id ? "bundle:com.example.radio" : $0 }
        }

        let model = launch()
        model.currentNotes = { [helper.id: .offInSystemSettings] }
        model.currentRunningApps = {
            [RunningApp(bundle: "com.example.radio.agent", path: "/nowhere/Radio.app", name: "Radio", hasDockIcon: false)]
        }
        model.update(discovered: [sound])

        #expect(set(work, in: model)?.order.last == helper.id)
        #expect([work, normal].flatMap(model.rowProblems) == [])
    }

    /// 3.2.0 and older have no field for the added apps, so their save says nothing about them.
    @Test func aSaveWithoutAddedAppsRemovesNone() throws {
        let before = try upgradedWithWorkOn()
        let set = try #require(self.set(before.book.active, in: before))
        let object: [String: Any] = ["hidden": Array(set.hidden), "order": set.order]
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: "settings.v1")

        let model = launch()

        #expect(model.book.addedApps == before.book.addedApps)
        for profile in model.book.profiles {
            #expect(([studioID] + studioHelperIDs).allSatisfy { profile.set.visibility(of: $0) == .hide })
        }
    }

    // MARK: Restore

    private func operations(_ model: SettingsModel) -> BackupOperations {
        SettingsPanes.backupOperations(model: model, suiteName: suite)
    }

    private func backUp() throws -> URL {
        try DragonBackup.writeBackup(
            suiteName: suite, appName: "IceTests", to: folder, appVersion: "3.4.0", date: Date(timeIntervalSince1970: 60)
        )
    }

    /// A read, a choice, a switch and a language change.
    private func changeEverything(in model: SettingsModel) {
        model.update(discovered: [MenuBarItem(id: "bundle:com.example.found", name: "Found")!])
        model.setVisibility(.hide, for: bluetooth, in: normal)
        model.choose(normal)
        model.languageChanged(to: .ru)
    }

    @Test func aNewBackupRestoresTheProfiles() async throws {
        let model = try upgradedWithWorkOn()
        let book = model.book
        let backup = try backUp()
        model.deleteProfile(book.active)
        model.setVisibility(.show, for: MenuBarItem(id: studioID, name: "")!, in: normal)

        try await operations(model).restore(backup, folder)

        let restored = launch()
        #expect(restored.book == book)
        #expect(restored.settings.isHidden(sound.id))
        #expect(restored.settings.isHidden(studioID))
    }

    @Test func aBackupMadeBy332RestoresToNormalWithNoProfiles() async throws {
        put(Settings332Fixture.hiddenAndInvisible)
        let old = IceSettings332.store(suiteName: suite).load()
        let backup = try backUp()
        defaults.removePersistentDomain(forName: suite)
        let model = try upgradedWithWorkOn()

        try await operations(model).restore(backup, folder)

        let restored = launch()
        #expect(restored.book.profiles.map(\.id) == [normal])
        #expect(restored.book.active == normal)
        #expect(set(normal, in: restored) == ProfileSet(hidden: old.hidden, invisible: old.invisible, order: old.order))
        #expect(restored.book.addedApps.isEmpty)
    }

    /// The new copy of the app opens before this one quits, so nothing of this one may land on
    /// what was restored.
    @Test func afterARestoreStartsNothingIsWritten() async throws {
        let model = try upgradedWithWorkOn()
        let backup = try backUp()
        model.setVisibility(.hide, for: bluetooth, in: model.book.active)
        let before = stored
        var during: NSDictionary?

        try await model.restoreSettings { [suite] in
            changeEverything(in: model)
            during = stored
            try DragonBackup.restore(from: backup, suiteName: suite)
        }
        let restored = stored
        changeEverything(in: model)
        model.showInMenuBar = false

        #expect(during == before)
        #expect(restored != before)
        #expect(stored == restored)
    }

    @Test func aStopDuringARestoreKeepsEverythingAsItWas() async throws {
        let model = try upgradedWithWorkOn()
        let book = model.book
        var next: SettingsModel?

        try await model.restoreSettings {
            changeEverything(in: model)
            // The app ends here, before the one write that restores.
            next = launch()
        }

        #expect(next?.book == book)
        #expect(next?.settings.isHidden(sound.id) == true)
    }

    @Test func aFailedRestoreKeepsTheSettingsAndSavesAgain() async throws {
        let model = try upgradedWithWorkOn()
        let before = stored
        let work = model.book.active
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let broken = folder.appending(path: "Broken.dragonbackup")
        try Data("not a backup".utf8).write(to: broken)

        await #expect(throws: (any Error).self) { try await operations(model).restore(broken, folder) }

        #expect(stored == before, "a failed restore changes nothing")
        model.setVisibility(.hide, for: bluetooth, in: work)
        model.languageChanged(to: .ru)
        #expect(launch().settings.isHidden(bluetooth.id))
        #expect(launch().settings.language == "ru")
    }

    @Test func aChoiceMadeDuringARestoreThatFailsIsSaved() async throws {
        let model = try upgradedWithWorkOn()

        await #expect(throws: CancellationError.self) {
            try await model.restoreSettings {
                changeEverything(in: model)
                throw CancellationError()
            }
        }

        let next = launch()
        #expect(next.book == model.book)
        #expect(next.settings == model.settings)
        #expect(next.settings.isHidden(bluetooth.id))
        #expect(next.settings.language == "ru")
    }

    @Test func aFailedRestoreAfterOneThatWorkedDoesNotSaveAgain() async throws {
        let model = try upgradedWithWorkOn()
        let backup = try backUp()
        try await operations(model).restore(backup, folder)
        let restored = stored

        await #expect(throws: (any Error).self) {
            try await operations(model).restore(folder.appending(path: "Missing.dragonbackup"), folder)
        }
        changeEverything(in: model)

        #expect(stored == restored)
    }

    // MARK: The other backup operations

    @Test func backUpNowWritesOnlyWhatChangedAndKeepsTen() async throws {
        let operations = operations(launch())
        for index in 0..<10 {
            try DragonBackup.writeBackup(
                suiteName: suite, appName: "IceTests", to: folder,
                appVersion: "3.3.2", date: Date(timeIntervalSince1970: Double(index * 60))
            )
        }
        let oldest = try await #require(operations.listBackups(folder).last)

        #expect(try await !operations.backUp(folder), "nothing changed since the newest")
        #expect(try await operations.listBackups(folder).contains(oldest))

        defaults.set("changed", forKey: "marker")
        #expect(try await operations.backUp(folder))
        let kept = try await operations.listBackups(folder)
        #expect(kept.count == 10)
        #expect(!kept.contains(oldest))
        #expect(kept.first?.title.hasPrefix(Constants.displayName) == true)

        let newest = try #require(kept.first)
        try await operations.delete(newest.url, folder)
        #expect(try await !operations.listBackups(folder).contains(newest))
    }

    /// The clock was ahead when the others were made.
    @Test func backUpNowKeepsTheBackupItJustWroteBesideTenWithLaterDates() async throws {
        let operations = operations(launch())
        let later = Date().addingTimeInterval(86_400)
        let others = try (0..<10).map { index in
            try DragonBackup.writeBackup(
                suiteName: suite, appName: "IceTests", to: folder,
                appVersion: "3.4.0", date: later.addingTimeInterval(Double(index * 60))
            ).lastPathComponent
        }
        // Never deleted: another app's backup, and one from before backups named their suite.
        let foreign = try DragonBackup.writeBackup(
            suiteName: "IceTests.Foreign", appName: "Foreign", to: folder, appVersion: "1", date: Date(timeIntervalSince1970: 0)
        )
        var payload = DragonBackup.makePayload(suiteName: suite, appVersion: "2", createdDate: Date(timeIntervalSince1970: 0))
        payload["suiteName"] = nil
        let legacy = folder.appending(path: "Legacy.dragonbackup")
        try DragonBackup.serialize(payload).write(to: legacy)

        defaults.set("changed", forKey: "marker")
        #expect(try await operations.backUp(folder))

        let kept = try await operations.listBackups(folder).map(\.title)
        #expect(kept.filter { $0.hasPrefix(Constants.displayName) }.count == 1, "the one just written")
        #expect(kept.filter(others.contains) == others.dropFirst().reversed(), "the oldest of the others made room")
        #expect(kept.contains(legacy.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }
}
