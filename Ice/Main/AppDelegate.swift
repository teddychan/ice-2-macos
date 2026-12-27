//
//  AppDelegate.swift
//  Ice
//

import AppKit
import DragonKit
import OSLog
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // `NSApplication.delegate` is weak and Swift may release a local after its last use,
        // so keep the delegate alive for as long as the app runs.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private let model = SettingsModel()
    private lazy var menuBar = MenuBarController.live(model: model)
    private var terminationSignal: DispatchSourceSignal?
    private let updates = UpdatesManager()
    private let selection = SettingsSelection()
    private var statusItem: NSStatusItem?
    private lazy var iceBar = IceBarPanel(model: model) { [weak self] item in
        self?.pressIceBarItem(item)
    }
    #if DEBUG
    private var debugDefaultsWatch: DebugDefaultsWatch?
    private lazy var debugRoutes = DebugRouteQueue { [weak self] route in
        await self?.performDebugRoute(route)
    }
    #endif

    private lazy var settingsController = DragonSettingsWindowController(
        title: String(format: L("app.settings.windowTitle"), Constants.displayName),
        rootView: SettingsRoot(
            panes: { [model, menuBar, updates, selection] in
                SettingsPanes.panes(model: model, menuBar: menuBar, updater: updates.updater, selection: selection)
            },
            selection: selection,
            menuBar: menuBar
        )
    )

    /// Whether the app is the host of a unit test run, which needs no menu bar presence.
    private var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model.settleLanguage()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTestHost else {
            return
        }
        // Up to the first 3.4.0 test builds Settings could show the items as a list.
        UserDefaults.standard.removeObject(forKey: "MenuBarItemsDisplay")
        model.reconcileLoginItem()
        updates.showUpdatesPane = { [weak self] in self?.showSettings(pane: "updates") }
        updates.performSetup()
        installStatusItem()
        model.onHandChoice = { [weak self] in self?.iceBar.hide() }
        model.watchLaunches()
        watchTerminationSignal()
        menuBar.start()
        if !DragonPermission.accessibility().isGranted {
            showSettings(pane: "permissions")
        } else if FileStep.takeFirstLook(access: menuBar.switches.access, hidesApps: model.hidesApps) {
            // Updated from a version that needed no file: the first row says why apps show.
            showSettings(pane: GeneralPane.paneID)
        } else if !model.showInMenuBar {
            // Never trap the user: with the icon hidden, Settings is the only way back in.
            showSettings(pane: GeneralPane.paneID)
        }
        #if DEBUG
        startDebugRoutes()
        #endif
    }

    /// Quit, log out, restart and update all come through here. The switches are handed back
    /// before Ice 2 ends, because they stay as they are when it does.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        endHiding()
        return .terminateNow
    }

    /// For an end that didn't ask first.
    func applicationWillTerminate(_ notification: Notification) {
        endHiding()
    }

    /// The controller is made on first use, and the one of the app works on macOS's real files: a
    /// test host must not make it here.
    private func endHiding() {
        guard !isTestHost else {
            return
        }
        menuBar.quit()
    }

    /// The ordinary "end" signal (`kill`, `killall`), which macOS doesn't pass on by itself: hands
    /// the switches back, then ends as the signal would have.
    private func watchTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.endHiding()
            }
            signal(SIGTERM, SIG_DFL)
            kill(getpid(), SIGTERM)
        }
        source.resume()
        terminationSignal = source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings(pane: nil)
        return true
    }

    // MARK: Ice icon

    /// A click on an item in the Ice Bar, which has closed itself: opens the item's menu.
    private func pressIceBarItem(_ item: MenuBarItem) {
        menuBar.reveal(model.revealTarget(for: item))
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Per-bundle-id autosave name, so the release and debug builds keep separate slots.
        item.autosaveName = "IceIcon-\(Constants.bundleIdentifier)"
        if let button = item.button {
            button.image = model.menuBarIcon.image(displayName: Constants.displayName)
            button.target = self
            button.action = #selector(iconClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        item.isVisible = model.showInMenuBar
        statusItem = item
        model.onShowInMenuBarChange = { [weak self] in self?.showInMenuBarChanged() }
        model.onMenuBarIconChange = { [weak self] in self?.updateStatusItemIcon() }
    }

    private func updateStatusItemIcon() {
        statusItem?.button?.image = model.menuBarIcon.image(displayName: Constants.displayName)
    }

    /// Shows or hides the Ice icon to match the setting. The Ice Bar hangs off the icon, so it
    /// closes with it.
    private func showInMenuBarChanged() {
        statusItem?.isVisible = model.showInMenuBar
        menuBar.iceIconChanged()
        if !model.showInMenuBar {
            iceBar.hide()
        }
    }

    @objc private func iconClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            iceBar.hide()
            showAppMenu()
        } else {
            // macOS 27 reports the status item's window frame as zero, so the click location
            // is the best measure of where the icon is.
            iceBar.toggle(anchorX: NSEvent.mouseLocation.x)
        }
    }

    /// The profiles and the standard Dragon app items, shown from a right-click on the Ice icon.
    private func showAppMenu() {
        guard let statusItem else {
            return
        }
        let standard = DragonAppMenu.Config(
            appName: Constants.displayName,
            onAbout: { [weak self] in self?.showSettings(pane: "about") },
            onSettings: { [weak self] in self?.showSettings(pane: nil) },
            // In a debug build this only opens the Updates pane.
            onCheckForUpdates: { [weak self] in self?.updates.checkForUpdates() }
        )
        let menu = NSMenu()
        menu.items = IceMenu.items(model: model, standard: standard)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: Settings

    /// Opens Settings, on `pane` when given, otherwise on the last pane shown.
    private func showSettings(pane: String?) {
        if let pane {
            selection.paneID = pane
        }
        NSApp.activate()
        settingsController.show()
    }
}

