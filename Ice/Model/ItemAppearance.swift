//
//  ItemAppearance.swift
//  Ice
//

import AppKit
import Carbon
import Combine
import DragonKit
import Observation

/// How an item is drawn: the app's own icon and name, or a symbol and localized name for a
/// system item. macOS 27 offers no reliable per-icon image of the menu bar, so Ice shows the
/// app icon instead.
@MainActor
enum ItemAppearance {
    private static var icons = [String: NSImage]()
    private static let inputSource = InputSourceAppearance()

    static func icon(for item: MenuBarItem) -> NSImage {
        if item.bundleIdentifier == "com.apple.TextInputMenuAgent" {
            return inputSource.icon
        }
        if let cached = icons[item.id] {
            return cached
        }
        let image: NSImage
        if let bundle = item.bundleIdentifier, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: item.systemSymbol, accessibilityDescription: nil) ?? NSImage()
            image.isTemplate = true
        }
        icons[item.id] = image
        return image
    }

    /// Apple background agents whose process names mean nothing to a person.
    private static let agentNameKeys = [
        "com.apple.TextInputMenuAgent": "app.system.inputMenu",
        "com.apple.SSMenuAgent": "app.system.screenSharing",
    ]

    static func name(for item: MenuBarItem) -> String {
        if item.bundleIdentifier == "com.apple.TextInputMenuAgent", !inputSource.name.isEmpty {
            return inputSource.name
        }
        if let key = item.systemNameKey ?? item.bundleIdentifier.flatMap({ agentNameKeys[$0] }) {
            return L(key)
        }
        if !item.name.isEmpty {
            return item.name
        }
        // An app seen before Ice recorded its name (for example after an upgrade from 2.x).
        if let bundle = item.bundleIdentifier, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return item.bundleIdentifier ?? item.id
    }
}

/// The input menu is hosted by a system agent, so its icon and name follow the selected
/// input source instead of the agent's own.
@MainActor
@Observable
final class InputSourceAppearance {
    /// The selected input source, read from Text Input Sources or given by a test.
    struct Selection {
        let id: String
        let name: String
        /// Loads the source's icon. Called once per source; the result is cached.
        let loadIcon: @MainActor () -> NSImage?
    }

    private(set) var name = ""
    private(set) var icon = InputSourceAppearance.fallbackIcon()
    @ObservationIgnored private let currentSelection: @MainActor () -> Selection?
    @ObservationIgnored private var icons = [String: NSImage]()
    @ObservationIgnored private var observer: AnyCancellable?

    init(
        currentSelection: @escaping @MainActor () -> Selection? = InputSourceAppearance.systemSelection,
        changeNotification: Notification.Name? = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
    ) {
        self.currentSelection = currentSelection
        refresh()
        if let changeNotification {
            observer = DistributedNotificationCenter.default()
                .publisher(for: changeNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refresh() }
        }
    }

    /// Reads the selected source again. With no source, the name and icon go back to the
    /// generic input menu rather than keeping the last source's.
    func refresh() {
        guard let selection = currentSelection() else {
            name = ""
            icon = Self.fallbackIcon()
            return
        }
        name = selection.name
        if let cached = icons[selection.id] {
            icon = cached
            return
        }
        let resolved: NSImage
        if let image = selection.loadIcon() {
            image.isTemplate = Self.isTemplateCompatible(image)
            resolved = image
        } else {
            resolved = Self.fallbackIcon()
        }
        icons[selection.id] = resolved
        icon = resolved
    }

    static func fallbackIcon() -> NSImage {
        let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        return image
    }

    static func systemSelection() -> Selection? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        func string(_ key: CFString) -> String? {
            TISGetInputSourceProperty(source, key).map {
                Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
            }
        }
        let iconURL = TISGetInputSourceProperty(source, kTISPropertyIconImageURL).map {
            Unmanaged<CFURL>.fromOpaque($0).takeUnretainedValue() as URL
        }
        let bundleID = string(kTISPropertyBundleID)
        return Selection(
            id: string(kTISPropertyInputSourceID) ?? bundleID ?? "",
            name: string(kTISPropertyLocalizedName) ?? "",
            loadIcon: {
                if let iconURL, let image = loadIcon(at: iconURL) {
                    return image
                }
                if let pointer = TISGetInputSourceProperty(source, kTISPropertyIconRef) {
                    return NSImage(iconRef: OpaquePointer(pointer))
                }
                if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    return NSWorkspace.shared.icon(forFile: url.path)
                }
                return nil
            }
        )
    }

    /// Loads an input source's icon file. Only local files that exist are read. An input
    /// method may declare an extension that does not match its resource, so the common image
    /// extensions are tried too.
    static func loadIcon(at url: URL) -> NSImage? {
        guard url.isFileURL else { return nil }
        let candidates = [url] + ["tiff", "tif", "png", "pdf", "icns"]
            .filter { $0 != url.pathExtension.lowercased() }
            .map { url.deletingPathExtension().appendingPathExtension($0) }
        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            if let image = NSImage(contentsOf: candidate) {
                return image
            }
        }
        return nil
    }

    /// Whether an image can be drawn as a template: its visible pixels share one gray tone and
    /// transparent pixels surround them. A badge in two tones (dark with light lettering, say)
    /// keeps its own colors, since a template would flatten it to a single shape.
    static func isTemplateCompatible(_ image: NSImage) -> Bool {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                  data: nil,
                  width: 32,
                  height: 32,
                  bitsPerComponent: 8,
                  bytesPerRow: 128,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.draw(source, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        let tolerance = 20
        var hasTransparentPixels = false
        var tones = 0...0
        var hasVisiblePixels = false
        for offset in stride(from: 0, to: 32 * 32 * 4, by: 4) {
            let alpha = Int(data[offset + 3])
            if alpha <= tolerance {
                hasTransparentPixels = true
                continue
            }
            // Undo premultiplication so a soft edge reads as the same tone as the shape.
            let channels = (0..<3).map { min(255, Int(data[offset + $0]) * 255 / alpha) }
            let tone = channels.max() ?? 0
            if tone - (channels.min() ?? 0) > tolerance { return false }
            tones = hasVisiblePixels ? min(tones.lowerBound, tone)...max(tones.upperBound, tone) : tone...tone
            hasVisiblePixels = true
            if tones.upperBound - tones.lowerBound > tolerance * 2 { return false }
        }
        return hasTransparentPixels && hasVisiblePixels
    }
}
