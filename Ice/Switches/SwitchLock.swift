//
//  SwitchLock.swift
//  Ice
//

import Foundation

/// Lets one copy of Ice 2 at a time turn switches, the Debug build included. macOS drops the lock
/// when the process ends, however it ends.
final class SwitchLock {
    enum Failure: Error { case otherCopy, noFile }

    private let file: Int32

    init(_ url: URL) throws(Failure) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw .noFile }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw .otherCopy
        }
        self.file = file
    }

    deinit { close(file) }

    /// One place for every build: the release build's folder. Any other folder is a test's own.
    static func url(for folder: URL) -> URL {
        let name = "switches.lock"
        guard Constants.isIceBundleID(folder.lastPathComponent) else { return folder.appendingPathComponent(name) }
        return folder.deletingLastPathComponent()
            .appendingPathComponent(Constants.releaseBundleIdentifier, isDirectory: true).appendingPathComponent(name)
    }
}
