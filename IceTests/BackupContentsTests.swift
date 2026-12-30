//
//  BackupContentsTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// Backup & Restore lists what a backup holds. A backup is the whole ``IceSettings`` value, so
/// every stored setting needs a line, and a setting added later can't slip past the list. The same
/// goes for the ``ProfileBook`` beside it.
struct BackupContentsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    // Enumeration and writing can spell the same temporary directory differently on macOS.
    private func filenames(in suite: String) -> [String] {
        DragonBackup.listBackups(in: folder, suiteName: suite).map(\.lastPathComponent)
    }

    @Test func aBackupRestoresTheLayoutAndOnlyItsOwnSuite() throws {
        let (_, suite) = ScratchDefaults.make(label: "Backup")
        let (other, foreign) = ScratchDefaults.make(label: "Foreign")
        defer {
            ScratchDefaults.destroy(suite)
            ScratchDefaults.destroy(foreign)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
        var layout = IceSettings()
        layout.hideNewItems = true
        layout.order = ["system:6"]
        let app = ResolvedApp(bundle: "example.main", name: "Main", path: "/nowhere/Main.app", helpers: ["example.helper"])
        layout.add(app, as: .invisible)
        store.save(layout)
        let file = try DragonBackup.writeBackup(
            suiteName: suite, appName: "IceTests", to: folder, appVersion: "3.0.0", date: Date(timeIntervalSince1970: 60)
        )
        let repeatBackup = try DragonBackup.writeBackupIfChanged(
            suiteName: suite, appName: "IceTests", to: folder, appVersion: "3.0.1", date: Date(timeIntervalSince1970: 120)
        )
        guard case .unchanged(let previous) = repeatBackup else {
            Issue.record("Unchanged settings created a duplicate backup")
            return
        }
        #expect(previous.lastPathComponent == file.lastPathComponent)
        #expect(filenames(in: suite) == [file.lastPathComponent])
        #expect(DragonBackup.listBackups(in: folder, suiteName: foreign).isEmpty)
        other.set("keep", forKey: "marker")
        #expect(throws: DragonBackup.BackupError.suiteMismatch(expected: foreign, found: suite)) {
            try DragonBackup.restore(from: file, suiteName: foreign)
        }
        #expect(other.string(forKey: "marker") == "keep")
        store.save(IceSettings())
        #expect(store.load() != layout)
        try DragonBackup.restore(from: file, suiteName: suite)
        #expect(store.load() == layout)
    }

    @Test func retentionKeepsTenSnapshotsAndLeavesOtherSuitesAlone() throws {
        let (_, suite) = ScratchDefaults.make(label: "Retention")
        let (_, foreign) = ScratchDefaults.make(label: "Other")
        defer {
            ScratchDefaults.destroy(suite)
            ScratchDefaults.destroy(foreign)
            try? FileManager.default.removeItem(at: folder)
        }
        let files = try (0...11).map { index in
            try DragonBackup.writeBackup(
                suiteName: index == 0 ? foreign : suite, appName: "IceTests", to: folder,
                appVersion: "3.0.0", date: Date(timeIntervalSince1970: Double(index * 60))
            )
        }
        DragonBackup.prune(in: folder, keeping: DragonBackup.defaultRetentionLimit, suiteName: suite)
        #expect(filenames(in: suite) == files.suffix(10).reversed().map(\.lastPathComponent))
        #expect(filenames(in: foreign) == [files[0].lastPathComponent])
    }

    @Test func everyStoredSettingHasALine() {
        let stored = Set(Mirror(reflecting: IceSettings()).children.compactMap(\.label))
        let listed = Set(IceSettings.backupContentKeys.map(\.property))
        // `names` only remembers how to label apps that aren't running, which is no choice the user
        // makes. `appsMacOSHides` and `pausesHidingForAppsMacOSHides` have no use since 3.4.0 and
        // are only kept for older versions.
        // `exportedFor` only says which profile the choices were exported from.
        #expect(stored.subtracting(["names", "appsMacOSHides", "pausesHidingForAppsMacOSHides", "exportedFor"]) == listed)
    }

    @Test func everyStoredFieldOfTheBookHasALine() {
        let stored = Set(Mirror(reflecting: ProfileBook(profiles: [])).children.compactMap(\.label))
        let listed = Set(ProfileBook.backupContentKeys.map(\.property))
        // `revision` only counts the saves. The two reordering fields get their line in the
        // release that has the switch.
        #expect(stored.subtracting(["revision", "allowsReordering", "hasSavedNormalOrder"]) == listed)
    }

    @MainActor
    @Test func theListNamesTheProfilesOnceAfterTheSettings() {
        withEnglish {
            let lines = SettingsPanes.backupContents
            #expect(lines.last == "Profiles")
            #expect(lines.dropLast() == IceSettings.backupContentKeys.map { L($0.key) }[...])
        }
    }

    @Test func linesFollowTheSettingsOrder() {
        #expect(IceSettings.backupContentKeys.map(\.property) == ["launchAtLogin", "language", "showInMenuBar", "menuBarIcon", "hideNewItems", "hidden", "invisible", "order", "addedApps"])
    }
}
