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
    /// The bundle last seen drawing its icon, which the Ice Bar opens. Nil until one was seen.
    var iconBundle: String?

    /// The app and its helpers.
    func bundles(of bundle: String) -> Set<String> {
        Set(helpers).union([bundle])
    }
}

/// Whether an app may be added, or adopted as an added app's helper. Every way in (the running
/// apps list, Finder, Locate…, helpers found on disk or running) asks this one question.
enum AddedAppEligibility: Equatable, Sendable {
    case eligible
    /// Ice 2 itself, which never hides itself.
    case ice
    /// Apple's apps and the menu bar's own process, which Ice 2 leaves alone.
    case apple

    init(bundle: String) {
        if Constants.isIceBundleID(bundle) {
            self = .ice
        } else if bundle.hasPrefix("com.apple.") || MenuBarItem(id: "bundle:\(bundle)", name: "") == nil {
            self = .apple
        } else {
            self = .eligible
        }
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
///
/// Everything here touches the disk, so it runs off the main actor. Every path is resolved
/// before it is trusted, and must stay inside the app (a link that leads out of it is never
/// followed), and the walk is bounded.
enum AppResolver {
    /// The folders of an app bundle that hold helper apps.
    static let helperFolders = ["Contents/Helpers", "Contents/Library/LoginItems", "Contents/MacOS", "Contents/Applications"]

    /// How deep helpers are looked for: helpers, and their own helpers.
    static let helperDepth = 2

    /// The most entries read in one helper folder.
    static let maxEntriesPerFolder = 256

    /// The most helpers taken from one app.
    static let maxHelpers = 64

    /// The largest Info.plist read, in bytes.
    static let maxInfoSize = 1 << 20

    /// The app at `url` with its helpers: the apps nested in ``helperFolders`` and every running
    /// app inside its folder. Nil when `url` isn't an app with a bundle identifier.
    static func resolve(_ url: URL, running: [RunningApp] = []) -> ResolvedApp? {
        let url = url.standardizedFileURL
        let root = url.resolvingSymlinksInPath()
        guard let info = info(of: root, within: root.path), let bundle = info.bundle else {
            return nil
        }
        var helpers = Set<String>()
        collectHelpers(in: root, root: root.path, depth: helperDepth, into: &helpers)
        for app in running where helpers.count < maxHelpers && isInside(app.path, app: root.path) {
            helpers.insert(app.bundle)
        }
        helpers.remove(bundle)
        return ResolvedApp(
            bundle: bundle,
            name: info.name ?? url.deletingPathExtension().lastPathComponent,
            path: url.path,
            helpers: helpers.filter { AddedAppEligibility(bundle: $0) == .eligible }.sorted()
        )
    }

    /// Whether `path` lies inside the app bundle at `app`, both with every link resolved.
    static func isInside(_ path: String, app: String) -> Bool {
        let app = resolved(app)
        let path = resolved(path)
        return path.hasPrefix(app.hasSuffix("/") ? app : app + "/")
    }

    /// `path` with every link resolved: the deepest part that exists is resolved, and the rest
    /// (which can hold no link) is kept as written.
    static func resolved(_ path: String) -> String {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        var rest: [String] = []
        while url.path != "/", !FileManager.default.fileExists(atPath: url.path) {
            rest.insert(url.lastPathComponent, at: 0)
            url.deleteLastPathComponent()
        }
        return rest.reduce(url.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.path
    }

    /// Whether the app at `path` is still the app `bundle`: a different app may have replaced it.
    static func isSameApp(at path: String, bundle: String) -> Bool {
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return info(of: root, within: root.path)?.bundle == bundle
    }

    /// The outermost app bundle that holds the app at `path`, or nil for a top-level app.
    static func parentApp(of path: String) -> String? {
        let components = (path as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: false)
        guard let first = components.firstIndex(where: { $0.hasSuffix(".app") }), first < components.count - 1 else {
            return nil
        }
        return components[...first].joined(separator: "/")
    }

    /// The display name of the app at `path`, from its Info.plist, or its file name.
    static func name(of path: String) -> String {
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return info(of: root, within: root.path)?.name ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    /// An app's bundle identifier and display name from its Info.plist, read only when the
    /// plist resolves inside `root` and is a regular file of a sane size.
    static func info(of url: URL, within root: String) -> (bundle: String?, name: String?)? {
        let plist = url.appendingPathComponent("Contents/Info.plist").resolvingSymlinksInPath()
        guard
            isInside(plist.path, app: root),
            let values = try? plist.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            values.isRegularFile == true,
            let size = values.fileSize, size <= maxInfoSize,
            let data = try? Data(contentsOf: plist),
            let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return nil
        }
        let bundle = (dict["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = [dict["CFBundleDisplayName"], dict["CFBundleName"]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
        return (bundle, name)
    }

    /// The running apps inside added apps that aren't their helpers yet: added app → new helpers.
    /// An added app is looked in only while the app at its path is still that app.
    static func adoptions(running: [RunningApp], addedApps: [String: AddedApp]) -> [String: [String]] {
        var known = Set(addedApps.keys)
        for app in addedApps.values {
            known.formUnion(app.helpers)
        }
        let newcomers = running.filter { !known.contains($0.bundle) && AddedAppEligibility(bundle: $0.bundle) == .eligible }
        guard !newcomers.isEmpty else {
            return [:]
        }
        var result: [String: [String]] = [:]
        for (bundle, app) in addedApps.sorted(by: { $0.key < $1.key }) where isSameApp(at: app.path, bundle: bundle) {
            let root = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
            for newcomer in newcomers where !known.contains(newcomer.bundle) && isInside(newcomer.path, app: root) {
                result[bundle, default: []].append(newcomer.bundle)
                known.insert(newcomer.bundle)
            }
        }
        return result
    }

    /// Adds the bundle identifiers of the apps nested in `url`'s helper folders, `depth` levels
    /// down, to `found`. A folder or app that resolves outside `root` is skipped.
    private static func collectHelpers(in url: URL, root: String, depth: Int, into found: inout Set<String>) {
        guard depth > 0 else {
            return
        }
        for folder in helperFolders {
            let directory = url.appendingPathComponent(folder).resolvingSymlinksInPath()
            guard
                isInside(directory.path, app: root),
                let entries = FileManager.default.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants, .skipsHiddenFiles]
                )
            else {
                continue
            }
            var read = 0
            while let entry = entries.nextObject() as? URL, read < maxEntriesPerFolder, found.count < maxHelpers {
                read += 1
                guard entry.pathExtension == "app" else {
                    continue
                }
                let helper = entry.resolvingSymlinksInPath()
                guard isInside(helper.path, app: root) else {
                    continue
                }
                if let bundle = info(of: helper, within: root)?.bundle {
                    found.insert(bundle)
                }
                collectHelpers(in: helper, root: root, depth: depth - 1, into: &found)
            }
        }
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

    /// The running apps the sheet lists: every app except Apple's and the ones already added
    /// (or part of one), one row per bundle. Apps Ice has seen with a menu bar icon come first,
    /// then apps with no Dock icon, then the rest, each by name. `parentName` reads the disk,
    /// so this runs off the main actor.
    static func list(
        running: [RunningApp],
        seenWithIcon: Set<String>,
        added: Set<String>,
        parentName: (String) -> String? = { path in AppResolver.parentApp(of: path).map(AppResolver.name(of:)) }
    ) -> [AddAppCandidate] {
        var seen = Set<String>()
        let apps = running.filter { app in
            AddedAppEligibility(bundle: app.bundle) != .apple && !added.contains(app.bundle) && seen.insert(app.bundle).inserted
        }
        func rank(_ app: RunningApp) -> Int {
            if seenWithIcon.contains(app.bundle) {
                return 0
            }
            return app.hasDockIcon ? 2 : 1
        }
        return apps
            .sorted { lhs, rhs in
                let (left, right) = (rank(lhs), rank(rhs))
                return left != right ? left < right : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map { AddAppCandidate(app: $0, parentName: parentName($0.path), isIce: AddedAppEligibility(bundle: $0.bundle) == .ice) }
    }
}

// MARK: Settings

extension IceSettings {
    /// Each added app's helper → the added app.
    var helperOwners: [String: String] {
        var owners: [String: String] = [:]
        for (bundle, app) in addedApps.sorted(by: { $0.key < $1.key }) {
            for helper in app.helpers where addedApps[helper] == nil && owners[helper] == nil {
                owners[helper] = bundle
            }
        }
        return owners
    }

    /// The added app `id` names, if it names one.
    func addedApp(for id: String) -> AddedApp? {
        MenuBarItem(id: id, name: "")?.bundleIdentifier.flatMap { addedApps[$0] }
    }

    /// The bundles behind the item's row: an added app and its helpers, or the item's own.
    func bundles(of item: MenuBarItem) -> Set<String> {
        guard let bundle = item.bundleIdentifier else {
            return []
        }
        return addedApps[bundle]?.bundles(of: bundle) ?? [bundle]
    }

    /// Adds an app picked in the Add App sheet with the visibility chosen there (the default for
    /// new items doesn't apply). An app already in the order keeps its place; otherwise it takes
    /// the place of a helper Ice already ordered, or goes last. Only an eligible app (see
    /// ``AddedAppEligibility``) is added. An app that is part of an added app sets that app's
    /// choice; an added app that is one of the new app's helpers becomes part of it.
    /// `discovered` (the items on screen now) names which of its bundles draws its icon, in the
    /// same step: once the app hides, later reads can no longer see it.
    mutating func add(_ app: ResolvedApp, as visibility: ItemVisibility, discovered: [MenuBarItem] = []) {
        guard AddedAppEligibility(bundle: app.bundle) == .eligible else {
            return
        }
        if let owner = helperOwners[app.bundle] {
            setVisibility(visibility, for: "bundle:\(owner)")
            return
        }
        let id = "bundle:\(app.bundle)"
        var added = addedApps[app.bundle] ?? AddedApp(path: app.path)
        added.path = app.path
        var helpers = Set(added.helpers).union(app.helpers.filter { AddedAppEligibility(bundle: $0) == .eligible })
        // A helper added on its own before this app: it is part of this app now, with its own
        // helpers, and follows this app's choice.
        for helper in helpers.sorted() where helper != app.bundle {
            if let folded = addedApps.removeValue(forKey: helper) {
                helpers.formUnion(folded.helpers)
                added.iconBundle = added.iconBundle ?? folded.iconBundle
            }
        }
        added.helpers = helpers.subtracting([app.bundle]).sorted()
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
        recordIconBundles(discovered: discovered)
        setVisibility(visibility, for: id)
    }

    /// Points an added app at a new copy (Locate… on an "App not found" row). The same app gets
    /// its new place and helpers; another eligible app takes the old one's place and visibility.
    /// Nothing changes for an app that can't be added.
    mutating func relocate(_ bundle: String, to app: ResolvedApp, discovered: [MenuBarItem] = []) {
        guard addedApps[bundle] != nil, AddedAppEligibility(bundle: app.bundle) == .eligible else {
            return
        }
        let visibility = visibility(of: "bundle:\(bundle)")
        if app.bundle != bundle {
            if let slot = order.firstIndex(of: "bundle:\(bundle)"), !order.contains("bundle:\(app.bundle)") {
                order.insert("bundle:\(app.bundle)", at: slot)
            }
            removeAddedApp(bundle)
        }
        add(app, as: visibility, discovered: discovered)
    }

    /// Takes an added app out of the list and out of hiding (Remove). It keeps its place in the
    /// order, so if it shows an icon later it is listed where it was, and not as a new item.
    mutating func removeAddedApp(_ bundle: String) {
        guard let app = addedApps.removeValue(forKey: bundle) else {
            return
        }
        let owners = helperOwners
        for helper in app.helpers where owners[helper] == nil && addedApps[helper] == nil {
            setBaseVisibility(.show, for: "bundle:\(helper)")
        }
        setBaseVisibility(.show, for: "bundle:\(bundle)")
    }

    /// Adds helpers found by ``AppResolver/adoptions(running:addedApps:)`` to their apps, so a
    /// helper launched later (one an update installed, say) hides with its app. Returns whether
    /// any joined. `discovered` names the icon owner in the same step, as for
    /// ``add(_:as:discovered:)``.
    @discardableResult
    mutating func adopt(_ adoptions: [String: [String]], discovered: [MenuBarItem] = []) -> Bool {
        var adopted = false
        for (owner, bundles) in adoptions.sorted(by: { $0.key < $1.key }) {
            guard var app = addedApps[owner] else {
                continue
            }
            let owners = helperOwners
            let joining = bundles.filter { bundle in
                AddedAppEligibility(bundle: bundle) == .eligible && bundle != owner && !app.helpers.contains(bundle)
                    && addedApps[bundle] == nil && owners[bundle] == nil
            }
            guard !joining.isEmpty else {
                continue
            }
            app.helpers = (app.helpers + joining).sorted()
            addedApps[owner] = app
            let ids = Set(joining.map { "bundle:\($0)" })
            order.removeAll(where: ids.contains)
            syncHelpers(of: owner)
            adopted = true
        }
        if adopted {
            recordIconBundles(discovered: discovered)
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

    /// A discovered item as Settings shows it: a helper's item is its added app's. `owners` is
    /// ``helperOwners``, which takes too long to work out again for each item.
    func canonical(_ item: MenuBarItem, owners: [String: String]) -> MenuBarItem {
        guard let bundle = item.bundleIdentifier, let owner = owners[bundle] else {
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
        recordIconBundles(discovered: discovered, owners: helperOwners)
    }

    /// The same with ``helperOwners`` worked out already.
    mutating func recordIconBundles(discovered: [MenuBarItem], owners: [String: String]) {
        for bundle in discovered.compactMap(\.bundleIdentifier) {
            let owner = addedApps[bundle] != nil ? bundle : owners[bundle]
            if let owner, addedApps[owner]?.iconBundle != bundle {
                addedApps[owner]?.iconBundle = bundle
            }
        }
    }

    /// Whether any of the item's app's bundles runs: the app, or a helper of an added app.
    func isRunning(_ item: MenuBarItem, runningBundles: Set<String>) -> Bool {
        item.bundleIdentifier == nil || !bundles(of: item).isDisjoint(with: runningBundles)
    }

    /// The running bundle that draws the item's icon, or nil when none can be named. For an added
    /// app, in order: the bundle last seen drawing it; the one bundle macOS was seen dropping
    /// (that too was seen drawing it); the app itself; its one running helper. Two or more
    /// running helpers with no evidence name none: guessing would open or mark the wrong one.
    func iconOwner(of item: MenuBarItem, runningBundles: Set<String>) -> String? {
        guard let bundle = item.bundleIdentifier else {
            return nil
        }
        guard let app = addedApps[bundle] else {
            return runningBundles.contains(bundle) ? bundle : nil
        }
        let running = app.bundles(of: bundle).intersection(runningBundles)
        if let seen = app.iconBundle, running.contains(seen) {
            return seen
        }
        let learned = running.intersection(rememberedAppsMacOSHides.keys)
        if learned.count == 1 {
            return learned.first
        }
        if running.contains(bundle) {
            return bundle
        }
        return running.count == 1 ? running.first : nil
    }

    /// The item the Ice Bar opens for `item`: for an added app, the bundle that draws its icon
    /// (see ``iconOwner(of:runningBundles:)``), else the item itself.
    func revealTarget(for item: MenuBarItem, runningBundles: Set<String>) -> MenuBarItem {
        guard
            let bundle = item.bundleIdentifier,
            let owner = iconOwner(of: item, runningBundles: runningBundles),
            owner != bundle
        else {
            return item
        }
        return MenuBarItem(id: "bundle:\(owner)", name: item.name) ?? item
    }

    /// Whether macOS keys the bundle that draws the item's icon by name (see
    /// ``MacOSHiddenApps``), so the Ice Bar can't show it and says so.
    func isKeyedByName(_ item: MenuBarItem, runningBundles: Set<String>) -> Bool {
        iconOwner(of: item, runningBundles: runningBundles).map { rememberedAppsMacOSHides[$0] != nil } ?? false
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
