//
//  MenuBarFileAccess.swift
//  Ice
//

import AppKit
import DragonKit
import SwiftUI

/// Whether Settings opens by itself at launch, because app icons that were hidden show until the
/// user allows the change.
enum FileStep {
    static let shownKey = "HasShownFileStep"

    /// True at most once on this Mac. Kept in the app's own defaults, not in the settings, so a
    /// restored backup doesn't bring it along.
    static func takeFirstLook(access: FileAccess, hidesApps: Bool, defaults: UserDefaults = .standard) -> Bool {
        guard access == .notChosen, hidesApps, !defaults.bool(forKey: shownKey) else {
            return false
        }
        defaults.set(true, forKey: shownKey)
        return true
    }
}

/// The files the sheet asks for, in this order. Never one that was picked already.
struct FileRequest: Equatable {
    let files: [MacFile]

    init(switches: FileAccess, order: MenuBarOrder.State) {
        var files: [MacFile] = []
        if switches == .notChosen || switches == .lost {
            files.append(.switches)
        }
        if order == .locked || order == .lost {
            files.append(.order)
        }
        self.files = files
    }
}

extension MacFile {
    /// Whether `url` is exactly that folder.
    func isFolder(_ url: URL, home: String = NSHomeDirectory()) -> Bool {
        url.isFileURL && url.standardizedFileURL.path == folder(home: home).standardizedFileURL.path
    }
}

// MARK: The window

/// The window in which the user picks one of the two folders. It opens only from a click.
@MainActor
final class FolderWindow {
    static let shared = FolderWindow()

    private var panel: NSOpenPanel?

    /// The folder, or nil when the user cancelled. A second call while the window is open brings it
    /// to the front and answers nil.
    func pick(_ file: MacFile) async -> URL? {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return nil
        }
        let panel = NSOpenPanel()
        let guide = FolderGuide(file: file)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = file.folder(home: NSHomeDirectory())
        panel.message = L("app.switches.window.message")
        panel.prompt = L("app.switches.window.allow")
        panel.delegate = guide
        self.panel = panel
        defer { self.panel = nil }
        NSApp.activate()
        let response = await withCheckedContinuation { answer in
            panel.begin { answer.resume(returning: $0) }
        }
        // The panel holds its delegate weakly.
        return withExtendedLifetime(guide) {
            guard response == .OK, let url = panel.url, file.isFolder(url) else {
                return nil
            }
            return url
        }
    }
}

/// Lets only the one folder be picked. Any other answer is refused in the window, which stays open.
private final class FolderGuide: NSObject, NSOpenSavePanelDelegate {
    private let file: MacFile