// MARK: Ice menu

/// The menu a right-click on the Ice icon opens.
@MainActor
enum IceMenu {
    /// The profiles, if there are any, above the standard Dragon app items. Choosing a profile
    /// turns it on by hand, which closes the Ice Bar.
    static func items(model: SettingsModel, standard: DragonAppMenu.Config) -> [NSMenuItem] {
        let standardItems = DragonAppMenu.items(standard)
        guard let profiles = ProfileMenuModel(book: model.book) else {
            return standardItems
        }
        let profileItems = profiles.items.map { item in
            ProfileMenuItem(item) {
                model.choose(item.id)
            }
        }
        return [.sectionHeader(title: profiles.heading)] + profileItems + [.separator()] + standardItems
    }
}

/// A profile in the Ice menu, with a checkmark while it is on.
private final class ProfileMenuItem: NSMenuItem {
    private let onChoose: () -> Void

    init(_ item: ProfileMenuModel.Item, onChoose: @escaping () -> Void) {
        self.onChoose = onChoose
        super.init(title: item.title, action: #selector(choose), keyEquivalent: "")
        target = self
        state = item.isChecked ? .on : .off
        subtitle = item.subtitle
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func choose() { onChoose() }
}

#if DEBUG
// MARK: Debug launch routes

/// QA routes (see ``DebugLaunchRoute``), each through the code of the click it stands in for.
extension AppDelegate {
    private static let debugLogger = Logger(category: "DebugLaunchRoute")

    /// Runs the routes on the command line and in the defaults, then watches the defaults keys.
    private func startDebugRoutes() {
        var routes = DebugLaunchRoute.routes(arguments: ProcessInfo.processInfo.arguments)
        routes += DebugLaunchRoute.keys.compactMap { takeDefaultsRoute($0) }
        for route in routes {
            debugRoutes.enqueue(route)
        }
        debugDefaultsWatch = DebugDefaultsWatch { [weak self] key in
            guard let self, let route = takeDefaultsRoute(key) else {
                return
            }
            debugRoutes.enqueue(route)
        }
    }

    /// The route a defaults key asks for, removing the key so writing it again runs it again.
    /// Only the app's own domain counts: a launch argument sits in the argument domain, which
    /// can't be removed and was read already.
    private func takeDefaultsRoute(_ key: String) -> DebugLaunchRoute? {
        let defaults = UserDefaults.standard
        guard let value = defaults.persistentDomain(forName: Constants.bundleIdentifier)?[key] else {
            return nil
        }
        defaults.removeObject(forKey: key)
        return DebugLaunchRoute.route(key: key, defaultsValue: value)
    }

    /// Runs one route to its end: the Ice Bar opened, the reveal pressed, or the picked app
    /// added or refused. DebugRouteQueue starts the next one only then.
    private func performDebugRoute(_ route: DebugLaunchRoute) async {
        Self.debugLogger.notice("Debug launch route: \(String(describing: route), privacy: .public)")
        switch route {
        case .openIceBar:
            await openIceBarForDebug()
        case .reveal(let query):
            await revealForDebug(query)
        case .openMenuBarItems:
            showSettings(pane: GeneralPane.paneID)
        case .openAddApp:
            DebugAddAppRequests.shared.opensAddApp = true
            showSettings(pane: GeneralPane.paneID)
        case let .addApp(path, visibility):
            showSettings(pane: GeneralPane.paneID)
            let pick = DebugAddAppRequests.Pick(url: URL(fileURLWithPath: path), visibility: visibility)
            let taken = await DebugAddAppRequests.shared.submit(pick)
            if !taken {
                Self.debugLogger.notice("Debug add: \(path, privacy: .public) was not taken by the Add App sheet in time, so it was dropped")
            }
            // Lets a sheet that closed on Add finish closing before the next route opens one.
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Opens the Ice Bar as a click on the Ice icon does, once the menu bar has been read.
    private func openIceBarForDebug() async {
        _ = await waitForDebug { !self.model.discovered.isEmpty }
        guard !iceBar.isVisible else {
            return
        }
        iceBar.toggle(anchorX: debugIconX)
    }

    /// Opens a hidden item as a click on it in the Ice Bar does, once the Ice Bar shows it.
    private func revealForDebug(_ query: String) async {
        _ = await waitForDebug { self.debugHiddenItem(named: query) != nil }
        guard let item = debugHiddenItem(named: query) else {
            let names = model.hiddenItems.map { ItemAppearance.name(for: $0) }.joined(separator: ", ")
            Self.debugLogger.notice("Debug reveal: no hidden item \(query, privacy: .public); the Ice Bar has \(names, privacy: .public)")
            return
        }
        iceBar.hide()
        pressIceBarItem(item)
    }

    private func debugHiddenItem(named query: String) -> MenuBarItem? {
        model.hiddenItems.first {
            DebugLaunchRoute.matches(query, name: ItemAppearance.name(for: $0), bundleIdentifier: $0.bundleIdentifier)
        }
    }

    /// Where the Ice icon is, when macOS reports its window on a screen. Otherwise the right end
    /// of the screen the Ice Bar opens on: macOS 27 reports a status item's window frame as
    /// zero, so there may be no icon to anchor to. IceBarPlacement then keeps the bar's right edge
    /// its margin from the screen's, just under the menu bar.
    private var debugIconX: CGFloat {
        if let frame = statusItem?.button?.window?.frame, frame.width > 0,
           NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) {
            return frame.midX
        }
        // The screen IceBarPanel.toggle(anchorX:) picks: the pointer's, else the main one.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return screen?.frame.maxX ?? mouse.x
    }

    /// Waits up to 10 seconds for `condition`.
    private func waitForDebug(_ condition: () -> Bool) async -> Bool {
        await DebugLaunchRoute.wait(timeout: .seconds(10), until: condition)
    }
}
#endif
