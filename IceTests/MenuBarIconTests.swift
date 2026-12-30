//
//  MenuBarIconTests.swift
//  IceTests
//

import AppKit
import DragonKit
import Foundation
import Testing
@testable import Ice_2

@MainActor
struct MenuBarIconTests {
    @Test func everyPresetHasAnImage() {
        for icon in MenuBarIcon.presets {
            let image = icon.image(displayName: "Ice 2")
            #expect(image.size.width > 0 && image.size.height > 0)
            #expect(L(icon.titleKey) != icon.titleKey)
        }
        #expect(MenuBarIcon.dot.isTemplate)
        #expect(!MenuBarIcon.custom(Data([1, 2, 3])).isTemplate)
    }

    @Test func arrowAndChevronAreSeparatePresets() {
        #expect(MenuBarIcon.presets.contains(.symbol("arrow.left")))
        #expect(MenuBarIcon.presets.contains(.symbol("chevron.left")))
        #expect(MenuBarIcon.symbol("arrow.left").titleKey == "app.general.menuBarIcon.arrow")
        #expect(MenuBarIcon.symbol("chevron.left").titleKey == "app.general.menuBarIcon.chevron")
        #expect(
            MenuBarIcon.symbol("arrow.left").image(displayName: nil).tiffRepresentation
                != MenuBarIcon.symbol("chevron.left").image(displayName: nil).tiffRepresentation
        )
    }

    @Test func unknownOrCorruptIconsFallBackToDot() {
        let unknown = MenuBarIcon.symbol("not.a.symbol.\(UUID().uuidString)")
        let unknownImage = unknown.image(displayName: nil)
        #expect(unknownImage.isTemplate)
        #expect(unknownImage.size == NSSize(width: 18, height: 18))

        let broken = MenuBarIcon.custom(Data([1, 2, 3]))
        let brokenImage = broken.image(displayName: nil)
        #expect(brokenImage.isTemplate)
        #expect(brokenImage.size == NSSize(width: 18, height: 18))
    }

    @Test func iconEncodesAsFlatStringAndReadsLegacyShape() throws {
        let encoded = try JSONEncoder().encode(MenuBarIcon.symbol("star.fill"))
        #expect(String(decoding: encoded, as: UTF8.self) == #""symbol:star.fill""#)
        for icon in MenuBarIcon.presets + [.custom(Data([1, 2, 3]))] {
            let data = try JSONEncoder().encode(icon)
            #expect(try JSONDecoder().decode(MenuBarIcon.self, from: data) == icon)
        }
        let legacy = Data(#"{"symbol":{"_0":"star.fill"}}"#.utf8)
        #expect(try JSONDecoder().decode(MenuBarIcon.self, from: legacy) == .symbol("star.fill"))
    }

    @Test func settingsRoundTripCoversEveryStoredProperty() throws {
        var settings = IceSettings()
        settings.language = "en"
        settings.menuBarIcon = .symbol("star.fill")
        settings.exportedFor = ProfileTag(profile: "test", revision: 1)
        let data = try JSONEncoder().encode(settings)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stored = Set(Mirror(reflecting: settings).children.compactMap(\.label))
        #expect(Set(object.keys) == stored)
        #expect(try JSONDecoder().decode(IceSettings.self, from: data) == settings)

        var withoutIcon = object
        withoutIcon.removeValue(forKey: "menuBarIcon")
        let old = try JSONDecoder().decode(
            IceSettings.self,
            from: JSONSerialization.data(withJSONObject: withoutIcon)
        )
        #expect(old.menuBarIcon == .dot)

        var badIcon = object
        badIcon["menuBarIcon"] = "futureIcon"
        let corrupt = try JSONDecoder().decode(
            IceSettings.self,
            from: JSONSerialization.data(withJSONObject: badIcon)
        )
        #expect(corrupt.menuBarIcon == .dot)
    }

    @Test func nonDefaultIconSurvivesStoreMigration() throws {
        let (defaults, suite) = ScratchDefaults.make(label: "MenuBarIconMigration")
        defer { ScratchDefaults.destroy(suite) }
        var settings = IceSettings()
        settings.menuBarIcon = .symbol("star.fill")
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        object.removeValue(forKey: "invisible")
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: "settings.v1")
        let store = DragonSettingsStore(suiteName: suite, defaultValue: IceSettings(), key: "settings.v1")
        #expect(store.load().menuBarIcon == .symbol("star.fill"))
    }

    @Test func customImageIsDownsampledAndBadFilesFail() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let png = folder.appending(path: "icon.png")
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 40,
            pixelsHigh: 20,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 20).fill()
        NSGraphicsContext.restoreGraphicsState()
        let pngData = try #require(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: png)

        let icon = try #require(MenuBarIcon.custom(from: png))
        guard case .custom(let data) = icon else {
            Issue.record("Expected a custom icon")
            return
        }
        #expect(data.count <= 256 * 1024)
        let image = icon.image(displayName: nil)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(!image.isTemplate)

        let bad = folder.appending(path: "bad.txt")
        try Data("not an image".utf8).write(to: bad)
        #expect(MenuBarIcon.custom(from: bad) == nil)
    }

    @Test func iconIsSavedAndReported() {
        let (_, suite) = ScratchDefaults.make(label: "MenuBarIcon")
        defer { ScratchDefaults.destroy(suite) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        var reported = 0
        model.onMenuBarIconChange = { reported += 1 }

        model.menuBarIcon = .symbol("star.fill")
        model.menuBarIcon = .symbol("star.fill")

        #expect(reported == 1)
        let reloaded = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        #expect(reloaded.menuBarIcon == .symbol("star.fill"))
    }
}
