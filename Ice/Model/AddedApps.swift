//
//  AddedApps.swift
//  Ice
//

import Foundation

/// An app the user added in Settings ("Add App…"), so its menu bar icons are hidden whenever it
/// opens, also when Ice has never seen them (an app that isn't running, or an icon in the macOS
/// overflow).
///
/// Hiding needs no discovery: the assertion allows only running apps that aren't hidden (see
/// ``HidingPolicy``), so a hidden app is hidden from its first frame. An icon belongs to the
/// process that draws it, often a helper inside the app (Gemini's comes from
/// `Contents/Helpers/GeminiAppLauncher.app`), so the helpers' bundle identifiers are hidden
/// with the app: ``IceSettings`` keeps each helper's visibility equal to the app's, in
/// ``IceSettings/hidden`` itself, so the hiding code is unchanged and a build that ignores
/// ``IceSettings/addedApps`` still hides them.
struct AddedApp: Codable, Equatable, Sendable {
    /// Where the app was when added or last located, for its icon and name while it isn't
    /// running, and for the path match that adopts helpers launched later.
    var path: String
    /// The bundle identifiers of its helpers, sorted.
    var helpers: [String] = []
    /// The bundle seen drawing its icon, which the Ice Bar opens. Nil until one was seen.
    var iconBundle: String?

    /// The app and its helpers.
    func bundles(of bundle: String) -> Set<String> {
        Set(helpers).union([bundle])
    }
}

/// A running app, as the Add App sheet and the helper match see it.
struct RunningApp: Equatable, Sendable {
    var bundle: String
    /// The app bundle's path.
    var path: String
    var name: String
    var hasDockIcon: Bool = false
}

/// What Ice found in an app the user picked.
struct ResolvedApp: Equatable, Sendable {
    let bundle: String
    let name: String
    let path: String
    let helpers: [String]
}

/// Reads an app bundle on disk: its identifier and name, and the helper apps it holds.
enum AppResolver {
    /// The folders of an app bundle that hold helper apps.
    static let helperFolders = ["Contents/Helpers", "Contents/Library/LoginItems", "Contents/MacOS", "Contents/Applications"]

    /// How deep helpers are looked for: helpers, and their own helpers.
    static let helperDepth = 2

    /// The app at `url` with its helpers: the apps nested in ``helperFolders`` and every running
    /// app inside its folder. Nil when `url` isn't an app with a bundle identifier.
    static func resolve(_ url: URL, running: [RunningApp] = []) -> ResolvedApp? {
        let url = url.standardizedFileURL
        guard let info = info(of: url), let bundle = info.bundle else {
            return nil
        }
        var helpers = Set(nestedBundles(in: url, root: rootPath(url), depth: helperDepth))
        for app in running where isInside(app.path, app: url.path) {
            helpers.insert(app.bundle)
        }
        helpers.remove(bundle)
        return ResolvedApp(
            bundle: bundle,
            name: info.name ?? url.deletingPathExtension().lastPathComponent,
            path: url.path,
            helpers: helpers.filter(canBeHelper).sorted()
        )
    }

    /// Whether `path` lies inside the app bundle at `app`.
    static func isInside(_ path: String, app: String) -> Bool {
        let app = (app as NSString).standardizingPath
        let path = (path as NSString).standardizingPath
        return path.hasPrefix(app.hasSuffix("/") ? app : app + "/")
    }

    /// The outermost app bundle that holds the app at `path`, or nil for a top-level app.
    static func parentApp(of path: String) -> String? {
        let components = (path as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: false)
        guard let first = components.firstIndex(where: { $0.hasSuffix(".app") }), first < components.count - 1 else {
            return nil
        }
        return components[...first].joined(separator: "/")
    }

    /// An app's bundle identifier and display name from its Info.plist.
    static func info(of url: URL) -> (bundle: String?, name: String?)? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard
            let data = try? Data(contentsOf: plist),
            let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return nil
        }
        let bundle = (dict["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = [dict["CFBundleDisplayName"], dict["CFBundleName"]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
        return (bundle, name)
    }

    /// Ice and MenuBarAgent are never hidden, so never helpers.
    private static func canBeHelper(_ bundle: String) -> Bool {
        MenuBarItem(id: "bundle:\(bundle)", name: "") != nil
    }

    private static func rootPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    /// The bundle identifiers of the apps nested in `url`'s helper folders, `depth` levels down.
    /// A link that leads out of the app (`root`) is skipped.
    private static func nestedBundles(in url: URL, root: String, depth: Int) -> [String] {
        guard depth > 0 else {
            return []
        }
        let fileManager = FileManager.default
        var found: [String] = []
        for folder in helperFolders {
            let directory = url.appendingPathComponent(folder)
            guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
                continue
            }
            for name in names.sorted() where name.hasSuffix(".app") {
                let helper = directory.appendingPathComponent(name)
                guard isInside(helper.resolvingSymlinksInPath().path, app: root) else {
                    continue
                }
                if let bundle = info(of: helper)?.bundle {
                    found.append(bundle)
                }
                found += nestedBundles(in: helper, root: root, depth: depth - 1)
            }
        }
        return found
    }
}

