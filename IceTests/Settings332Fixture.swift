//
//  Settings332Fixture.swift
//  IceTests
//
//  The settings Ice 2 3.3.2 stores, saved by 3.3.2's own code: `IceSettings` and
//  `DragonSettingsStore` (DragonKit 4.6.0) at tag v3.3.2, commit
//  74a87f4860e7f14c4851a6c8218029eae62d6199. Every id, bundle identifier and name is made up.
//
//  To check 3.3.2's own code again, for example that it loads bytes a newer version wrote:
//
//  1. Make a folder with `mktemp -d`, outside the repo, and in it a worktree at the tag:
//     `git worktree add --detach <folder>/ice332 v3.3.2`. `git rev-parse HEAD` there must print
//     the commit above.
//  2. Add a throwaway test to that worktree's IceTests/SmokeTests.swift (already in the test
//     target, so the project file stays as it is) and `import DragonKit` at its top. In it:
//       let (defaults, suite) = ScratchDefaults.make(label: "Scratch332")
//       defer { ScratchDefaults.destroy(suite) }
//       let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings())
//     - Bytes from a newer version: `defaults.set(Data(text.utf8), forKey: "settings.v1")`, then
//       expect `store.load()` to equal the values written out by hand, and
//       `defaults.object(forKey: "settings.v1.unreadable")` to be nil (the store returns
//       defaults without an error when it can't read the bytes).
//     - What 3.3.2 saves: `store.save(settings)`, then print
//       `defaults.data(forKey: "settings.v1")` as text.
//  3. From the worktree, while the Mac isn't busy: `xcodebuild test -project Ice.xcodeproj
//     -scheme Ice -destination 'platform=macOS,arch=arm64' -derivedDataPath <folder>/dd
//     -only-testing:IceTests/<the throwaway suite>`. The printed lines are in its output.
//  4. `git worktree remove --force <folder>/ice332`, delete the folder, and check
//     `git worktree list`. Commit nothing from it.
//

import DragonKit
import Foundation

/// The stored bytes of the settings key (`settings.v1`), as text, for four settings.
enum Settings332Fixture {
    /// Defaults: nothing was ever changed.
    static let empty = #"""
    {"order":[],"showInMenuBar":true,"hideNewItems":false,"hidden":[],"invisible":[],"launchAtLogin":false,"addedApps":{},"names":{},"pausesHidingForAppsMacOSHides":true,"appsMacOSHides":{}}
    """#

    /// Items set to Hide and to Invisible, with an order.
    static let hiddenAndInvisible = #"""
    {"order":["bundle:com.example.notes","system:6","bundle:com.example.chat","bundle:com.example.timer","system:0"],"showInMenuBar":true,"hideNewItems":false,"hidden":["system:0","bundle:com.example.chat","bundle:com.example.timer"],"invisible":["bundle:com.example.timer"],"launchAtLogin":false,"addedApps":{},"names":{"bundle:com.example.notes":"Example Notes","bundle:com.example.chat":"Example Chat","bundle:com.example.timer":"Example Timer"},"pausesHidingForAppsMacOSHides":true,"appsMacOSHides":{}}
    """#

    /// Apps added in Settings: one hidden with two helpers, one invisible with a helper, one shown.
    /// The pause option is off.
    static let addedApps = #"""
    {"order":["system:5","bundle:com.example.notes","bundle:com.example.studio","bundle:com.example.vault","bundle:com.example.clock"],"showInMenuBar":true,"hideNewItems":false,"hidden":["bundle:com.example.studio","bundle:com.example.studio.agent","bundle:com.example.vault","bundle:com.example.studio.launcher","bundle:com.example.vault.helper"],"invisible":["bundle:com.example.vault","bundle:com.example.vault.helper"],"launchAtLogin":false,"addedApps":{"com.example.vault":{"path":"\/Applications\/Example Vault.app","helpers":["com.example.vault.helper"]},"com.example.clock":{"path":"\/Applications\/Example Clock.app","helpers":[]},"com.example.studio":{"iconBundle":"com.example.studio.agent","path":"\/Applications\/Example Studio.app","helpers":["com.example.studio.agent","com.example.studio.launcher"]}},"names":{"bundle:com.example.vault":"Example Vault","bundle:com.example.studio":"Example Studio","bundle:com.example.clock":"Example Clock","bundle:com.example.notes":"Example Notes"},"pausesHidingForAppsMacOSHides":false,"appsMacOSHides":{}}
    """#

    /// Apps macOS was seen to hide, one of them set to Hide as a new item, and every other setting
    /// changed from its default.
    static let learnedApps = #"""
    {"order":["bundle:com.example.notes","bundle:com.example.radio","bundle:com.example.weather"],"language":"de","showInMenuBar":false,"hideNewItems":true,"hidden":["bundle:com.example.weather"],"launchAtLogin":true,"invisible":[],"addedApps":{},"names":{"bundle:com.example.notes":"Example Notes"},"pausesHidingForAppsMacOSHides":true,"appsMacOSHides":{"com.example.weather":"1.0 (7) 4e5f6a7b","com.example.radio":"2.1 (210) 0a1b2c3d"}}
    """#

    static let all = [empty, hiddenAndInvisible, addedApps, learnedApps]
}

/// Exactly the fields 3.3.2 stores, with the same coding. Loading and saving through
/// ``store(suiteName:)`` is what "3.3.2 saved" means in tests: it keeps the fields below and
/// drops every other one. Never add a field here.
struct IceSettings332: Codable, Equatable, Sendable {
    var launchAtLogin = false
    var language: String?
    var showInMenuBar = true
    var hideNewItems = false
    var hidden: Set<String> = []
    var invisible: Set<String> = []
    var order: [String] = []
    var addedApps: [String: AddedApp332] = [:]
    var names: [String: String] = [:]
    var pausesHidingForAppsMacOSHides = true
    var appsMacOSHides: [String: String] = [:]

    /// The settings store as 3.3.2 opens it on `suiteName`.
    static func store(suiteName: String) -> DragonSettingsStore<IceSettings332> {
        DragonSettingsStore(suiteName: suiteName, defaultValue: IceSettings332(), key: "settings.v1")
    }
}

/// 3.3.2's `AddedApp`, as ``IceSettings332`` stores it.
struct AddedApp332: Codable, Equatable, Sendable {
    var path: String
    var helpers: [String] = []
    var iconBundle: String?
}
