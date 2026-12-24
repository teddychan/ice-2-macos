//
//  SettingsPanes.swift
//  Ice
//

import DragonKit
import DragonKitUpdates
import SwiftUI

/// Host-owned pane selection, so the app menu can open Settings on a given pane.
@MainActor
@Observable
final class SettingsSelection {
    var paneID: String? = GeneralPane.paneID
    /// Whether the sheet about the two folders is open. Only a click on Allow… sets it.
    var isAskingForFolders = false
}

/// The Settings sidebar, in DragonKit's canonical order (CONFORMANCE §R9). This file is the
/// `paneOrder` file in `.dragon-conformance.json`.
@MainActor
enum SettingsPanes {
    static func panes(
        model: SettingsModel,
        menuBar: MenuBarController,
        updater: DragonUpdater,
        selection: SettingsSelection
    ) -> [AnySettingsPane] {
        [
            AnySettingsPane(GeneralPane(
                model: model,
                menuBar: menuBar,
                onShowProfiles: { selection.paneID = ProfilesPane.paneID },
                onAllow: { selection.isAskingForFolders = true }
            )),
            AnySettingsPane(ProfilesPane(model: model, menuBar: menuBar)),
            AnySettingsPane(PermissionsSettingsPane(
                permissions: [.accessibility()],
                fileRows: { PermissionRows.rows(menuBar: menuBar) { selection.isAskingForFolders = true } }
            )),
            AnySettingsPane(BackupSettingsPane(config: BackupConfig(
                appName: Constants.displayName,
                suiteName: SettingsModel.suiteName,
                appVersion: DragonAbout.versionString(),
                contents: backupContents,
                operations: backupOperations(model: model),
                relaunch: relaunch
            ))),
            AnySettingsPane(WhatsNewSettingsPane(content: WhatsNewConfig.content)),
            AnySettingsPane(UpdatesSettingsPane(updater: updater)),
            AnySettingsPane(AboutSettingsPane(content: AboutConfig.content)),
            AnySettingsPane(UninstallSettingsPane(
                config: IceUninstallConfig.config(step: IceUninstallConfig.step(model: model, menuBar: menuBar)),
                onCancel: { selection.paneID = GeneralPane.paneID }
            )),
        ]
    }

    /// What a backup holds, one line each: the settings, then what the book adds to them.
    static var backupContents: [String] {
        var keys = IceSettings.backupContentKeys.map(\.key)
        for (_, key) in ProfileBook.backupContentKeys where !keys.contains(key) {
            keys.append(key)
        }
        return keys.map { L($0) }
    }

    /// Relaunches after a restore so every setting is read fresh.
    private static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// The Settings window's root: rebuilds the panes when the language changes, so host-supplied
/// text (About, What's New) switches live.
struct SettingsRoot: View {
    @ObservedObject private var localization = LocalizationManager.shared
    let panes: () -> [AnySettingsPane]
    @Bindable var selection: SettingsSelection
    let menuBar: MenuBarController

    var body: some View {
        SettingsShell(appName: Constants.displayName, panes: panes(), selection: $selection.paneID)
            .sheet(isPresented: $selection.isAskingForFolders) {
                let request = menuBar.fileRequest
                FileAccessSheet(request: request) {
                    Task { await menuBar.askForFolders(request) }
                }
            }
            .dragonLocalized()
    }
}

// MARK: Backup

extension ProfileBook {
    /// The line that covers each stored field, for ``SettingsPanes/backupContents``. A test keeps
    /// this in step with the stored properties.
    static let backupContentKeys: [(property: String, key: String)] = [
        ("profiles", "app.backup.contents.profiles"),
        ("addedApps", "app.backup.contents.addedApps"),
        ("choice", "app.backup.contents.profiles"),
        ("active", "app.backup.contents.profiles"),
        ("hasChosenByHand", "app.backup.contents.profiles"),
        ("rules", "app.backup.contents.profiles"),
        ("noMatchProfile", "app.backup.contents.profiles"),
    ]
}

extension SettingsPanes {
    /// The Backup pane's operations. DragonKit's own do the same, but can't stop Ice 2 from saving
    /// over a restore, and the pane takes all four or none.
    static func backupOperations(model: SettingsModel, suiteName: String = SettingsModel.suiteName) -> BackupOperations {
        BackupOperations(
            listBackups: { folder in
                await BackupFiles.list(in: folder, suiteName: suiteName)
                    .map { BackupEntry(url: $0, title: $0.lastPathComponent) }
            },
            backUp: { folder in
                try await BackupFiles.write(to: folder, suiteName: suiteName)
            },
            restore: { file, folder in
                try await model.restoreSettings {
                    try await BackupFiles.restore(file, in: folder, suiteName: suiteName)
                }
            },
            delete: { file, folder in
                try await BackupFiles.delete(file, in: folder)
            }
        )
    }
}

/// The file work behind the Backup pane. The functions are `nonisolated` and `async`, so they run
/// off the main actor: a folder on a slow or missing volume must not freeze Settings.
private enum BackupFiles {
    nonisolated static func list(in folder: URL, suiteName: String) async -> [URL] {
        withAccess(to: folder) {
            DragonBackup.listBackups(in: folder, suiteName: suiteName)
        }
    }

    /// Writes a backup unless the newest one already holds the same settings, and then keeps the
    /// newest ones. Returns whether it wrote one.
    nonisolated static func write(to folder: URL, suiteName: String) async throws -> Bool {
        try withAccess(to: folder) {
            let outcome = try DragonBackup.writeBackupIfChanged(
                suiteName: suiteName,
                appName: Constants.displayName,
                to: folder,
                appVersion: DragonAbout.versionString(),
                date: Date()
            )
            guard case let .written(file) = outcome else {
                return false
            }
            prune(folder, keeping: file, suiteName: suiteName)
            return true
        }
    }

    /// Deletes the oldest backups until ``DragonBackup/defaultRetentionLimit`` are left, `written`
    /// always among them. DragonKit's own `prune` goes by date alone, so it would delete that one
    /// when the others have later dates (the clock was wrong, or another Mac wrote them).
    private nonisolated static func prune(_ folder: URL, keeping written: URL, suiteName: String) {
        let others = DragonBackup.listBackups(in: folder, suiteName: suiteName).filter {
            // By name: the list can spell the same folder differently.
            $0.lastPathComponent != written.lastPathComponent && namesSuiteAndDate($0)
        }
        for file in others.dropFirst(DragonBackup.defaultRetentionLimit - 1) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Whether a listed backup says which suite it is of and when it was made. One from before
    /// backups did is listed too, but only the user may delete it.
    private nonisolated static func namesSuiteAndDate(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file), let payload = try? DragonBackup.deserialize(data) else {
            return false
        }
        return payload["suiteName"] is String && DragonBackup.createdDate(of: payload) != nil
    }

    /// Replaces the whole suite in one write, or throws before that and changes nothing.
    nonisolated static func restore(_ file: URL, in folder: URL, suiteName: String) async throws {
        try withAccess(to: folder) {
            try DragonBackup.restore(from: file, suiteName: suiteName)
        }
    }

    nonisolated static func delete(_ file: URL, in folder: URL) async throws {
        try withAccess(to: folder) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// The access macOS gave with the folder the user chose belongs to the folder, not to the files.
    private nonisolated static func withAccess<Result>(to folder: URL, _ body: () throws -> Result) rethrows -> Result {
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }
}