    init(file: MacFile) {
        self.file = file
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        // The folders above it too, for the way back after looking elsewhere.
        let folder = file.folder(home: NSHomeDirectory()).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return folder == path || folder.hasPrefix(path == "/" ? path : path + "/")
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard !file.isFolder(url) else {
            return
        }
        let text = MainActor.assumeIsolated { L("app.switches.window.wrongFolder") }
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

// MARK: The sheet

/// Explains the folders that are still to be picked, before the window opens for each.
struct FileAccessSheet: View {
    let request: FileRequest
    let onContinue: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("app.switches.sheet.title"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if request.files.contains(.switches) {
                part("eye.slash", L("app.switches.sheet.hide"), [
                    L("app.switches.sheet.hide.detail"),
                    L("app.switches.sheet.hide.quit"),
                ])
            }
            if request.files.contains(.order) {
                part("arrow.left.arrow.right", L("app.order.sheet.title"), [
                    L("app.order.sheet.detail"),
                    L("app.order.sheet.wholeMac"),
                    L("app.order.sheet.goBack"),
                ])
            }
            HStack {
                Spacer()
                Button(L("app.switches.sheet.notNow")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("app.switches.sheet.continue")) {
                    dismiss()
                    onContinue()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460)
        .dragonLocalized()
    }

    private func part(_ symbol: String, _ title: String, _ paragraphs: [String]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .fontWeight(.semibold)
                ForEach(paragraphs, id: \.self) { paragraph in
                    Text(paragraph)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

extension MenuBarController {
    var fileRequest: FileRequest {
        FileRequest(switches: switches.access, order: order.state)
    }

    /// Continue in the sheet: the window for each folder, one after the other. Cancelling one
    /// keeps what was picked before it.
    func askForFolders(_ request: FileRequest) async {
        for file in request.files {
            switch file {
            case .switches:
                guard let folder = await FolderWindow.shared.pick(file) else {
                    return
                }
                _ = chooseSwitchFile(folder)
            case .order:
                guard let folder = await FolderWindow.shared.pick(file) else {
                    return
                }
                _ = chooseOrderFile(folder)
            }
        }
    }
}

// MARK: What General says

/// What General says above the items about hiding.
enum HidingNotice: Hashable {
    case otherCopy
    case notChosen
    case accessLost
    case unknownContents
    /// The record of what Ice 2 turned off is damaged or gone.
    case recordLost
    /// macOS saved a change, but its menu bar doesn't follow until it is restarted.
    case menuBarStuck

    /// What applies now. A second copy turns no switch, so the rest waits until it is alone.
    static func all(
        access: FileAccess,
        recordNeedsAnswer: Bool = false,
        otherCopyRunning: Bool = false,
        menuBarIsStuck: Bool = false
    ) -> [HidingNotice] {
        if otherCopyRunning {
            return [.otherCopy]
        }
        var notices: [HidingNotice] = []
        switch access {
        case .allowed: break
        case .notChosen: notices.append(.notChosen)
        case .lost: notices.append(.accessLost)
        case .unknownContents: notices.append(.unknownContents)
        }
        if recordNeedsAnswer {
            notices.append(.recordLost)
        }
        if menuBarIsStuck {
            notices.append(.menuBarStuck)
        }
        return notices
    }

    @MainActor var title: String {
        switch self {
        case .otherCopy: L("app.switches.otherCopy")
        case .notChosen: L("app.switches.notChosen.title")
        case .accessLost: L("app.switches.lost")
        case .unknownContents: L("app.switches.unknownContents")
        case .recordLost: L("app.switches.recordLost.title")
        case .menuBarStuck: L("app.switches.stuck.title")
        }
    }

    @MainActor var detail: String? {
        switch self {
        case .notChosen: L("app.switches.notChosen.detail")
        case .recordLost: L("app.switches.recordLost.detail")
        case .menuBarStuck: L("app.switches.stuck.detail")
        case .otherCopy, .accessLost, .unknownContents: nil
        }
    }

    @MainActor var button: String? {
        switch self {
        case .notChosen, .accessLost: L("app.switches.allow")
        case .recordLost: L("app.switches.turnOn")
        case .menuBarStuck: L("app.switches.stuck.refresh")
        case .otherCopy, .unknownContents: nil
        }
    }
}

struct HidingNoticeRow: View {
    let notice: HidingNotice
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice == .notChosen ? "folder" : "exclamationmark.triangle")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .fontWeight(notice.detail == nil ? .regular : .semibold)
                if let detail = notice.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer()
            if let button = notice.button {
                Button(button, action: action)
                    .fixedSize()
                    .accessibilityHint(Text(verbatim: notice.title))
            }
        }
    }
}

// MARK: Permissions

/// The two rows under Permissions.
@MainActor
enum PermissionRows {
    static func rows(menuBar: MenuBarController, ask: @escaping @MainActor () -> Void) -> [PermissionFileRow] {
        [
            switchesRow(menuBar.switches.access, ask: ask),
            orderRow(
                menuBar.order.state,
                savedAt: menuBar.order.savedAt,
                originalIsLost: menuBar.order.originalIsLost,
                ask: ask
            ) { date in
                if await confirmPutBack(of: date), await !menuBar.putBackOrder() {
                    await tellPutBackFailed()
                }
            },
        ]
    }

    static func switchesRow(_ access: FileAccess, ask: @escaping @MainActor () -> Void) -> PermissionFileRow {
        let detail = switch access {
        case .lost: L("app.switches.lost")
        case .unknownContents: L("app.switches.unknownContents")
        case .notChosen, .allowed: L("app.switches.permission.detail")
        }
        let isMissing = access == .notChosen || access == .lost
        return PermissionFileRow(
            id: "switches",
            title: L("app.switches.permission.title"),
            detail: detail,
            isAllowed: !isMissing,
            button: isMissing ? DragonAction(title: L("app.switches.allow")) { ask() } : nil
        )
    }

    static func orderRow(
        _ state: MenuBarOrder.State,
        savedAt: Date?,
        originalIsLost: Bool = false,
        ask: @escaping @MainActor () -> Void,
        putBack: @escaping @MainActor (Date) async -> Void
    ) -> PermissionFileRow {
        let isMissing = state == .locked || state == .lost
        return PermissionFileRow(
            id: "order",
            title: L("app.order.permission.title"),
            detail: ([L("app.order.permission.detail")] + (originalIsLost && savedAt == nil ? [L("app.order.copy.lost")] : [])).joinedSentences,
            isAllowed: !isMissing,
            button: isMissing ? DragonAction(title: L("app.order.allow")) { ask() } : nil,
            extraLine: savedAt.map { date in
                PermissionFileRow.ExtraLine(
                    // A copy made after the first one was damaged isn't the order from before.
                    title: originalIsLost ? L("app.order.copy.lost") : L("app.order.copy.title"),
                    detail: String(format: L("app.order.copy.saved"), text(of: date)),
                    button: DragonAction(title: L("app.order.putBack")) { await putBack(date) }
                )
            }
        )
    }

    /// The day and time in the language chosen in Settings.
    private static func text(of date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: LocalizationManager.shared.localeIdentifier)))
    }

    private static func confirmPutBack(of date: Date) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(format: L("app.order.putBack.title"), text(of: date))
        alert.informativeText = L("app.order.putBack.detail")
        alert.addButton(withTitle: L("app.order.putBack.confirm"))
        alert.addButton(withTitle: L("DragonKit.cancel")).keyEquivalent = "\u{1b}"
        return await show(alert) == .alertFirstButtonReturn
    }

    private static func tellPutBackFailed() async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("app.order.putBack.failed")
        alert.informativeText = L("app.order.putBack.failed.detail")
        alert.addButton(withTitle: L("DragonKit.ok"))
        _ = await show(alert)
    }

    private static func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let window = NSApp.keyWindow else {
            return alert.runModal()
        }
        return await alert.beginSheetModal(for: window)
    }
}
