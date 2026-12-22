import AppKit
import Foundation

struct AppChoice: Identifiable, Hashable, Sendable {
    var id: String { bundle }
    let bundle: String
    let name: String
}

enum AppCatalog {
    private static let folders = [
        "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
    ]

    static func installedApps() -> [AppChoice] {
        var choices: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier, !bundle.isEmpty else {
                continue
            }
            choices[bundle] = choices[bundle] ?? (app.localizedName ?? bundle)
        }
        let fileManager = FileManager.default
        for folder in folders {
            guard let entries = try? fileManager.contentsOfDirectory(atPath: folder) else {
                continue
            }
            for entry in entries where entry.hasSuffix(".app") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(entry)
                let root = url.resolvingSymlinksInPath().path
                guard let info = AppResolver.info(of: url, within: root),
                      let bundle = info.bundle, !bundle.isEmpty
                else {
                    continue
                }
                let name = info.name ?? url.deletingPathExtension().lastPathComponent
                choices[bundle] = choices[bundle] ?? name
            }
        }
        return choices
            .map { AppChoice(bundle: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

@MainActor
enum AppIconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for bundle: String) -> NSImage? {
        if let cached = icons[bundle] {
            return cached
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundle] = icon
        return icon
    }
}
