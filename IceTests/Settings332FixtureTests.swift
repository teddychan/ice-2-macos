//
//  Settings332FixtureTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// The settings 3.3.2 really saved (see ``Settings332Fixture``) load today with every value they
/// held, and ``IceSettings332`` saves as 3.3.2 does. The expected values are written out by hand.
struct Settings332FixtureTests {
    // MARK: Today's settings read what 3.3.2 saved

    @Test func emptySettingsFrom332LoadAsDefaults() throws {
        #expect(try today(Settings332Fixture.empty) == IceSettings())
    }

    @Test func hiddenAndInvisibleItemsFrom332Load() throws {
        var expected = IceSettings()
        expected.order = [
            "bundle:com.example.notes", "system:6", "bundle:com.example.chat",
            "bundle:com.example.timer", "system:0",
        ]
        expected.hidden = ["bundle:com.example.chat", "bundle:com.example.timer", "system:0"]
        expected.invisible = ["bundle:com.example.timer"]
        expected.names = [
            "bundle:com.example.notes": "Example Notes",
            "bundle:com.example.chat": "Example Chat",
            "bundle:com.example.timer": "Example Timer",
        ]

        #expect(try today(Settings332Fixture.hiddenAndInvisible) == expected)
    }

    @Test func addedAppsWithHelpersFrom332Load() throws {
        var expected = IceSettings()
        expected.pausesHidingForAppsMacOSHides = false
        expected.order = [
            "system:5", "bundle:com.example.notes", "bundle:com.example.studio",
            "bundle:com.example.vault", "bundle:com.example.clock",
        ]
        expected.hidden = [
            "bundle:com.example.studio", "bundle:com.example.studio.agent", "bundle:com.example.studio.launcher",
            "bundle:com.example.vault", "bundle:com.example.vault.helper",
        ]
        expected.invisible = ["bundle:com.example.vault", "bundle:com.example.vault.helper"]
        expected.addedApps = [
            "com.example.studio": AddedApp(
                path: "/Applications/Example Studio.app",
                helpers: ["com.example.studio.agent", "com.example.studio.launcher"],
                iconBundle: "com.example.studio.agent"
            ),
            "com.example.vault": AddedApp(
                path: "/Applications/Example Vault.app",
                helpers: ["com.example.vault.helper"]
            ),
            "com.example.clock": AddedApp(path: "/Applications/Example Clock.app"),
        ]
        expected.names = [
            "bundle:com.example.notes": "Example Notes",
            "bundle:com.example.studio": "Example Studio",
            "bundle:com.example.vault": "Example Vault",
            "bundle:com.example.clock": "Example Clock",
        ]

        #expect(try today(Settings332Fixture.addedApps) == expected)
    }

    @Test func learnedAppsFrom332Load() throws {
        var expected = IceSettings()
        expected.launchAtLogin = true
        expected.language = "de"
        expected.showInMenuBar = false
        expected.hideNewItems = true
        expected.order = ["bundle:com.example.notes", "bundle:com.example.radio", "bundle:com.example.weather"]
        expected.hidden = ["bundle:com.example.weather"]
        expected.names = ["bundle:com.example.notes": "Example Notes"]
        expected.appsMacOSHides = [
            "com.example.radio": "2.1 (210) 0a1b2c3d",
            "com.example.weather": "1.0 (7) 4e5f6a7b",
        ]

        #expect(try today(Settings332Fixture.learnedApps) == expected)
    }

    // MARK: The copy of 3.3.2's settings saves as 3.3.2 does

    @Test(arguments: Settings332Fixture.all)
    func savingThroughTheCopyKeepsEveryValue(_ stored: String) throws {
        let saved = try savedBy332(stored)

        #expect(try json(saved) == json(Data(stored.utf8)))
        #expect(try today(String(decoding: saved, as: UTF8.self)) == today(stored))
    }

    @Test(arguments: Settings332Fixture.all)
    func savingThroughTheCopyDropsAnUnknownField(_ stored: String) throws {
        let withUnknown = #"{"unknownField":{"id":"example","revision":7},"# + stored.dropFirst()
        #expect(try json(Data(withUnknown.utf8))["unknownField"] != nil)

        let saved = try savedBy332(withUnknown)

        #expect(try json(saved) == json(Data(stored.utf8)), "only the unknown field is gone")
    }

    // MARK: Helpers

    /// `stored` decoded strictly, so a value that no longer fits today's settings fails here
    /// and isn't replaced by a default.
    private func today(_ stored: String) throws -> IceSettings {
        try JSONDecoder().decode(IceSettings.self, from: Data(stored.utf8))
    }

    /// The bytes in the suite after 3.3.2 loaded `stored` and saved it again.
    private func savedBy332(_ stored: String) throws -> Data {
        let (defaults, suite) = ScratchDefaults.make(label: "Settings332")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(stored.utf8), forKey: "settings.v1")
        let store = IceSettings332.store(suiteName: suite)

        store.save(store.load())

        return try #require(defaults.data(forKey: "settings.v1"))
    }

    /// The stored fields, with the two sets sorted: a set is saved in no fixed order.
    private func json(_ data: Data) throws -> NSDictionary {
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["hidden", "invisible"] {
            fields[key] = try #require(fields[key] as? [String]).sorted()
        }
        return fields as NSDictionary
    }
}
