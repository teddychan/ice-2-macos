//
//  MacFileStore.swift
//  Ice
//

import Foundation

/// Everything Ice 2 asks of macOS's two files and of the settings of macOS's own items. Tests
/// give made-up closures; only ``live`` touches the Mac.
struct MacFileStore {
    /// The file's value as macOS's preference service has it now; nil when there is none.
    var read: (MacFile) -> Any?
    /// Hands the value to macOS's preference service. Ice 2 never writes the file itself.
    var write: (Any, MacFile) -> Void
    /// The bytes of the whole file, read past the preference service.
    var bytes: (MacFile) throws -> Data
    /// Where the file has to be.
    var url: (MacFile) -> URL
    /// Whether a file, and not a link or a folder, is at that place.
    var isOrdinaryFile: (MacFile) -> Bool
    /// Whether a folder, and not a link, is at that place.
    var isOrdinaryFolder: (URL) -> Bool = { MacFileStore.kind(of: $0) == .typeDirectory }
    var hasBookmark: (MacFile) -> Bool
    /// Remembers the access to the file's folder.
    var saveBookmark: (MacFile) throws -> Void
    /// Opens the file's folder for this launch through its bookmark; false when that doesn't lead to it.
    var resolveBookmark: (MacFile) -> Bool
    var removeBookmark: (MacFile) -> Void
    var readSetting: (MacSetting) -> Any?
    /// Sets a macOS item's setting, or removes it when nil.
    var writeSetting: (Any?, MacSetting) -> Void
    /// Waits, while the file's own bytes catch up with the preference service.
    var pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    /// The folder the user has to pick for this file.
    func folder(_ file: MacFile) -> URL { url(file).deletingLastPathComponent() }

    /// Whether the user's answer in the file window is the expected folder, with an ordinary file
    /// in it (F2). A link to either is refused.
    func accepts(_ picked: URL, as file: MacFile) -> Bool {
        let folder = folder(file)
        return picked.isFileURL && picked.path == folder.path && isOrdinaryFolder(folder) && isOrdinaryFile(file)
    }

    /// The real files of this user, with the bookmarks in this build's Application Support folder.
    static let live: MacFileStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return MacFileStore(
            home: NSHomeDirectory(),
            bookmarks: support.appendingPathComponent(Constants.bundleIdentifier, isDirectory: true)
        )
    }()
}

extension MacFileStore {
    /// What is at this place; a link is a link, not what it leads to.
    static func kind(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// The files under `home`, with the bookmarks in the folder `bookmarks`. `application` turns a
    /// setting's domain into what the preference service is asked for; tests give a path.
    init(home: String, bookmarks: URL, application: @escaping (String) -> String = { $0 }) {
        let place: (MacFile) -> URL = { $0.url(home: home) }
        // Without ".plist", as macOS itself names it: under another spelling of the same path
        // the preference service would keep an old copy.
        let domain: (MacFile) -> CFString = { place($0).deletingPathExtension().path as CFString }
        let bookmark: (MacFile) -> URL = { bookmarks.appendingPathComponent("\($0.rawValue).bookmark") }
        let user = kCFPreferencesCurrentUser, anyHost = kCFPreferencesAnyHost
        let host: (MacSetting) -> CFString = { $0.thisMacOnly ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost }

        self.init(
            read: { file in
                CFPreferencesSynchronize(domain(file), user, anyHost)
                return CFPreferencesCopyValue(file.key as CFString, domain(file), user, anyHost)
            },
            write: { value, file in
                CFPreferencesSetValue(file.key as CFString, value as CFPropertyList, domain(file), user, anyHost)
                CFPreferencesSynchronize(domain(file), user, anyHost)
            },
            bytes: { try Data(contentsOf: place($0)) },
            url: place,
            isOrdinaryFile: { MacFileStore.kind(of: place($0)) == .typeRegular },
            hasBookmark: { FileManager.default.fileExists(atPath: bookmark($0).path) },
            saveBookmark: { file in
                try DurableFile.write(place(file).deletingLastPathComponent().bookmarkData(options: .withSecurityScope), to: bookmark(file))
            },
            resolveBookmark: { file in
                var isStale = false
                guard
                    let data = try? Data(contentsOf: bookmark(file)),
                    let found = try? URL(
                        resolvingBookmarkData: data,
                        options: [.withSecurityScope, .withoutUI, .withoutMounting],
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    ),
                    found.resolvingSymlinksInPath().path
                        == place(file).deletingLastPathComponent().resolvingSymlinksInPath().path
                else { return false }
                // Stays open for as long as the app runs.
                return found.startAccessingSecurityScopedResource()
            },
            removeBookmark: { try? FileManager.default.removeItem(at: bookmark($0)) },
            readSetting: { setting in
                let id = application(setting.domain) as CFString
                CFPreferencesSynchronize(id, user, host(setting))
                return CFPreferencesCopyValue(setting.key as CFString, id, user, host(setting))
            },
            writeSetting: { value, setting in
                let id = application(setting.domain) as CFString
                CFPreferencesSetValue(setting.key as CFString, value as CFPropertyList?, id, user, host(setting))
                CFPreferencesSynchronize(id, user, host(setting))
            }
        )
    }
}

/// Writes a file so that a crash leaves either the old or the new one, readable by this user only.
enum DurableFile {
    /// The steps of one write, in order. Tests stop at each of them.
    enum Step: CaseIterable { case write, flush, rename }

    static func write(
        _ data: Data,
        to url: URL,
        flush: (Int32) -> Bool = { fcntl($0, F_FULLFSYNC) == 0 || fsync($0) == 0 },
        before: (Step) throws -> Void = { _ in }
    ) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = url.appendingPathExtension("new")
        // A rest of an earlier crash. Removed, never opened: it could be a link to another file.
        unlink(new.path)
        let file = open(new.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw CocoaError(.fileWriteUnknown) }
        do {
            defer { close(file) }
            try before(.write)
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
            try handle.write(contentsOf: data)
            try before(.flush)
            guard flush(file) else { throw CocoaError(.fileWriteUnknown) }
        }
        try before(.rename)
        guard rename(new.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        // The new name has to survive a power failure too.
        let directory = open(folder.path, O_RDONLY | O_CLOEXEC)
        if directory >= 0 {
            _ = flush(directory)
            close(directory)
        }
    }
}
