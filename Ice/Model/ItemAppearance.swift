//
//  ItemAppearance.swift
//  Ice
//

import AppKit
import Carbon
import Combine
import DragonKit
import Observation
import UniformTypeIdentifiers

/// How an item is drawn: the app's own icon and name, or a symbol and localized name for a
/// system item. macOS 27 offers no reliable per-icon image of the menu bar, so Ice shows the
/// app icon instead.
@MainActor
enum ItemAppearance {
    private static var icons = [String: NSImage]()
    /// Replaced by tests with a fixture source.
    static var inputSource = InputSourceAppearance()
    /// The added apps' paths the last disk check found holding the app (see
    /// `SettingsModel.checkAddedAppsOnDisk()`), so drawing an icon never probes the disk.
    static var confirmedAddedPaths = Set<String>()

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
        } else if let path = item.appPath, confirmedAddedPaths.contains(path) {
            // An added app Launch Services doesn't know, such as one in a Library folder, once a
            // check off the main actor found it there.
            image = NSWorkspace.shared.icon(forFile: path)
        } else if item.appPath != nil {
            // An added app that isn't on this Mac: not cached, so it shows once it's located.
            return NSWorkspace.shared.icon(for: .application)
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
    @ObservationIgnored private var observers = [AnyCancellable]()

    /// Pass `observesSystem: false` in tests, which call `refresh()` and `sourcesChanged()` themselves.
    init(
        currentSelection: @escaping @MainActor () -> Selection? = InputSourceAppearance.systemSelection,
        observesSystem: Bool = true
    ) {
        self.currentSelection = currentSelection
        refresh()
        guard observesSystem else { return }
        let center = DistributedNotificationCenter.default()
        observers = [
            center.publisher(for: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String))
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refresh() },
            center.publisher(for: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String))
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.sourcesChanged() },
        ]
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
        // A source whose icon fails to load is not cached, so a later switch tries it again.
        guard let image = selection.loadIcon() else {
            icon = Self.fallbackIcon()
            return
        }
        image.isTemplate = Self.isTemplateCompatible(image)
        icons[selection.id] = image
        icon = image
    }

    /// The enabled sources changed, perhaps because an input method was updated or removed, so
    /// cached icons may be stale.
    func sourcesChanged() {
        icons.removeAll()
        refresh()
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

    /// Loads an input source's icon file. Only local regular files are read, after resolving
    /// symlinks. An input method may declare an extension that does not match its resource, so
    /// the common image extensions are tried too.
    static func loadIcon(at url: URL) -> NSImage? {
        guard url.isFileURL else { return nil }
        let candidates = [url] + ["tiff", "tif", "png", "pdf", "icns"]
            .filter { $0 != url.pathExtension.lowercased() }
            .map { url.deletingPathExtension().appendingPathExtension($0) }
        for candidate in candidates.map({ $0.resolvingSymlinksInPath() }) where isRegularFile(candidate) {
            if let image = NSImage(contentsOf: candidate) {
                return image
            }
        }
        return nil
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    /// Whether an image can be drawn as a template: its visible pixels share one gray tone and
    /// transparent pixels surround them. A badge in two tones (dark with light lettering, say)
    /// keeps its own colors, since a template would flatten it to a single shape.
    static func isTemplateCompatible(_ image: NSImage) -> Bool {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        // The buffer is ours, so it outlives the context that draws into it.
        var data = [UInt8](repeating: 0, count: 32 * 32 * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 32,
                height: 32,
                bitsPerComponent: 8,
                bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return true
        }
        guard drawn else { return false }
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
