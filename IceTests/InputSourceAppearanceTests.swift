//
//  InputSourceAppearanceTests.swift
//  Ice
//

import AppKit
import Foundation
import Testing
@testable import Ice_2

@MainActor
struct InputSourceAppearanceTests {
    @Test func inputIconPreservesOpaqueMonochromeImages() throws {
        let bitmap = try #require(NSBitmapImageRep(data: png()))
        var black = [0, 0, 0, 255]
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide { bitmap.setPixel(&black, atX: x, y: y) }
        }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(!InputSourceAppearance.isTemplateCompatible(try #require(NSImage(data: data))))
    }

    @Test func inputIconRetainsColorsButTemplatesMonochromeImages() throws {
        let colored = try #require(NSImage(data: png()))
        #expect(!InputSourceAppearance.isTemplateCompatible(colored))
        let bitmap = try #require(NSBitmapImageRep(data: png(transparent: true)))
        var black = [0, 0, 0, 255]
        for y in 8..<24 {
            for x in 16..<48 { bitmap.setPixel(&black, atX: x, y: y) }
        }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let monochrome = try #require(NSImage(data: data))
        #expect(InputSourceAppearance.isTemplateCompatible(monochrome))
    }

    @Test func inputIconHandlesIncorrectResourceExtensionAndMissingFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let actual = directory.appendingPathComponent("input.png")
        try png().write(to: actual)
        #expect(InputSourceAppearance.loadIcon(at: directory.appendingPathComponent("input.pdf")) != nil)
        #expect(InputSourceAppearance.loadIcon(at: directory.appendingPathComponent("missing.png")) == nil)
    }

    @Test func inputMenuUsesTheSelectedInputSource() throws {
        let image = try #require(NSImage(data: png()))
        let original = ItemAppearance.inputSource
        defer { ItemAppearance.inputSource = original }
        ItemAppearance.inputSource = InputSourceAppearance(
            currentSelection: { .init(id: "fixture", name: "Fixture Source") { image } },
            observesSystem: false
        )
        let item = try #require(MenuBarItem(id: "bundle:com.apple.TextInputMenuAgent", name: "TextInputMenuAgent"))
        #expect(ItemAppearance.name(for: item) == "Fixture Source")
        #expect(ItemAppearance.icon(for: item) === image)
    }

    @Test func inputIconSkipsPathsThatAreNotRegularFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("folder.png"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(InputSourceAppearance.loadIcon(at: directory.appendingPathComponent("folder.png")) == nil)

        // A symlink to a real image still loads.
        try png().write(to: directory.appendingPathComponent("real.png"))
        let link = directory.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory.appendingPathComponent("real.png"))
        #expect(InputSourceAppearance.loadIcon(at: link) != nil)
    }

    @Test func inputMenuRetriesAnIconThatFailedToLoad() throws {
        let image = try #require(NSImage(data: png()))
        var available: NSImage?
        let appearance = InputSourceAppearance(
            currentSelection: { .init(id: "source", name: "Source") { available } },
            observesSystem: false
        )
        #expect(appearance.icon !== image)
        available = image
        appearance.refresh()
        #expect(appearance.icon === image)
    }

    @Test func inputMenuReloadsIconsWhenTheSourcesChange() throws {
        let old = try #require(NSImage(data: png()))
        let updated = try #require(NSImage(data: png()))
        var current = old
        let appearance = InputSourceAppearance(
            currentSelection: { .init(id: "source", name: "Source") { current } },
            observesSystem: false
        )
        current = updated
        appearance.refresh()
        #expect(appearance.icon === old)
        appearance.sourcesChanged()
        #expect(appearance.icon === updated)
    }

    @Test func inputIconKeepsATwoToneBadgeWithClearMargins() throws {
        // A dark badge with light lettering inside a transparent margin, as some input methods draw.
        let bitmap = try #require(NSBitmapImageRep(data: png(transparent: true)))
        var dark = [30, 30, 30, 255]
        var light = [240, 240, 240, 255]
        for y in 4..<28 {
            for x in 8..<56 { bitmap.setPixel(&dark, atX: x, y: y) }
        }
        for y in 12..<20 {
            for x in 20..<44 { bitmap.setPixel(&light, atX: x, y: y) }
        }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(!InputSourceAppearance.isTemplateCompatible(try #require(NSImage(data: data))))
    }

    @Test func inputIconReadsOnlyLocalFiles() throws {
        #expect(InputSourceAppearance.loadIcon(at: try #require(URL(string: "https://example.com/input.png"))) == nil)
    }

    @Test func inputMenuFollowsSwitchedSources() throws {
        let first = try #require(NSImage(data: png()))
        let second = try #require(NSImage(data: png()))
        var loads = [String]()
        var selection: InputSourceAppearance.Selection? = .init(id: "first", name: "First") {
            loads.append("first")
            return first
        }
        let appearance = InputSourceAppearance(currentSelection: { selection }, observesSystem: false)
        #expect(appearance.name == "First")
        #expect(appearance.icon === first)

        selection = .init(id: "second", name: "Second") {
            loads.append("second")
            return second
        }
        appearance.refresh()
        #expect(appearance.name == "Second")
        #expect(appearance.icon === second)

        selection = .init(id: "first", name: "First") {
            loads.append("first")
            return first
        }
        appearance.refresh()
        #expect(appearance.name == "First")
        #expect(appearance.icon === first)
        // Switching back reuses the icon instead of reading it again.
        #expect(loads == ["first", "second"])
    }

    @Test func inputMenuResetsWhenTheSourceDisappears() throws {
        let image = try #require(NSImage(data: png()))
        var selection: InputSourceAppearance.Selection? = .init(id: "source", name: "Source") { image }
        let appearance = InputSourceAppearance(currentSelection: { selection }, observesSystem: false)
        #expect(appearance.icon === image)

        selection = nil
        appearance.refresh()
        #expect(appearance.name.isEmpty)
        #expect(appearance.icon !== image)
        #expect(appearance.icon.isTemplate)
    }

    @Test func inputMenuFallsBackWhenTheSourceHasNoIcon() {
        let appearance = InputSourceAppearance(
            currentSelection: { .init(id: "source", name: "Source") { nil } },
            observesSystem: false
        )
        #expect(appearance.name == "Source")
        #expect(appearance.icon.isTemplate)
    }

    private func png(transparent: Bool = false, width: Int = 64, height: Int = 32) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        var pixel: [Int] = transparent ? [0, 0, 0, 0] : [255, 0, 0, 255]
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setPixel(&pixel, atX: x, y: y)
            }
        }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
