//
//  InputSourceAppearanceTests.swift
//  Ice
//

import AppKit
import Carbon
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

    @Test func inputMenuUsesTheSelectedInputSourceWhenAvailable() throws {
        // Headless CI may not have a selected keyboard input source.
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        let item = try #require(MenuBarItem(id: "bundle:com.apple.TextInputMenuAgent", name: "TextInputMenuAgent"))
        if let pointer = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) {
            let name = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
            #expect(ItemAppearance.name(for: item) == name)
        }
        if let pointer = TISGetInputSourceProperty(source, kTISPropertyIconImageURL) {
            let url = Unmanaged<CFURL>.fromOpaque(pointer).takeUnretainedValue() as URL
            if let expected = NSImage(contentsOf: url) {
                #expect(ItemAppearance.icon(for: item).tiffRepresentation == expected.tiffRepresentation)
            } else {
                #expect(ItemAppearance.icon(for: item).isValid)
            }
        }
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
        let appearance = InputSourceAppearance(currentSelection: { selection }, changeNotification: nil)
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
        let appearance = InputSourceAppearance(currentSelection: { selection }, changeNotification: nil)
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
            changeNotification: nil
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