/// One row of the Add App sheet's running apps list.
struct AddAppCandidate: Identifiable, Equatable, Sendable {
    var id: String { app.bundle }
    let app: RunningApp
    /// The name of the app this one is a helper of, or nil.
    let parentName: String?
    /// Ice itself: listed so its absence isn't a mystery, never selectable.
    let isIce: Bool

    /// The running apps the sheet lists: every app except Apple's and the ones already added,
    /// one row per bundle. Apps Ice has seen with a menu bar icon come first, then apps with no
    /// Dock icon, then the rest, each by name.
    static func list(
        running: [RunningApp],
        seenWithIcon: Set<String>,
        added: Set<String>,
        parentName: (String) -> String? = { path in
            AppResolver.parentApp(of: path).map { AppResolver.info(of: URL(fileURLWithPath: $0))?.name ?? URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        }
    ) -> [AddAppCandidate] {
        var seen = Set<String>()
        let apps = running.filter { app in
            !app.bundle.hasPrefix("com.apple.") && !added.contains(app.bundle) && seen.insert(app.bundle).inserted
        }
        func rank(_ app: RunningApp) -> Int {
            if seenWithIcon.contains(app.bundle) { return 0 }
            return app.hasDockIcon ? 2 : 1
        }
        return apps
            .sorted { lhs, rhs in
                let (l, r) = (rank(lhs), rank(rhs))
                return l != r ? l < r : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map { AddAppCandidate(app: $0, parentName: parentName($0.path), isIce: Constants.isIceBundleID($0.bundle)) }
    }
}

// MARK: Settings

extension IceSettings {
    /// Each added app's helper → the added app.
    var helperOwners: [String: String] {
        var owners: [String: String] = [:]
        for (bundle, app) in addedApps.sorted(by: { $0.key < $1.key }) {
            for helper in app.helpers where addedApps[helper] == nil {
                owners[helper] = bundle
            }
        }
        return owners
    }

    /// The added app `id` names, if it names one.
    func addedApp(for id: String) -> AddedApp? {
        MenuBarItem(id: id, name: "")?.bundleIdentifier.flatMap { addedApps[$0] }
    }

    /// Adds an app picked in the Add App sheet with the visibility chosen there (the default for
    /// new items doesn't apply). An app already in the order keeps its place; otherwise it takes
    /// the place of a helper Ice already ordered, or goes last. Ice itself is refused.
    mutating func add(_ app: ResolvedApp, as visibility: ItemVisibility) {
        let id = "bundle:\(app.bundle)"
        guard MenuBarItem(id: id, name: "") != nil else {
            return
        }
        var added = addedApps[app.bundle] ?? AddedApp(path: app.path)
        added.path = app.path
        added.helpers = Set(added.helpers).union(app.helpers).subtracting([app.bundle]).sorted()
        addedApps[app.bundle] = added
        names[id] = app.name
        let helperIDs = Set(added.helpers.map { "bundle:\($0)" })
        if !order.contains(id) {
            if let slot = order.firstIndex(where: helperIDs.contains) {
                order.insert(id, at: slot)
            } else {
                order.append(id)
            }
        }
        // A helper is part of the app now, never a row of its own.
        order.removeAll(where: helperIDs.contains)
        setVisibility(visibility, for: id)
    }

    /// Points an added app at a new copy (Locate… on an "App not found" row). The same app gets
    /// its new place and helpers; another app takes the old one's place and visibility.
    mutating func relocate(_ bundle: String, to app: ResolvedApp) {
        guard addedApps[bundle] != nil else {
            return
        }
        let visibility = visibility(of: "bundle:\(bundle)")
        if app.bundle != bundle {
            if let slot = order.firstIndex(of: "bundle:\(bundle)"), !order.contains("bundle:\(app.bundle)") {
                order.insert("bundle:\(app.bundle)", at: slot)
            }
            removeAddedApp(bundle)
        }
        add(app, as: visibility)
    }

    /// Takes an added app out of the list and out of hiding (Remove). It keeps its place in the
    /// order, so if it shows an icon later it is listed where it was, and not as a new item.
    mutating func removeAddedApp(_ bundle: String) {
        guard let app = addedApps.removeValue(forKey: bundle) else {
            return
        }
        for helper in app.helpers where helperOwners[helper] == nil && addedApps[helper] == nil {
            setBaseVisibility(.show, for: "bundle:\(helper)")
        }
        setBaseVisibility(.show, for: "bundle:\(bundle)")
    }

    /// Adds every running app inside an added app's folder to that app's helpers, so a helper
    /// launched later (one an update installed, say) hides with it. Returns whether any joined.
    @discardableResult
    mutating func adoptHelpers(running: [RunningApp]) -> Bool {
        var adopted = false
        let owners = helperOwners
        for app in running where addedApps[app.bundle] == nil && owners[app.bundle] == nil {
            guard
                MenuBarItem(id: "bundle:\(app.bundle)", name: "") != nil,
                let owner = addedApps.keys.sorted().first(where: { AppResolver.isInside(app.path, app: addedApps[$0]!.path) })
            else {
                continue
            }
            addedApps[owner]!.helpers = (addedApps[owner]!.helpers + [app.bundle]).sorted()
            order.removeAll { $0 == "bundle:\(app.bundle)" }
            syncHelpers(of: owner)
            adopted = true
        }
        return adopted
    }

    /// Brings every helper's visibility in line with its app's, for settings an older build
    /// changed (it shows or hides the app alone).
    mutating func syncAddedApps() {
        for bundle in addedApps.keys.sorted() {
            syncHelpers(of: bundle)
        }
    }

    /// Sets the helpers of the added app `bundle` to the app's visibility.
    mutating func syncHelpers(of bundle: String) {
        guard let app = addedApps[bundle] else {
            return
        }
        let visibility = visibility(of: "bundle:\(bundle)")
        for helper in app.helpers where addedApps[helper] == nil {
            setBaseVisibility(visibility, for: "bundle:\(helper)")
        }
    }

    /// A discovered item as Settings shows it: a helper's item is its added app's.
    func canonical(_ item: MenuBarItem) -> MenuBarItem {
        guard let bundle = item.bundleIdentifier, let owner = helperOwners[bundle] else {
            return withAddedPath(item)
        }
        return withAddedPath(MenuBarItem(id: "bundle:\(owner)", name: names["bundle:\(owner)"] ?? item.name) ?? item)
    }

    /// The item with its added app's path, so it has an icon and name while the app isn't running.
    func withAddedPath(_ item: MenuBarItem) -> MenuBarItem {
        guard let app = addedApp(for: item.id) else {
            return item
        }
        var item = item
        item.appPath = app.path
        return item
    }

    /// Records which of an added app's bundles drew an icon in a read, for the Ice Bar to open.
    mutating func recordIconBundles(discovered: [MenuBarItem]) {
        let owners = helperOwners
        for bundle in discovered.compactMap(\.bundleIdentifier) {
            let owner = addedApps[bundle] != nil ? bundle : owners[bundle]
            if let owner, addedApps[owner]?.iconBundle != bundle {
                addedApps[owner]?.iconBundle = bundle
            }
        }
    }

    /// Whether any of the item's app's bundles runs: the app, or a helper of an added app.
    func isRunning(_ item: MenuBarItem, runningBundles: Set<String>) -> Bool {
        guard let bundle = item.bundleIdentifier else {
            return true
        }
        return !(addedApps[bundle]?.bundles(of: bundle) ?? [bundle]).isDisjoint(with: runningBundles)
    }

    /// The item the Ice Bar opens for `item`: for an added app, the running bundle that draws
    /// its icon (the one last seen doing so, else a running helper, else the app).
    func revealTarget(for item: MenuBarItem, runningBundles: Set<String>) -> MenuBarItem {
        guard let bundle = item.bundleIdentifier, let app = addedApps[bundle] else {
            return item
        }
        let running = app.bundles(of: bundle).intersection(runningBundles)
        let target = app.iconBundle.flatMap { running.contains($0) ? $0 : nil }
            ?? running.subtracting([bundle]).sorted().first
            ?? bundle
        return target == bundle ? item : MenuBarItem(id: "bundle:\(target)", name: item.name) ?? item
    }

    /// Whether macOS keys the item's app by name (see ``MacOSHiddenApps``), so the Ice Bar can't
    /// show it and says so.
    func isKeyedByName(_ item: MenuBarItem) -> Bool {
        guard let bundle = item.bundleIdentifier else {
            return false
        }
        let bundles = addedApps[bundle]?.bundles(of: bundle) ?? [bundle]
        return !bundles.isDisjoint(with: rememberedAppsMacOSHides.keys)
    }

    /// Changes one id's visibility without touching an added app's helpers.
    mutating func setBaseVisibility(_ visibility: ItemVisibility, for id: String) {
        switch visibility {
        case .show:
            hidden.remove(id)
            invisible.remove(id)
        case .hide:
            hidden.insert(id)
            invisible.remove(id)
        case .invisible:
            hidden.insert(id)
            invisible.insert(id)
        }
    }
}

extension IceSettings {
    /// Every Show, Hide and Invisible choice: an added app's helpers follow the app.
    mutating func setVisibility(_ visibility: ItemVisibility, for id: String) {
        setBaseVisibility(visibility, for: id)
        if let bundle = MenuBarItem(id: id, name: "")?.bundleIdentifier, addedApps[bundle] != nil {
            syncHelpers(of: bundle)
        }
    }
}
