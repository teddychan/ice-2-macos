//
//  MenuBarAgentRestart.swift
//  Ice
//

import Darwin
import Foundation

/// Ends the process that draws the menu bar, for when it stopped following the switches. macOS
/// starts it again by itself. Only a click of the user leads here.
enum MenuBarAgentRestart {
    struct Program: Equatable {
        let id: pid_t
        let path: String
        let user: uid_t
    }

    static let path = "/System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent"

    /// The one process that may be ended; nil when there is none, or more than one. An id of 1 or
    /// less is never a single ordinary program: a signal to -1 would end everything the user runs.
    static func target(in programs: [Program], user: uid_t) -> pid_t? {
        let found = programs.filter { $0.id > 1 && $0.path == path && $0.user == user }
        return found.count == 1 ? found[0].id : nil
    }

    /// Returns whether the process was asked to end.
    static func live() -> Bool {
        guard let id = target(in: running(), user: getuid()) else { return false }
        return kill(id, SIGTERM) == 0
    }

    private static func running() -> [Program] {
        // Some room for programs that start in between.
        var ids = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        return ids.prefix(Int(max(count, 0))).compactMap { id in
            // PROC_PIDPATHINFO_MAXSIZE, which Swift doesn't import.
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard
                id > 1, proc_pidpath(id, &path, UInt32(path.count)) > 0,
                proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, size) == size
            else { return nil }
            return Program(id: id, path: String(cString: path), user: info.pbi_uid)
        }
    }
}
