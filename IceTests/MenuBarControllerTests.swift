//
//  MenuBarControllerTests.swift
//  IceTests
//

import AppKit
import OSLog
import Testing
@testable import Ice_2

/// A model, a made-up Mac and a controller on them, in a scratch suite.
@MainActor
private final class Bench {
    let suite: String
    let model: SettingsModel
    let mac = FakeMac()
    let agent: FakeMenuBarAgent
    let controller: MenuBarController

    static let bluetooth = MenuBarItem(id: "system:1", name: "Bluetooth")!
    static let battery = MenuBarItem(id: "system:0", name: "Battery")!
    static let notes = MenuBarItem(id: "bundle:com.example.notes", name: "Notes")!
    static let chat = MenuBarItem(id: "bundle:com.example.chat", name: "Chat")!
    static let radio = MenuBarItem(id: "bundle:com.example.radio", name: "Radio")!

    /// `hiding` is set to Hide before the controller exists. The controller isn't started.
    init(
        hiding: [MenuBarItem] = [Bench.bluetooth],
        settle: Duration = .zero,
        adjust: (inout MenuBarAgentClient) -> Void = { _ in },
        prepare: (FakeMac) -> Void = { _ in }
    ) {
        suite = ScratchDefaults.make(label: "MenuBar").suite
        model = SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!)
        for item in hiding {
            model.setHidden(true, for: item)
        }
        mac.noteSuite = suite
        prepare(mac)
        agent = FakeMenuBarAgent()
        var client = agent.client(settle: settle)
        adjust(&client)
        controller = mac.controller(model: model, client: client)
    }

    /// Another copy of Ice 2 on the same Mac and settings, as after a relaunch.
    func relaunched() -> MenuBarController {
        mac.controller(
            model: SettingsModel(suiteName: suite, legacyDefaults: UserDefaults(suiteName: suite)!), client: agent.client()
        )
    }

    /// Starts and waits for the first settled look, so nothing is under way.
    func start() async {
        controller.start()
        await quiet()
    }

    /// A refresh of its own: while a read is under way, ``MenuBarController/refresh()`` does nothing.
    func refreshAfterOthers() async {
        await waitUntil { !controller.isRefreshingForTesting }
        await controller.refresh()
    }

    /// Waits until no read is under way and none is still to come but the 15 s timer's.
    func quiet() async {
        await waitUntil { controller.isIdleForTesting }
    }

    /// The user drags an icon with Command; `change` is what the menu bar has afterwards.
    func drag(_ change: () -> Void) async {
        agent.notice(.dragBegan)
        change()
        agent.notice(.dragEnded(movedInMenuBar: true))
        await quiet()
    }

    /// The order of the profile that is on.
    var shownOrder: [String] {
        model.settings.order.filter { $0.hasPrefix("bundle:") && !model.settings.hidden.contains($0) }
    }

    func end() {
        agent.releaseReads()
        controller.quit()
        ScratchDefaults.destroy(suite)
    }
}

/// When switches are turned (K4), and every event of the spec's table (A3).
@MainActor
struct MenuBarControllerSwitchTests {
    @Test func launchHidesAtOnceWithoutWaitingForARead() {
        let bench = Bench()
        defer { bench.end() }
        bench.controller.start()
        #expect(bench.mac.hidesBluetooth)
        #expect(bench.agent.reads == 0)
    }

    @Test func aChoiceIsAppliedAtOnceAndAChoiceOfInvisibleChangesNothing() async {
        let bench = Bench(hiding: [])
        defer { bench.end() }
        bench.mac.bluetooth = 18
        await bench.start()
        #expect(bench.mac.writes.isEmpty)
        bench.model.setVisibility(.hide, for: Bench.bluetooth)
        #expect(bench.mac.hidesBluetooth)
        bench.model.setVisibility(.invisible, for: Bench.bluetooth)
        #expect(bench.mac.writes == ["Bluetooth=8"])
        bench.model.setVisibility(.show, for: Bench.bluetooth)
        #expect(bench.mac.bluetooth == 18, "the value it had")
    }

    /// K5, H1: one write of the list, whatever changed in it.
    @Test func aChangeOfProfileIsOneWriteOfTheAppList() async throws {
        let bench = Bench(hiding: [Bench.notes, Bench.chat]) { $0.allowSwitches(["com.example.notes", "com.example.chat", "com.example.radio"]) }
        defer { bench.end() }
        await bench.start()
        #expect(bench.mac.writes == ["apps"])
        var draft = ProfileDraft(newIn: bench.model.book, rows: bench.model.listedItems)
        draft.name = "Work"
        let work = try #require(bench.model.save(draft))
        bench.model.choose(work)
        #expect(bench.mac.writes == ["apps"], "both hide the same")
        let normal = try #require(bench.model.book.profiles.first { $0.id != work }?.id)
        bench.model.setVisibility(.show, for: Bench.chat, in: normal)
        bench.model.setVisibility(.hide, for: Bench.radio, in: normal)
        #expect(bench.mac.writes == ["apps"], "a profile that isn't on turns nothing")

        bench.model.choose(normal)
        #expect(bench.mac.writes == ["apps", "apps"])
        #expect(bench.mac.isOn("com.example.notes") == false)
        #expect(bench.mac.isOn("com.example.chat") == true)
        #expect(bench.mac.isOn("com.example.radio") == false)
    }

    @Test func quittingHandsEverythingBackBeforeItReturns() async {
        let bench = Bench(hiding: [Bench.bluetooth, Bench.notes]) { $0.allowSwitches(["com.example.notes"]) }
        defer { bench.end() }
        await bench.start()
        #expect(bench.mac.hidesBluetooth && bench.mac.isOn("com.example.notes") == false)
        bench.controller.quit()
        #expect(bench.mac.bluetooth == nil, "not set, as it was")
        #expect(bench.mac.isOn("com.example.notes") == true)

        let writes = bench.mac.writes
        bench.controller.quit()
        bench.controller.synchronize()
        bench.model.setVisibility(.show, for: Bench.notes)
        bench.model.setVisibility(.hide, for: Bench.notes)
        await bench.controller.refresh()
        #expect(bench.mac.writes == writes, "nothing is turned after quitting")
    }

    @Test func quittingWithoutHavingStartedTurnsNothing() {
        let bench = Bench()
        defer { bench.end() }
        bench.mac.bluetooth = 8
        bench.controller.quit()
        #expect(bench.mac.writes.isEmpty)
    }

    /// The one way the app hears of sleep is that time passed. Nothing listens for it.
    @Test func sleepAndWakeTurnNothing() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        let writes = bench.mac.writes
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        await bench.controller.refresh()
        #expect(bench.mac.writes == writes)
        #expect(bench.mac.hidesBluetooth)
    }

    @Test func aMenuBarThatCantBeReadChangesNothing() async {
        let bench = Bench()
        defer { bench.end() }
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(["bundle:com.example.notes"])])
        await bench.start()
        let writes = bench.mac.writes
        let discovered = bench.model.discovered
        #expect(!discovered.isEmpty)
        for failure in [FakeMenuBarAgent.incomplete, FakeMenuBarAgent.transient] {
            bench.agent.setSnapshots([failure])
            for _ in 0..<3 {
                await bench.controller.refresh()
            }
        }
        #expect(bench.mac.writes == writes)
        #expect(bench.mac.hidesBluetooth)
        #expect(bench.model.discovered == discovered, "the last good list stays")
        #expect(bench.controller.errorMessage == nil)
    }

    @Test func withoutAccessibilityEverythingIsHandedBackUntilItIsGivenAgain() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.isTrusted = false
        await bench.refreshAfterOthers()
        #expect(!bench.mac.hidesBluetooth)
        #expect(bench.controller.errorMessage != nil)
        let writes = bench.mac.writes
        bench.controller.synchronize()
        await bench.controller.refresh()
        #expect(bench.mac.writes == writes, "once is enough")

        bench.agent.isTrusted = true
        await bench.refreshAfterOthers()
        #expect(bench.mac.hidesBluetooth)
        #expect(bench.controller.errorMessage == nil)
    }

    /// H3: a change without Accessibility is kept, and applies when hiding resumes.
    @Test func aChoiceMadeWithoutAccessibilityAppliesLater() async {
        let bench = Bench(hiding: [])
        defer { bench.end() }
        bench.agent.isTrusted = false
        bench.controller.start()
        bench.model.setVisibility(.hide, for: Bench.bluetooth)
        #expect(bench.mac.writes.isEmpty)
        bench.agent.isTrusted = true
        await bench.refreshAfterOthers()
        #expect(bench.mac.hidesBluetooth)
    }

    @Test func aLaunchWithoutAccessibilityHandsBackWhatACrashLeft() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        // The crash: nothing hands back, and the lock ends with the process.
        bench.controller.switches.stop()
        #expect(bench.mac.hidesBluetooth)
        bench.agent.isTrusted = false
        let next = bench.relaunched()
        next.start()
        #expect(!bench.mac.hidesBluetooth)
        next.quit()
    }

    @Test func afterACrashTheNextLaunchGoesOnAndQuittingBringsEverythingBack() async {
        let bench = Bench { $0.bluetooth = 2 }
        defer { bench.end() }
        await bench.start()
        bench.controller.switches.stop()
        let next = bench.relaunched()
        next.start()
        #expect(bench.mac.hidesBluetooth)
        #expect(!next.switches.recordNeedsAnswer)
        next.quit()
        #expect(bench.mac.bluetooth == 2)
    }

    /// Restore opens the new copy before the old one quits.
    @Test func aSecondCopyWaitsUntilTheFirstHasHandedBack() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        let writes = bench.mac.writes
        let next = bench.relaunched()
        next.start()
        await next.refresh()
        #expect(next.switches.otherCopyRunning)
        #expect(bench.mac.writes == writes)

        bench.controller.quit()
        #expect(!bench.mac.hidesBluetooth)
        await next.refresh()
        #expect(!next.switches.otherCopyRunning)
        #expect(bench.mac.hidesBluetooth)
        next.quit()
        #expect(!bench.mac.hidesBluetooth)
    }

    @Test func givingAccessToTheFileHidesTheAppsAtOnce() async {
        let bench = Bench(hiding: [Bench.notes])
        defer { bench.end() }
        await bench.start()
        #expect(bench.controller.switches.access == .notChosen)
        #expect(bench.mac.writes.isEmpty)
        bench.mac.set("com.example.notes", true)
        #expect(!bench.controller.chooseSwitchFile(URL(fileURLWithPath: "/tmp/other")))
        #expect(bench.mac.writes.isEmpty)
        #expect(bench.controller.chooseSwitchFile(bench.mac.store.folder(.switches)))
        #expect(bench.mac.isOn("com.example.notes") == false)
    }

    @Test func anAppThatGetsASwitchLaterIsHiddenThen() async {
        let bench = Bench(hiding: [Bench.notes]) { $0.allowSwitches(["com.example.chat"]) }
        defer { bench.end() }
        await bench.start()
        #expect(bench.mac.writes.isEmpty)
        #expect(bench.controller.switches.notes[Bench.notes.id] == .noSwitch)
        bench.mac.set("com.example.notes", true)
        await bench.controller.refresh()
        #expect(bench.mac.isOn("com.example.notes") == false)
        #expect(bench.mac.writes == ["apps"])
    }

    /// K7: no loop, and the next launch hides it again.
    @Test func aSwitchTurnedOnFromOutsideStaysOnUntilHideAgainOrTheNextLaunch() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        bench.mac.bluetooth = 2
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        for _ in 0..<3 {
            await bench.controller.refresh()
        }
        #expect(bench.mac.bluetooth == 2)
        #expect(bench.controller.switches.notes[Bench.bluetooth.id] == .showing)
        #expect(bench.model.isHidden(Bench.bluetooth), "the choice stays")
        bench.controller.hideAgain(Bench.bluetooth)
        #expect(bench.mac.hidesBluetooth)

        bench.mac.bluetooth = 2
        await bench.controller.refresh()
        #expect(bench.mac.bluetooth == 2)
        bench.controller.quit()
        let next = bench.relaunched()
        next.start()
        #expect(bench.mac.hidesBluetooth)
        next.quit()
    }

    /// K5: a sheet that shows several items is one write, too.
    @Test func showingSeveralItemsInTheSheetIsOneWrite() async throws {
        let bench = Bench(hiding: [Bench.notes, Bench.chat]) { $0.allowSwitches(["com.example.notes", "com.example.chat"]) }
        defer { bench.end() }
        await bench.start()
        let active = bench.model.book.active
        var draft = try #require(ProfileDraft(editing: active, in: bench.model.book, rows: bench.model.listedItems(in: active)))
        draft.setVisibility(.show, for: Bench.notes.id)
        draft.setVisibility(.show, for: Bench.chat.id)
        _ = bench.model.save(draft)
        #expect(bench.mac.writes == ["apps", "apps"])
        #expect(bench.mac.isOn("com.example.notes") == true && bench.mac.isOn("com.example.chat") == true)
    }

    /// K2, H4.
    @Test func onlyAShowByHandTurnsOnWhatTheUserTurnedOff() async throws {
        let bench = Bench { $0.bluetooth = 8 }
        defer { bench.end() }
        await bench.start()
        #expect(bench.mac.writes.isEmpty)
        var draft = ProfileDraft(newIn: bench.model.book, rows: bench.model.listedItems)
        draft.name = "Work"
        let work = try #require(bench.model.save(draft))
        bench.model.setVisibility(.show, for: Bench.bluetooth, in: work)
        bench.model.choose(work)
        #expect(bench.mac.hidesBluetooth, "a profile's Show doesn't")

        bench.model.setVisibility(.hide, for: Bench.bluetooth)
        bench.model.setVisibility(.show, for: Bench.bluetooth)
        #expect(!bench.mac.hidesBluetooth)
    }

    @Test func turnOnForAnItemThatIsOffInSystemSettings() async {
        let bench = Bench(hiding: []) { $0.bluetooth = 8 }
        defer { bench.end() }
        await bench.start()
        bench.controller.turnOn(Bench.bluetooth)
        #expect(!bench.mac.hidesBluetooth)
    }

    /// A row stays listed until a read shows its icon, and the read comes by itself.
    @Test func anItemSetToShowKeepsItsRowUntilItsIconIsBack() async {
        let bench = Bench(hiding: [Bench.battery, Bench.bluetooth])
        defer { bench.end() }
        bench.model.update(discovered: [])
        await bench.start()
        let before = bench.model.listedItems.map(\.id)
        #expect(before.contains(Bench.bluetooth.id))
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        let reads = bench.agent.reads
        bench.model.setHidden(false, for: Bench.bluetooth)
        #expect(bench.model.listedItems.map(\.id) == before, "the row stays at once, in place")
        #expect(bench.model.hasPendingShown)
        await waitUntil { !bench.model.hasPendingShown }
        #expect(bench.agent.reads > reads, "a read followed, not the 15 s timer's")
        #expect(bench.model.listedItems.map(\.id) == before)
    }

    @Test func aReadBeforeTheIconsHaveSettledSettlesNoRow() async {
        let bench = Bench(settle: .milliseconds(400))
        defer { bench.end() }
        await bench.start()
        await waitUntil { bench.controller.isSettled }
        bench.model.setHidden(false, for: Bench.bluetooth)
        await bench.controller.refresh()
        if !bench.controller.isSettled {
            #expect(bench.model.hasPendingShown, "the icon may still be on its way")
        }
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        await waitUntil { !bench.model.hasPendingShown }
        #expect(!bench.model.hasPendingShown)
        #expect(bench.model.discovered.contains { $0.id == Bench.bluetooth.id })
    }

    /// The read after a change waits for one that is under way instead of spending its tries.
    @Test func aReadInFlightDoesNotUseUpTheFollowUp() async throws {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.holdReads()
        let slow = Task { await bench.controller.refresh() }
        await waitUntil { bench.agent.hasReadsWaiting }
        bench.model.setHidden(false, for: Bench.bluetooth)
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        try await Task.sleep(for: .milliseconds(500))
        #expect(bench.model.hasPendingShown, "the read began before the change")
        bench.agent.releaseReads()
        await waitUntil { !bench.model.hasPendingShown }
        #expect(!bench.model.hasPendingShown)
        #expect(bench.model.discovered.contains { $0.id == Bench.bluetooth.id })
        await slow.value
    }

    /// The looks after a change are bounded, also on a screen where every read fails.
    @Test func theFollowUpIsBoundedAndStopsAtQuit() async throws {
        let bench = Bench()
        defer { bench.end() }
        bench.agent.setSnapshots([FakeMenuBarAgent.incomplete])
        await bench.start()
        // The read at launch, the one for the running apps, and the follow-up's.
        #expect(bench.agent.reads <= 2 + MenuBarController.maxRechecks)
        bench.model.setHidden(false, for: Bench.bluetooth)
        bench.controller.quit()
        let reads = bench.agent.reads
        try await Task.sleep(for: .milliseconds(300))
        #expect(bench.agent.reads == reads, "no read after quit")
    }

    @Test func aReadThatEndsAfterQuitChangesNothing() async {
        let bench = Bench()
        defer { bench.end() }
        bench.agent.holdReads()
        bench.controller.start()
        await waitUntil { bench.agent.hasReadsWaiting }
        bench.controller.quit()
        let writes = bench.mac.writes
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        bench.agent.releaseReads()
        await bench.quiet()
        #expect(bench.mac.writes == writes)
        #expect(!bench.model.hasDiscovered)
    }

    // MARK: A menu bar that stopped following

    /// Only the click restarts macOS's process; the next read is a new one.
    @Test func aMenuBarThatIsStuckIsRestartedOnlyByTheClickAndReadAgain() async {
        let bench = Bench(settle: .milliseconds(20))
        defer { bench.end() }
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        await bench.start()
        // Shown, and off: the icon doesn't follow.
        for _ in 0..<3 {
            await bench.controller.refresh()
        }
        #expect(bench.mac.restarts == 0)
        let reads = bench.agent.reads
        #expect(bench.controller.refreshMenuBar())
        #expect(bench.mac.restarts == 1)
        await bench.quiet()
        #expect(bench.agent.reads > reads)
        #expect(bench.mac.writes == ["Bluetooth=8"], "no switch is turned for it")
        #expect(!bench.controller.refreshMenuBar(), "not again right away")
        #expect(bench.mac.restarts == 1)
    }

    // MARK: Uninstall

    @Test func uninstallHandsBackFirstAndCancelHidesAgain() async {
        let bench = Bench()
        defer { bench.end() }
        await bench.start()
        #expect(bench.controller.handBackForUninstall().isEmpty)
        #expect(!bench.mac.hidesBluetooth)
        bench.controller.synchronize()
        await bench.controller.refresh()
        bench.controller.reveal(Bench.bluetooth)
        #expect(!bench.mac.hidesBluetooth, "nothing hides meanwhile")
        bench.controller.resumeHiding()
        #expect(bench.mac.hidesBluetooth)
        #expect(bench.controller.handBackForUninstall().isEmpty)
        #expect(!bench.mac.hidesBluetooth)
    }

    @Test func uninstallNamesWhatCantBeHandedBackAndGoesOnOnceItCan() async {
        let bench = Bench(hiding: [Bench.notes]) { $0.allowSwitches(["com.example.notes"]) }
        defer { bench.end() }
        await bench.start()
        bench.mac.canOpen = false
        #expect(bench.controller.handBackForUninstall() == [Bench.notes.id])
        bench.controller.resumeHiding()
        #expect(bench.controller.handBackForUninstall() == [Bench.notes.id], "it can be asked again")
        bench.mac.canOpen = true
        #expect(bench.controller.chooseSwitchFile(bench.mac.store.folder(.switches)))
        #expect(bench.controller.handBackForUninstall().isEmpty)
        #expect(bench.mac.isOn("com.example.notes") == true)
    }

    @Test func uninstallAnywayWritesNothingAfterwards() async throws {
        let bench = Bench(hiding: [Bench.notes]) { $0.allowSwitches(["com.example.notes"]) }
        defer { bench.end() }
        await bench.start()
        bench.controller.prepareForDeletion()
        let writes = bench.mac.writes
        try FileManager.default.removeItem(at: bench.mac.folder)
        bench.controller.quit()
        bench.controller.synchronize()
        await bench.controller.refresh()
        #expect(bench.mac.writes == writes)
        #expect(!FileManager.default.fileExists(atPath: bench.mac.folder.path))
    }
}

/// The rows of items just set to Show, in the model alone.
@MainActor
struct PendingShownTests {
    private func model(_ suite: String) throws -> SettingsModel {
        SettingsModel(suiteName: suite, legacyDefaults: try #require(UserDefaults(suiteName: suite)))
    }

    @Test(arguments: [ItemVisibility.hide, .invisible])
    func aStaleReadDoesNotDropAnItemShownFromAConcealedState(from concealed: ItemVisibility) throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        let wifi = try #require(MenuBarItem(id: "system:6", name: ""))
        model.update(discovered: [battery, bluetooth, wifi])
        model.setVisibility(concealed, for: bluetooth)
        model.update(discovered: [battery, wifi])
        let before = model.listedItems.map(\.id)
        #expect(before == [battery.id, bluetooth.id, wifi.id])

        let staleMark = model.showMark
        model.setVisibility(.show, for: bluetooth)
        #expect(model.visibility(of: bluetooth) == .show)
        model.update(discovered: [battery, wifi], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == before, "a read from before the Show keeps the row in place")
        #expect(model.hasPendingShown)

        // Concealed again before any read confirms it: nothing waits, and the row stays.
        model.setVisibility(concealed, for: bluetooth)
        #expect(!model.hasPendingShown)
        model.update(discovered: [battery, wifi], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == before)

        // Shown once more, a read that began after the Show settles it.
        model.setVisibility(.show, for: bluetooth)
        model.update(discovered: [battery, bluetooth, wifi], readMark: model.showMark)
        #expect(!model.hasPendingShown)
        #expect(model.listedItems.map(\.id) == before)
    }

    @Test func switchingBetweenHideAndInvisibleLeavesHidingAlone() throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        let battery = try #require(MenuBarItem(id: "system:0", name: ""))
        let bluetooth = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [battery, bluetooth])
        model.setVisibility(.hide, for: battery)
        model.setVisibility(.hide, for: bluetooth)
        var changes = 0
        model.onHiddenChange = { changes += 1 }

        model.setVisibility(.invisible, for: bluetooth)
        #expect(changes == 0, "the menu bar hides the same items")
        #expect(model.hiddenItems.map(\.id) == [battery.id], "the Ice Bar leaves the invisible item out")
        #expect(!model.hasPendingShown)

        model.setVisibility(.hide, for: bluetooth)
        #expect(changes == 0)
        #expect(model.hiddenItems.map(\.id) == [battery.id, bluetooth.id])

        model.setVisibility(.invisible, for: bluetooth)
        model.setVisibility(.show, for: bluetooth)
        #expect(changes == 1)
        #expect(model.hiddenItems.map(\.id) == [battery.id])
        #expect(model.hasPendingShown)
    }

    @Test func aReadThatBeganBeforeTheShowDoesNotSettleIt() async throws {
        let (_, suite) = ScratchDefaults.make(label: "Settings")
        defer { ScratchDefaults.destroy(suite) }
        let model = try model(suite)
        let item = try #require(MenuBarItem(id: "system:1", name: ""))
        model.update(discovered: [item])
        model.setHidden(true, for: item)
        model.update(discovered: [])

        let staleMark = model.showMark
        model.setHidden(false, for: item)
        model.update(discovered: [], readMark: staleMark)
        #expect(model.listedItems.map(\.id) == [item.id])

        model.update(discovered: [], readMark: model.showMark)
        #expect(model.listedItems.isEmpty)
    }
}

/// What the order asks of macOS's file, and when (O5, O9 to O12).
@MainActor
struct MenuBarControllerOrderTests {
    private static let bundles = ["com.example.notes", "com.example.chat", "com.example.radio"]
    private static let ids = bundles.map { "bundle:\($0)" }

    /// Three apps, in the order the menu bar has.
    private func bench(hiding: [MenuBarItem] = [], allowed: Bool = true) -> Bench {
        let bench = Bench(hiding: hiding) { mac in
            mac.allowSwitches(Self.bundles)
            if allowed {
                mac.allowOrder(Self.bundles)
            }
        }
        if allowed {
            bench.agent.answer = { [bar = bench.mac.bar] in FakeMenuBarAgent.bar(bar.withLock { $0 }) }
        } else {
            bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.ids)])
        }
        return bench
    }

    private func move(_ item: String, before other: String, in bench: Bench) {
        bench.model.move(ProfileMove(profile: bench.model.book.active, item: item, place: .before(other)))
    }

    @Test func launchAndReadsNeverWriteTheOrder() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        #expect(bench.controller.order.realOrder == Self.ids)
        #expect(!bench.mac.writes.contains("order"))
    }

    @Test func aMoveByHandIsWrittenOnce() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        move(Self.ids[2], before: Self.ids[0], in: bench)
        await waitUntil { bench.controller.order.realOrder.first == Self.ids[2] }
        #expect(bench.mac.order.first == Self.bundles[2])
        await bench.quiet()
        #expect(bench.mac.writes.filter { $0 == "order" }.count == 1)
        #expect(bench.controller.order.state == .idle)
    }

    @Test func withoutTheFileAMoveWritesNothingAndHidingWorks() async {
        let bench = bench(allowed: false)
        defer { bench.end() }
        await bench.start()
        move(Self.ids[2], before: Self.ids[0], in: bench)
        bench.model.setVisibility(.hide, for: Bench.chat)
        #expect(bench.mac.isOn("com.example.chat") == false, "at once")
        await bench.quiet()
        #expect(!bench.mac.writes.contains("order"))
        #expect(bench.controller.order.state == .locked)
    }

    /// O4: the place first, then the switch.
    @Test func anIconFromHiddenGetsItsPlaceBeforeItsSwitchGoesOn() async {
        let bench = bench(hiding: [Bench.radio])
        defer { bench.end() }
        await bench.start()
        #expect(bench.mac.writes == ["apps"])
        bench.model.apply(StripsChange(
            profile: bench.model.book.active, item: Self.ids[2], place: .shown,
            move: ProfileMove(profile: bench.model.book.active, item: Self.ids[2], place: .before(Self.ids[0]))
        ))
        await waitUntil { bench.mac.isOn("com.example.radio") == true && bench.mac.writes.contains("order") }
        #expect(bench.mac.writes == ["apps", "order", "apps"])
        #expect(bench.mac.order.first == "com.example.radio")
    }

    /// Only the icon that comes gets a place; the others stay as someone moved them just before.
    @Test func anIconThatComesToShownMovesNoOther() async {
        let bench = bench(hiding: [Bench.radio])
        defer { bench.end() }
        await bench.start()
        bench.mac.allowOrder(["com.example.chat", "com.example.notes", "com.example.radio"])
        await bench.refreshAfterOthers()
        bench.model.setVisibility(.show, for: Bench.radio)
        await waitUntil { bench.mac.isOn("com.example.radio") == true }
        await bench.quiet()
        #expect(bench.mac.order.filter { $0 != "com.example.radio" } == ["com.example.chat", "com.example.notes"])
    }

    /// Teddy's report of 25 December: a Command-drag in the real menu bar is a change by hand to
    /// the profile that is on, and writes nothing.
    @Test func aMoveInTheMenuBarChangesTheProfileThatIsOn() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        let writes = bench.mac.writes
        await bench.drag { bench.mac.allowOrder(["com.example.radio", "com.example.notes", "com.example.chat"]) }
        await waitUntil { bench.shownOrder == [Self.ids[2], Self.ids[0], Self.ids[1]] }
        #expect(bench.shownOrder == [Self.ids[2], Self.ids[0], Self.ids[1]])
        await bench.quiet()
        #expect(bench.controller.order.state == .idle)
        #expect(bench.mac.writes == writes, "taking it over writes nothing")
    }

    /// The same in a bar that is too full, for the Ice icon: from the far left, behind macOS's
    /// button, to a place in sight.
    @Test func aMoveInAFullMenuBarChangesTheProfileToo() async {
        let ice = Constants.bundleIdentifier
        let bench = bench()
        defer { bench.end() }
        bench.mac.allowOrder([ice] + Self.bundles)
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: ["bundle:\(ice)", Self.ids[0]], visible: [Self.ids[1], Self.ids[2]])])
        await bench.start()
        bench.controller.takeOverOrder()
        await waitUntil { bench.model.settings.order.first == "bundle:\(ice)" }
        await bench.quiet()

        await bench.drag {
            bench.mac.allowOrder([Self.bundles[0], Self.bundles[1], ice, Self.bundles[2]])
            bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: [Self.ids[0]], visible: [Self.ids[1], "bundle:\(ice)", Self.ids[2]])])
        }
        let wanted = [Self.ids[0], Self.ids[1], "bundle:\(ice)", Self.ids[2]]
        await waitUntil { bench.shownOrder == wanted }
        #expect(bench.shownOrder == wanted)
        #expect(!bench.mac.writes.contains("order"))
    }

    /// O8: nobody moved anything, and the bar is too full to say so.
    @Test func aFullMenuBarIsNeverCalledMovedAndStillTakesAnOrder() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: [Self.ids[0], Self.ids[1]], visible: [Self.ids[2]])])
        await bench.controller.refresh()
        #expect(bench.controller.order.state == .cannotCheck && bench.controller.order.isMenuBarFull)
        #expect(bench.controller.order.realOrder == Self.ids, "folded icons by macOS's numbers, left of the others")
        #expect(bench.model.settings.order.filter(Self.ids.contains) == Self.ids)

        move(Self.ids[2], before: Self.ids[0], in: bench)
        await bench.quiet()
        await waitUntil { bench.mac.writes.contains("order") }
        #expect(bench.mac.order.first == Self.bundles[2], "it is written")
        try? await Task.sleep(for: .milliseconds(2300))
        #expect(bench.controller.order.state == .cannotCheck, "but not called a success")

        bench.agent.setSnapshots([FakeMenuBarAgent.bar([Self.ids[2], Self.ids[0], Self.ids[1]])])
        await bench.controller.refresh()
        #expect(bench.controller.order.state == .idle && !bench.controller.order.isMenuBarFull)
    }

    /// K6: a hidden icon leaves the tree or the bar; a folded one shows.
    @Test func aFoldedIconCountsAsShowing() async {
        let bench = bench(hiding: [Bench.radio])
        defer { bench.end() }
        await bench.start()
        bench.mac.set("com.example.radio", true)
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: [Self.ids[2]], visible: [Self.ids[0]])])
        await bench.controller.refresh()
        #expect(bench.controller.switches.notes[Self.ids[2]] == .showing)
    }

    /// "Allow…" works on a bar that is too full, and an Ice icon that wasn't read stays put.
    @Test(arguments: [true, false])
    func aFullMenuBarCanBeTakenOver(iceHasAPlace: Bool) async {
        let bench = bench(allowed: false)
        defer { bench.end() }
        await bench.start()
        let ice = MenuBarAgentClient.iceIconID
        if iceHasAPlace {
            move(ice, before: Self.ids[1], in: bench)
            #expect(bench.model.settings.order == [Self.ids[0], ice, Self.ids[1], Self.ids[2]])
        }
        move(Self.ids[2], before: Self.ids[0], in: bench)
        let before = bench.model.settings.order
        bench.mac.allowOrder(Self.bundles)
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: [Self.ids[1], Self.ids[0]], visible: [Self.ids[2]])])
        #expect(bench.controller.chooseOrderFile(bench.mac.store.folder(.order)))
        await waitUntil { bench.model.settings.order.filter(Self.ids.contains) == Self.ids }
        #expect(bench.model.settings.order.filter(Self.ids.contains) == Self.ids)
        let place = bench.model.settings.order.firstIndex(of: ice)
        #expect(iceHasAPlace ? place == 1 : place == nil, "behind Notes, as before: \(before) \(bench.model.settings.order)")
        #expect(!bench.mac.writes.contains("order"))
    }

    /// Moves an app in the menu bar, as a Command-drag does, and waits for what comes of it.
    private func drag(_ bundles: [String], in bench: Bench) async {
        await bench.drag { bench.mac.allowOrder(bundles) }
    }

    @Test func aMoveChangesNoOtherProfileAndNoHiddenItem() async throws {
        let bench = bench(hiding: [Bench.chat])
        defer { bench.end() }
        await bench.start()
        var draft = bench.model.newProfileDraft()
        draft.name = "Work"
        let work = try #require(bench.model.save(draft))
        let before = bench.model.book.profile(work)?.set
        await drag(["com.example.radio", "com.example.notes", "com.example.chat"], in: bench)
        #expect(bench.shownOrder == [Self.ids[2], Self.ids[0]])
        #expect(bench.model.settings.hidden == [Self.ids[1]])
        #expect(bench.model.book.profile(work)?.set == before)
    }

    /// A drag that is still going on: the two looks don't agree.
    @Test func anOrderSeenOnlyOnceIsNotTakenOver() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        let bar = [Self.ids[2], Self.ids[0], Self.ids[1]]
        bench.agent.answer = nil
        await bench.drag { bench.agent.setSnapshots([FakeMenuBarAgent.bar(bar), FakeMenuBarAgent.bar(Self.ids)]) }
        #expect(bench.agent.reads >= 3)
        #expect(bench.shownOrder == Self.ids)
    }

    /// After a launch or a login the icons come one by one.
    @Test func nothingIsTakenOverWhileIconsArrive() async {
        let bench = Bench(hiding: [], adjust: { $0.arrivalTime = .seconds(600) }) { mac in
            mac.allowSwitches(Self.bundles)
            mac.allowOrder(Self.bundles)
        }
        defer { bench.end() }
        bench.agent.answer = { [bar = bench.mac.bar] in FakeMenuBarAgent.bar(bar.withLock { $0 }) }
        bench.controller.start()
        #expect(bench.controller.chooseOrderFile(bench.mac.store.folder(.order)))
        await waitUntil { bench.shownOrder == Self.ids && bench.agent.reads > 1 }
        bench.mac.allowOrder(["com.example.radio", "com.example.notes", "com.example.chat"])
        await bench.refreshAfterOthers()
        await bench.refreshAfterOthers()
        #expect(bench.shownOrder == Self.ids)
    }

    /// An icon macOS refused to move keeps its place in the profile, also when another one is moved
    /// by hand, until the user moves it.
    @Test func anIconMacOSRefusedToMoveIsNotTakenOver() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        // The menu bar doesn't follow the write.
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.ids)])
        move(Self.ids[2], before: Self.ids[0], in: bench)
        await waitUntil { bench.controller.order.state == .didNotMove([Self.ids[2]: Self.ids[1]]) }
        await bench.refreshAfterOthers()
        await bench.refreshAfterOthers()
        await bench.quiet()
        #expect(bench.shownOrder == [Self.ids[2], Self.ids[0], Self.ids[1]])
        #expect(bench.controller.order.state == .didNotMove([Self.ids[2]: Self.ids[1]]))

        // The user drags it between the others.
        await bench.drag { bench.agent.setSnapshots([FakeMenuBarAgent.bar([Self.ids[0], Self.ids[2], Self.ids[1]])]) }
        #expect(bench.shownOrder == [Self.ids[0], Self.ids[2], Self.ids[1]])
        #expect(bench.controller.order.state == .idle)
        #expect(bench.mac.writes.filter { $0 == "order" }.count == 1)
    }

    // MARK: What is no drag

    private static let cab = [ids[2], ids[0], ids[1]]

    /// macOS puts an icon elsewhere, and nobody dragged it. That is remembered, too, so that the next
    /// drag of another icon doesn't bring it along.
    @Test func withoutADragNothingIsTakenOver() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.cab)])
        await bench.refreshAfterOthers()
        await bench.refreshAfterOthers()
        await bench.quiet()
        #expect(bench.shownOrder == Self.ids)
        // Notes goes to the right end.
        await bench.drag { bench.agent.setSnapshots([FakeMenuBarAgent.bar([Self.ids[2], Self.ids[1], Self.ids[0]])]) }
        #expect(bench.shownOrder == [Self.ids[1], Self.ids[0], Self.ids[2]])
    }

    /// A click with Command, and a drag that ended elsewhere.
    @Test func aPressThatMovedNothingIsNoDrag() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        bench.agent.notice(.dragBegan)
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.cab)])
        bench.agent.notice(.dragEnded(movedInMenuBar: false))
        await bench.quiet()
        await bench.refreshAfterOthers()
        #expect(bench.shownOrder == Self.ids)
    }

    /// Looks while the button is down see the icon on its way.
    @Test func aLookDuringTheDragDoesNotUseItUp() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        bench.agent.notice(.dragBegan)
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.cab)])
        await bench.refreshAfterOthers()
        await bench.refreshAfterOthers()
        #expect(bench.shownOrder == Self.ids)
        bench.agent.notice(.dragEnded(movedInMenuBar: true))
        await bench.quiet()
        #expect(bench.shownOrder == Self.cab)
    }

    /// In the same moment the user drags notes, radio gets a second icon at the far left, or was
    /// started again and stands there now.
    @Test(arguments: [("icons", "2"), ("pid", "77")])
    func aRowThatIsNotTheSameAnyMoreIsLeftAlone(_ key: String, _ value: String) async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        var after = FakeMenuBarAgent.bar([Self.ids[2], Self.ids[1], Self.ids[0]])
        after.rows[0][key] = value
        await bench.drag { bench.agent.setSnapshots([after]) }
        #expect(bench.shownOrder == [Self.ids[1], Self.ids[0], Self.ids[2]])
    }

    @Test func aRowThatWasAwayIsLeftAlone() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar([Self.ids[0], Self.ids[1]])])
        await bench.refreshAfterOthers()
        await bench.drag { bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.cab)]) }
        #expect(bench.shownOrder == Self.ids)
    }

    // MARK: macOS's numbers after a drag

    /// macOS moved the icon and kept its old number. Once it is folded away, that number must not
    /// undo the move, also after a restart.
    @Test func aMoveIsNotUndoneByAnOldNumber() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.agent.answer = nil
        // Chat to the left end; the table still has it second.
        let moved = [Self.ids[1], Self.ids[0], Self.ids[2]]
        await bench.drag { bench.agent.setSnapshots([FakeMenuBarAgent.bar(moved)]) }
        #expect(bench.shownOrder == moved)
        let full = FakeMenuBarAgent.fullBar(folded: [Self.ids[1], Self.ids[0]], visible: [Self.ids[2]])
        await bench.drag { bench.agent.setSnapshots([full]) }
        #expect(bench.shownOrder == moved)
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        await next.refresh()
        await waitUntil { next.isIdleForTesting }
        #expect(model.settings.order.filter(Self.ids.contains) == moved)

        // The table agrees with what is seen: folded icons count again.
        bench.mac.allowOrder([Self.bundles[1], Self.bundles[0], Self.bundles[2]])
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(moved)])
        await next.refresh()
        bench.agent.setSnapshots([full])
        await next.refresh()
        #expect(next.order.realOrder == moved)
        next.quit()
    }

    // MARK: Put Back that fails

    @Test func anOrderPutBackHalfwayIsNoMove() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        move(Self.ids[2], before: Self.ids[0], in: bench)
        await bench.quiet()
        await waitUntil { bench.mac.order.first == Self.bundles[2] && !bench.controller.order.isBusy }
        // The old numbers arrive, but one is a little off.
        bench.mac.afterOrderWrite = { $0["status:com.example.radio::Item-0"] = 201 }
        #expect(await !bench.controller.putBackOrder())
        #expect(bench.mac.order == Self.bundles)
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        await next.refresh()
        await waitUntil { next.isIdleForTesting }
        #expect(model.settings.order.filter(Self.ids.contains) == Self.cab)
        next.quit()
    }

    // MARK: Another order without a mark

    /// After a restart nobody knows any more that macOS refused to move an icon.
    @Test func anOrderThatDiffersIsSaidAfterARestartAndCanBeApplied() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        #expect(bench.controller.order.differing.isEmpty)
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.ids)])
        move(Self.ids[2], before: Self.ids[0], in: bench)
        await waitUntil { bench.controller.order.state == .didNotMove([Self.ids[2]: Self.ids[1]]) }
        await bench.quiet()
        #expect(bench.controller.order.differing.isEmpty, "the mark says it")
        bench.controller.quit()

        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        await next.refresh()
        #expect(next.order.differing == [Self.ids[2]])
        #expect(StripsNotice(state: next.order.state, isFull: false, differs: true) == .orderDiffers)
        let writes = bench.mac.writes.filter { $0 == "order" }.count
        // This time macOS follows. The numbers were right already, so they are renewed.
        bench.agent.answer = { [bar = bench.mac.bar] in FakeMenuBarAgent.bar(bar.withLock { $0 }) }
        next.applyOrder()
        await waitUntil { bench.mac.writes.filter { $0 == "order" }.count == writes + 1 && !next.order.isBusy }
        await waitUntil { next.isIdleForTesting }
        #expect(bench.mac.writes.filter { $0 == "order" }.count == writes + 1)
        #expect(next.order.differing.isEmpty && next.order.state == .idle)
        #expect(bench.mac.order.first == Self.bundles[2])
        next.quit()
    }

    /// Made while Ice 2 didn't run.
    @Test func aMoveBetweenTwoRunsIsTakenOver() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.controller.quit()
        bench.mac.allowOrder(["com.example.radio", "com.example.notes", "com.example.chat"])
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { model.settings.order.filter(Self.ids.contains) == [Self.ids[2], Self.ids[0], Self.ids[1]] }
        #expect(model.settings.order.filter(Self.ids.contains) == [Self.ids[2], Self.ids[0], Self.ids[1]])
        #expect(!bench.mac.writes.contains("order"))
        next.quit()
    }

    /// A restored backup brings another order, and nobody moved an icon: the profile keeps it.
    @Test func anOrderThatCameWithABackupIsNotOverwritten() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let restored = [Self.ids[1], Self.ids[2], Self.ids[0]]
        model.takeOrder(restored)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        await next.refresh()
        #expect(model.settings.order.filter(Self.ids.contains) == restored)
        #expect(!bench.mac.writes.contains("order"))
        next.quit()
    }

    /// Fault B of the screen test of 1655. x was hidden when Ice 2 last looked, so its place in that order
    /// is a guess. It came back with the backup right of a, and that was taken for a move of a.
    @Test(arguments: [true, false]) func aHiddenIconThatComesWithABackupIsNoMove(wasShownBefore: Bool) async {
        let bench = hidingBench("abxc", listed: "abxc")
        defer { bench.end() }
        await bench.start()
        await allowOrder("abxc", in: bench)
        if wasShownBefore {
            let x = MenuBarItem(id: "bundle:com.example.x", name: "x")!
            bench.model.setVisibility(.show, for: x)
            await waitUntil { bench.mac.isOn("com.example.x") == true }
            await bench.quiet()
            bench.model.setVisibility(.hide, for: x)
            await waitUntil { bench.mac.isOn("com.example.x") == false }
            await bench.quiet()
        }
        // Move Right on a, past b.
        await bench.refreshAfterOthers()
        move("bundle:com.example.a", before: "bundle:com.example.c", in: bench)
        await waitUntil { letters(bench.controller.order.realOrder) == "bac" }
        await bench.quiet()
        #expect(letters(bench.controller.order.realOrder) == "bac")
        let writes = bench.mac.writes.filter { $0 == "order" }.count
        bench.controller.quit()
        // macOS's number for x is right of the new one for a.
        bench.mac.allowOrder("baxc".map { "com.example.\($0)" })

        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        model.setVisibility(.show, for: MenuBarItem(id: "bundle:com.example.x", name: "x")!)
        model.takeOrder("abxc".map { "bundle:com.example.\($0)" })
        #expect(letters(model.settings.order) == "abxc")
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { bench.mac.isOn("com.example.x") == true && next.isIdleForTesting }
        await next.refresh()
        await waitUntil { next.isIdleForTesting }
        #expect(letters(next.order.realOrder) == "baxc")
        #expect(letters(model.settings.order) == "abxc", "the backup's order stays")
        #expect(!next.order.differing.isEmpty, "and the button is offered")
        #expect(bench.mac.writes.filter { $0 == "order" }.count == writes)
        // From then on a move by hand counts, also one of x.
        bench.agent.notice(.dragBegan)
        bench.mac.allowOrder("xbac".map { "com.example.\($0)" })
        bench.agent.notice(.dragEnded(movedInMenuBar: true))
        await waitUntil { next.isIdleForTesting && letters(model.settings.order) == "axbc" }
        #expect(letters(model.settings.order) == "axbc")
        next.quit()
    }

    /// Turning a profile on writes its order, and what the menu bar shows then is no move.
    @Test func switchingProfilesTakesNothingOver() async throws {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        var draft = bench.model.newProfileDraft()
        draft.name = "Work"
        draft.move(ProfileMove(profile: draft.id, item: Self.ids[2], place: .before(Self.ids[0])))
        let work = try #require(bench.model.save(draft))
        let normal = bench.model.settings.order
        bench.model.choose(work)
        await waitUntil { bench.mac.order.first == Self.bundles[2] }
        await bench.refreshAfterOthers()
        await bench.quiet()
        #expect(bench.shownOrder == [Self.ids[2], Self.ids[0], Self.ids[1]])
        #expect(bench.model.book.profile(Profile.normalID)?.set.order == normal)
        // Deleting it turns Default on, whose order the menu bar takes.
        bench.model.deleteProfile(work)
        await waitUntil { bench.mac.order == Self.bundles }
        await bench.quiet()
        #expect(bench.mac.order == Self.bundles && bench.shownOrder == Self.ids)
    }

    /// A folded icon without a number has no known place: it stays where the profile has it.
    @Test func aFoldedIconWithoutANumberKeepsItsPlace() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        move(Self.ids[0], before: Self.ids[2], in: bench)
        await bench.quiet()
        let before = bench.shownOrder
        bench.model.update(discovered: Self.ids.compactMap { MenuBarItem(id: $0, name: "") } + [MenuBarItem(id: "bundle:com.example.none", name: "None")!])
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.fullBar(folded: ["bundle:com.example.none"], visible: before)])
        await bench.refreshAfterOthers()
        await bench.refreshAfterOthers()
        await bench.quiet()
        #expect(bench.shownOrder == before + ["bundle:com.example.none"])
        #expect(!bench.controller.order.realOrder.contains("bundle:com.example.none"))
    }

    /// O10.
    @Test func aNewAppJoinsWhereMacOSPutIt() async {
        let bench = bench()
        defer { bench.end() }
        await bench.start()
        let writes = bench.mac.writes
        bench.mac.set("com.example.new", true)
        bench.mac.allowOrder(["com.example.notes", "com.example.new", "com.example.chat", "com.example.radio"])
        await bench.controller.refresh()
        #expect(bench.model.settings.order.filter { $0.hasPrefix("bundle:com.example") }
            == [Self.ids[0], "bundle:com.example.new", Self.ids[1], Self.ids[2]])
        #expect(bench.controller.order.state == .idle, "and causes no message")
        #expect(bench.mac.writes == writes)
    }

    /// Fault 2 of the screen test: the strip had the Ice icon at the right end after a relaunch, and
    /// nothing said so.
    @Test func afterARelaunchTheIceIconStandsWhereTheMenuBarHasIt() async {
        let ice = MenuBarAgentClient.iceIconID
        let bench = bench()
        defer { bench.end() }
        bench.mac.allowOrder([Self.bundles[0], Constants.bundleIdentifier, Self.bundles[1], Self.bundles[2]])
        await bench.start()
        let real = [Self.ids[0], ice, Self.ids[1], Self.ids[2]]
        #expect(bench.model.stripIDs(in: bench.model.book.active) == real)
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        #expect(model.book.profile(model.book.active)?.set.order == real, "as stored, before any look")
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        #expect(model.stripIDs(in: model.book.active) == real)
        next.quit()
    }

    /// A profile stored by 1649 or without the order has no place for the Ice icon. The strip would
    /// show it at the right end, so it joins where the menu bar has it.
    @Test func anIceIconWithoutAPlaceJoinsWhereTheMenuBarHasIt() async throws {
        let ice = MenuBarAgentClient.iceIconID
        let bench = bench()
        defer { bench.end() }
        bench.mac.allowOrder([Self.bundles[0], Constants.bundleIdentifier, Self.bundles[1], Self.bundles[2]])
        await bench.start()
        bench.controller.quit()
        let defaults = try #require(UserDefaults(suiteName: bench.suite))
        let stored = try #require(defaults.data(forKey: ProfileStorage.Part.book.rawValue))
        guard case var .book(book) = ProfileBook.read(stored), var set = book.profile(book.active)?.set else {
            Issue.record("no book")
            return
        }
        set.order.removeAll { $0 == ice }
        book.replaceSet(of: book.active, with: set)
        defaults.set(try book.encoded(), forKey: ProfileStorage.Part.book.rawValue)

        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: defaults)
        #expect(model.stripIDs(in: model.book.active).last == ice)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        await next.refresh()
        #expect(model.stripIDs(in: model.book.active) == [Self.ids[0], ice, Self.ids[1], Self.ids[2]])
        #expect(!bench.mac.writes.contains("order"))
        next.quit()
    }

    /// O11.
    @Test func allowingTheOrderMovesNothingAndTakesOverTheRealOne() async {
        let bench = bench(allowed: false)
        defer { bench.end() }
        await bench.start()
        move(Self.ids[2], before: Self.ids[0], in: bench)
        // What the menu bar has, before macOS's file is Ice 2's to change.
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(Self.ids)])
        #expect(bench.controller.chooseOrderFile(bench.mac.store.folder(.order)))
        await waitUntil { bench.model.settings.order.filter(Self.ids.contains) == Self.ids }
        #expect(bench.model.settings.order.filter(Self.ids.contains) == Self.ids)
        #expect(!bench.mac.writes.contains("order"))
    }

    // MARK: Where a hidden icon comes back

    /// Shown icons a to d and hidden ones x and y, as `order` has them, with the order allowed later.
    private func hidingBench(_ order: String, listed: String) -> Bench {
        func bundles(_ letters: String) -> [String] { letters.map { "com.example.\($0)" } }
        let bench = Bench(hiding: []) { $0.allowSwitches(bundles(order)) }
        bench.model.update(discovered: listed.map { MenuBarItem(id: "bundle:com.example.\($0)", name: "\($0)")! })
        for letter in "xy" where order.contains(letter) {
            bench.model.setVisibility(.hide, for: MenuBarItem(id: "bundle:com.example.\(letter)", name: "\(letter)")!)
        }
        bench.agent.answer = { [bar = bench.mac.bar] in FakeMenuBarAgent.bar(bar.withLock { $0 }) }
        return bench
    }

    private func letters(_ ids: [String]) -> String {
        ids.filter { $0.hasPrefix("bundle:com.example.") }.map { String($0.last!) }.joined()
    }

    private func allowOrder(_ order: String, in bench: Bench) async {
        bench.mac.allowOrder(order.map { "com.example.\($0)" })
        #expect(bench.controller.chooseOrderFile(bench.mac.store.folder(.order)))
        let defaults = UserDefaults(suiteName: bench.suite)
        await waitUntil { defaults?.object(forKey: "seenMenuBarOrder") != nil }
        await bench.quiet()
    }

    /// Hidden before the order was allowed, as for everyone who comes from 3.3.2: the list has them
    /// anywhere, and only macOS's numbers tell where they stood.
    @Test func iconsHiddenAtTheFirstTakeoverComeBackWhereTheyStood() async {
        let bench = hidingBench("abxcyd", listed: "yxdcba")
        defer { bench.end() }
        await bench.start()
        await allowOrder("abxcyd", in: bench)
        #expect(letters(bench.model.settings.order) == "abxcyd")
        #expect(!bench.mac.writes.contains("order"))
        bench.model.setVisibility(.show, for: MenuBarItem(id: "bundle:com.example.x", name: "x")!)
        await waitUntil { bench.mac.isOn("com.example.x") == true }
        await bench.quiet()
        #expect(letters(bench.controller.order.realOrder) == "abxcd")
        #expect(bench.controller.order.state == .idle)
    }

    @Test func aHiddenIconComesBackBesideItsNeighbourAfterADrag() async {
        let bench = hidingBench("abxcd", listed: "abxcd")
        defer { bench.end() }
        await bench.start()
        await allowOrder("abxcd", in: bench)
        // macOS gives the icons in sight new numbers, and x keeps its old one, now at the left end.
        await bench.drag { bench.mac.allowOrder("xbcda".map { "com.example.\($0)" }) }
        #expect(letters(bench.model.settings.order) == "bxcda")
        bench.model.setVisibility(.show, for: MenuBarItem(id: "bundle:com.example.x", name: "x")!)
        await waitUntil { bench.mac.isOn("com.example.x") == true }
        await bench.quiet()
        #expect(letters(bench.controller.order.realOrder) == "bxcda")
    }

    /// The settings 3.3.2 left, with Chat, Timer and Battery hidden. macOS has no number for Battery.
    @Test func whoComesFrom332GetsTheirHiddenIconsBackWhereTheyStood() async throws {
        let (defaults, suite) = ScratchDefaults.make(label: "From332")
        defer { ScratchDefaults.destroy(suite) }
        defaults.set(Data(Settings332Fixture.hiddenAndInvisible.utf8), forKey: "settings.v1")
        let mac = FakeMac()
        mac.noteSuite = suite
        let bundles = ["timer", "notes", "chat"].map { "com.example.\($0)" }
        mac.allowSwitches(bundles)
        let agent = FakeMenuBarAgent()
        agent.answer = { [bar = mac.bar] in FakeMenuBarAgent.bar(bar.withLock { $0 }) }
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        let controller = mac.controller(model: model, client: agent.client())
        controller.start()
        await waitUntil { controller.isIdleForTesting }
        mac.allowOrder(bundles)
        #expect(controller.chooseOrderFile(mac.store.folder(.order)))
        await waitUntil { controller.isIdleForTesting && model.settings.order.first == "bundle:com.example.timer" }
        #expect(model.settings.order.filter { $0 != MenuBarAgentClient.iceIconID }
            == ["bundle:com.example.timer", "bundle:com.example.notes", "system:6", "bundle:com.example.chat", "system:0"])
        #expect(model.settings.hidden == ["system:0", "bundle:com.example.chat", "bundle:com.example.timer"])
        #expect(!mac.writes.contains("order"))
        controller.quit()
    }

    /// macOS's numbers change the Ice Bar's order once. After that the user's order there stays, also
    /// when the order is allowed again or after a relaunch.
    @Test func theIceBarsOrderIsTakenFromTheMenuBarOnlyOnce() async {
        let bench = hidingBench("axbycd", listed: "yxabcd")
        defer { bench.end() }
        await bench.start()
        await allowOrder("axbycd", in: bench)
        #expect(letters(bench.model.settings.order) == "axbycd")
        func hidden(_ model: SettingsModel) -> String { letters(model.settings.order.filter(model.settings.hidden.contains)) }
        move("bundle:com.example.y", before: "bundle:com.example.x", in: bench)
        #expect(hidden(bench.model) == "yx")
        await bench.drag { bench.mac.allowOrder("dxabyc".map { "com.example.\($0)" }) }
        #expect(hidden(bench.model) == "yx", "after a drag")
        // There is something to put back only once Ice 2 has written an order.
        move("bundle:com.example.c", before: "bundle:com.example.a", in: bench)
        await waitUntil { bench.mac.writes.contains("order") }
        await bench.quiet()
        #expect(await bench.controller.putBackOrder())
        await allowOrder("axbycd", in: bench)
        #expect(hidden(bench.model) == "yx", "after allowing it again")
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        next.start()
        await waitUntil { next.isIdleForTesting }
        #expect(hidden(model) == "yx", "after a relaunch")
        next.quit()
    }

    /// O11, when the menu bar can't be read at that moment: nothing is written until it could.
    @Test func aTakeoverThatCouldNotReadIsMadeUpFor() async {
        let bench = bench(allowed: false)
        defer { bench.end() }
        await bench.start()
        move(Self.ids[2], before: Self.ids[0], in: bench)
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.incomplete])
        bench.mac.allowOrder(Self.bundles)
        #expect(bench.controller.chooseOrderFile(bench.mac.store.folder(.order)))
        await waitUntil { bench.agent.reads > 2 }
        // A choice by hand still hides at once, and writes no order.
        bench.model.setVisibility(.hide, for: Bench.chat)
        #expect(bench.mac.isOn("com.example.chat") == false)
        move(Self.ids[2], before: Self.ids[0], in: bench)
        await bench.quiet()
        #expect(!bench.mac.writes.contains("order"))

        // The next copy still knows.
        bench.controller.quit()
        let model = SettingsModel(suiteName: bench.suite, legacyDefaults: UserDefaults(suiteName: bench.suite)!)
        let next = bench.mac.controller(model: model, client: bench.agent.client())
        bench.agent.setSnapshots([FakeMenuBarAgent.bar([Self.ids[0], Self.ids[2]])])
        next.start()
        await waitUntil { next.isIdleForTesting }
        #expect(model.settings.order.filter { [Self.ids[0], Self.ids[2]].contains($0) } == [Self.ids[0], Self.ids[2]])
        #expect(!bench.mac.writes.contains("order"))
        #expect(next.order.state == .idle)
        // Paid: a move by hand is written again.
        model.move(ProfileMove(profile: model.book.active, item: Self.ids[2], place: .before(Self.ids[0])))
        await waitUntil { bench.mac.writes.contains("order") }
        #expect(bench.mac.writes.contains("order"))
        next.quit()
    }

    /// M3: the icon can be a helper's, whose row is the app's.
    @Test func aHelpersIconCountsAsItsAppsRow() async {
        let bench = bench()
        defer { bench.end() }
        bench.mac.helpers = ["com.example.chat.agent": "com.example.chat"]
        let bar = [Self.ids[0], "bundle:com.example.chat.agent", Self.ids[2]]
        bench.agent.answer = nil
        bench.agent.setSnapshots([FakeMenuBarAgent.bar(bar)])
        await bench.start()
        await bench.controller.refresh()
        #expect(bench.controller.order.realOrder == Self.ids)
        #expect(bench.controller.order.state == .idle, "nothing moved")
        #expect(!bench.mac.writes.contains("order"))
    }

    /// Seen in the screen test of 1657. h draws the icon of r, and both have a place in the profile, as
    /// for one that comes from 3.3.2. A move changes only r's, and the menu bar was given h's.
    @Test(arguments: [true, false]) func aHelpersIconGoesWhereItsRowWasMoved(byDrag: Bool) async {
        let bench = hidingBench("arbcd", listed: "ahbcd")
        defer { bench.end() }
        bench.mac.helpers = ["com.example.h": "com.example.r"]
        await bench.start()
        await allowOrder("ahbcd", in: bench)
        await bench.refreshAfterOthers()
        #expect(letters(bench.model.settings.order) == "arhbcd")
        #expect(letters(bench.controller.order.realOrder) == "arbcd")
        func strip() -> String { letters(bench.model.stripIDs(in: bench.model.book.active)) }

        if byDrag {
            await drag("abchd".map { "com.example.\($0)" }, in: bench)
        } else {
            move("bundle:com.example.r", before: "bundle:com.example.d", in: bench)
            await waitUntil { letters(bench.controller.order.realOrder) == "abcrd" }
            await bench.quiet()
        }
        #expect(strip() == "abcrd")
        #expect(letters(bench.controller.order.realOrder) == "abcrd")
        #expect(!bench.controller.order.differs, "the profile has the move")

        // The user moves another icon in Settings: this one stays.
        move("bundle:com.example.d", before: "bundle:com.example.a", in: bench)
        await waitUntil { letters(bench.controller.order.realOrder) == "dabcr" }
        await bench.quiet()
        #expect(letters(bench.controller.order.realOrder) == "dabcr")
        #expect(strip() == "dabcr")
        #expect(!bench.controller.order.differs)
    }

    /// An order that waits for an open item is dropped by Put Back and with Accessibility.
    @Test(arguments: ["put back", "accessibility"])
    func aWaitingOrderIsDropped(_ way: String) async {
        let bench = bench(hiding: [Bench.radio])
        defer { bench.end() }
        await bench.start()
        // One order first, so there is something to put back.
        move(Self.ids[1], before: Self.ids[0], in: bench)
        await bench.quiet()
        bench.controller.revealPress = { _ in 4242 }
        bench.controller.revealWindows = { $0 ? [RevealHold.Window(number: 77, owner: 4242, layer: 3)] : [] }
        bench.controller.reveal(Bench.radio)
        move(Self.ids[0], before: Self.ids[1], in: bench)
        if way == "put back" {
            // The engine refuses it while the item is open; the waiting order is gone either way.
            let isBack = await bench.controller.putBackOrder()
            #expect(!isBack)
        } else {
            bench.agent.isTrusted = false
            await bench.refreshAfterOthers()
            bench.agent.isTrusted = true
            await bench.refreshAfterOthers()
        }
        let writes = bench.mac.writes.filter { $0 == "order" }.count
        bench.controller.revealWindows = { _ in [] }
        await waitUntil { bench.controller.revealingForTesting == nil }
        // Another item opened and closed, which is when a waiting order would be written.
        bench.controller.reveal(Bench.radio)
        await waitUntil { bench.controller.revealingForTesting == nil }
        await bench.quiet()
        #expect(bench.mac.writes.filter { $0 == "order" }.count == writes)
    }

    /// O12.
    @Test func noOrderIsWrittenWhileAnItemIsOpenOrTheIceIconIsOff() async {
        let bench = bench(hiding: [Bench.radio])
        defer { bench.end() }
        await bench.start()
        bench.controller.revealPress = { _ in 4242 }
        bench.controller.revealWindows = { $0 ? [RevealHold.Window(number: 77, owner: 4242, layer: 3)] : [] }
        bench.controller.reveal(Bench.radio)
        move(Self.ids[1], before: Self.ids[0], in: bench)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(!bench.mac.writes.contains("order"))
        bench.controller.revealWindows = { _ in [] }
        await waitUntil { bench.mac.writes.contains("order") }
        #expect(bench.mac.writes.contains("order"), "once it has closed")
        await bench.quiet()

        let writes = bench.mac.writes.filter { $0 == "order" }.count
        bench.model.showInMenuBar = false
        bench.controller.iceIconChanged()
        #expect(bench.controller.order.state == .iceIconOff)
        move(Self.ids[0], before: Self.ids[1], in: bench)
        await bench.quiet()
        #expect(bench.mac.writes.filter { $0 == "order" }.count == writes)
    }
}

/// A read that fails for a passing reason is read again a few times and for about a second at
/// most. Whatever comes of it, no switch is turned (#266).
@MainActor
struct MenuBarControllerReadRetryTests {
    private func hiding(adjust: (inout MenuBarAgentClient) -> Void = { _ in }) async -> Bench {
        let bench = Bench(adjust: adjust)
        await bench.start()
        #expect(bench.mac.writes == ["Bluetooth=8"])
        return bench
    }

    @Test func aTransientFailureIsReadAgain() async {
        let bench = await hiding()
        defer { bench.end() }
        for _ in 0..<3 {
            let reads = bench.agent.reads
            bench.agent.setSnapshots([FakeMenuBarAgent.transient, FakeMenuBarAgent.withBluetooth])
            await bench.controller.refresh()
            #expect(bench.agent.reads == reads + 2)
            #expect(bench.model.discovered.contains { $0.id == Bench.bluetooth.id })
        }
        #expect(bench.mac.writes == ["Bluetooth=8"])
    }

    /// A locked screen fails every read: one burst, then a single read each time.
    @Test func aScreenThatFailsEveryReadGetsOneBurst() async {
        let bench = await hiding()
        defer { bench.end() }
        let reads = bench.agent.reads
        bench.agent.setSnapshots([FakeMenuBarAgent.transient])
        await bench.controller.refresh()
        #expect(bench.agent.reads == reads + 1 + MenuBarController.maxReadRetries)
        await bench.controller.refresh()
        await bench.controller.refresh()
        #expect(bench.agent.reads == reads + 3 + MenuBarController.maxReadRetries)
        // Once a read works, the next failure is a one-off again.
        bench.agent.setSnapshots([FakeMenuBarAgent.complete, FakeMenuBarAgent.transient, FakeMenuBarAgent.complete])
        await bench.controller.refresh()
        await bench.controller.refresh()
        #expect(bench.agent.reads == reads + 6 + MenuBarController.maxReadRetries)
        #expect(bench.mac.writes == ["Bluetooth=8"])
    }

    @Test func aFailureThatCannotPassIsNotRetried() async {
        let bench = await hiding()
        defer { bench.end() }
        let reads = bench.agent.reads
        bench.agent.setSnapshots([FakeMenuBarAgent.incomplete])
        await bench.controller.refresh()
        #expect(bench.agent.reads == reads + 1)
        #expect(bench.mac.writes == ["Bluetooth=8"])
    }

    /// The limit counts from the start of the first read, so one that never answers can't keep
    /// later reads from running.
    @Test(arguments: [0, 1])
    func aReadThatHangsIsGivenUpAtTheDeadline(after count: Int) async throws {
        // Long enough for the read before the one that hangs, on a busy Mac too.
        let window = Duration.seconds(3)
        let bench = await hiding { $0.readWindow = window }
        defer { bench.end() }
        let reads = bench.agent.reads
        bench.agent.setSnapshots([FakeMenuBarAgent.transient, FakeMenuBarAgent.withBluetooth])
        bench.agent.holdReads(after: count)
        let start = ContinuousClock.now
        await bench.controller.refresh()
        #expect(ContinuousClock.now - start >= window, "but not before the deadline")
        #expect(bench.agent.hasReadsWaiting, "with the read still in flight")
        #expect(bench.agent.reads == reads + 1 + count, "no time was left for a retry")
        #expect(bench.mac.writes == ["Bluetooth=8"])

        bench.agent.releaseReads()
        await waitUntil { !bench.agent.hasReadsWaiting }
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        await bench.controller.refresh()
        #expect(bench.model.discovered.contains { $0.id == Bench.bluetooth.id }, "a later read runs as usual")
    }

    /// The timeout runs on the main actor. While that is busy, a read that ends after the deadline
    /// answers first, and still must not count.
    @Test func aReadThatEndsLateFailsEvenWhenTheTimeoutIsDelayed() async {
        let isSlow = OSAllocatedUnfairLock(initialState: false)
        let isNearDeadline = OSAllocatedUnfairLock(initialState: false)
        let ended = DispatchSemaphore(value: 0)
        let bench = await hiding {
            $0.readWindow = .milliseconds(300)
            $0.snapshot = { deadline in
                guard isSlow.withLock({ $0 }) else {
                    return FakeMenuBarAgent.complete
                }
                while ContinuousClock.now < deadline - .milliseconds(50) {
                    usleep(2000)
                }
                isNearDeadline.withLock { $0 = true }
                while ContinuousClock.now < deadline + .milliseconds(5) {
                    usleep(1000)
                }
                ended.signal()
                return FakeMenuBarAgent.withBluetooth
            }
        }
        defer { bench.end() }
        isSlow.withLock { $0 = true }
        let refresh = Task { await bench.controller.refresh() }
        await waitUntil { isNearDeadline.withLock { $0 } }
        // Keeps the main actor busy until the late answer is in, and no longer: other tests share it.
        blockMainThread(until: ended)
        isSlow.withLock { $0 = false }
        await refresh.value
        #expect(!bench.model.discovered.contains { $0.id == Bench.bluetooth.id }, "the late read says nothing")
    }

    private func blockMainThread(until semaphore: DispatchSemaphore) {
        #expect(semaphore.wait(timeout: .now() + 5) == .success)
        usleep(10_000)
    }

    /// A menu bar that stays stuck must not collect one more waiting read per try.
    @Test func atMostTwoHungReadsWaitAtOnce() async {
        let bench = await hiding { $0.readWindow = .milliseconds(200) }
        defer { bench.end() }
        let reads = bench.agent.reads
        bench.agent.holdReads()
        for _ in 0..<6 {
            await bench.controller.refresh()
        }
        #expect(bench.agent.reads == reads + 2)
        #expect(bench.mac.writes == ["Bluetooth=8"])

        // Once they end, reading works again.
        bench.agent.releaseReads()
        await waitUntil { !bench.agent.hasReadsWaiting }
        bench.agent.setSnapshots([FakeMenuBarAgent.withBluetooth])
        await bench.controller.refresh()
        #expect(bench.model.discovered.contains { $0.id == Bench.bluetooth.id })
    }

    @Test func theReadGetsTheDeadlineTheControllerKeeps() async throws {
        let (deadlines, deadline) = AsyncStream.makeStream(of: ContinuousClock.Instant.self)
        #expect(MenuBarAgentClient.live.readWindow == .seconds(1), "what the app itself uses")
        #expect(MenuBarAgentClient.live.settleTime == .seconds(2), "K6")
        let bench = Bench {
            $0.readWindow = .seconds(20)
            $0.snapshot = { deadline.yield($0); return FakeMenuBarAgent.complete }
        }
        defer { bench.end() }
        let before = ContinuousClock.now
        await bench.controller.refresh()
        let given = try #require(await deadlines.first { _ in true })
        #expect(given >= before + .seconds(20) && given <= .now + .seconds(20))
    }

    /// `duringRead`: quit comes while the retry reads, else in the pause before it.
    @Test(arguments: [true, false])
    func quitDuringARetryReadsNoMore(duringRead: Bool) async throws {
        let bench = await hiding { $0.readRetryDelay = duringRead ? .milliseconds(1) : .milliseconds(600) }
        defer { bench.end() }
        let reads = bench.agent.reads
        bench.agent.setSnapshots([FakeMenuBarAgent.transient])
        if duringRead {
            bench.agent.holdReads(after: 1)
        }
        let refresh = Task { await bench.controller.refresh() }
        let started = reads + (duringRead ? 2 : 1)
        await waitUntil { bench.agent.reads == started }
        if !duringRead {
            // The first read has to answer too, for the pause to begin.
            try await Task.sleep(for: .milliseconds(200))
        }
        bench.controller.quit()
        #expect(!bench.mac.hidesBluetooth)
        bench.agent.releaseReads()
        await refresh.value
        try await Task.sleep(for: .milliseconds(150))
        #expect(bench.agent.reads == started)
        #expect(!bench.mac.hidesBluetooth)
    }
}

/// What the unified log shows of the user's apps.
@MainActor
struct MenuBarControllerLogPrivacyTests {
    @Test func appsStayOutOfTheLog() async throws {
        let start = Date()
        let secret = "secret-\(UUID().uuidString)"
        let item = try #require(MenuBarItem(id: "bundle:com.example.\(secret)", name: ""))
        let bench = Bench(hiding: [item]) { $0.press = { _, _, _, _ in 0 } } prepare: {
            $0.allowSwitches(["com.example.\(secret)"])
        }
        defer { bench.end() }
        await bench.start()
        bench.controller.reveal(item)
        // The failed press is logged once its time is up.
        await waitUntil { bench.controller.revealingForTesting == nil }
        bench.mac.canOpen = false
        bench.controller.quit()
        // The log's own text can show private values to the process that wrote them, so check
        // how each value was marked. Reading the log is slow: off the main actor.
        let formats = try await Task.detached {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            return try store.getEntries(
                at: store.position(date: start),
                matching: NSPredicate(format: "category == 'MenuBar' AND composedMessage CONTAINS %@", secret)
            ).compactMap { ($0 as? OSLogEntryWithPayload)?.formatString }
        }.value
        #expect(formats.contains { $0.contains("to open its menu") })
        #expect(formats.allSatisfy { $0.contains("private") && !$0.contains("public") }, "\(formats)")
    }
}

/// An Ice Bar click always presses the item. Its switch is on for as long as what the press opened
/// stays on screen, and then it goes back to hidden, whatever failed. These go through the real
/// press and wait, with only MenuBarAgent's press and the window list stood in for.
@MainActor
struct MenuBarControllerRevealHoldTests {
    /// Stands in for MenuBarAgent's press and the window list, and counts both.
    @MainActor
    private final class Fake {
        /// The pid that owns the pressed item.
        let owner: pid_t = 4242
        var presses = 0
        /// Reads of the windows on screen: one per poll of the wait.
        var polls = 0
        /// Whether a popover the press opened is on screen.
        var isOpen = true

        /// The controller keeps the fake: its wait can still poll after a test that failed has ended.
        func attach(to controller: MenuBarController) {
            controller.revealPress = { [self] _ in
                presses += 1
                return owner
            }
            controller.revealWindows = { [self] onScreenOnly in
                guard onScreenOnly else {
                    return []
                }
                polls += 1
                return isOpen ? [RevealHold.Window(number: 77, owner: owner, layer: 3)] : []
            }
        }
    }

    /// A controller hiding Bluetooth.
    private func hiding(adjust: (inout MenuBarAgentClient) -> Void = { _ in }) async -> (Bench, Fake) {
        let bench = Bench(adjust: adjust) { $0.bluetooth = 18 }
        let fake = Fake()
        fake.attach(to: bench.controller)
        await bench.start()
        #expect(bench.mac.hidesBluetooth)
        return (bench, fake)
    }

    /// With a hold on Bluetooth from the Ice Bar: pressed once, and its wait polling while the
    /// popover it opened is on screen.
    private func holding() async -> (Bench, Fake) {
        let (bench, fake) = await hiding()
        bench.controller.reveal(Bench.bluetooth)
        #expect(bench.mac.bluetooth == 18, "its switch goes on at once")
        await waitUntil { fake.polls >= 2 }
        #expect(fake.presses == 1)
        #expect(fake.polls >= 2)
        // Nothing else that happens turns it off during the hold.
        bench.controller.synchronize()
        await bench.controller.refresh()
        #expect(bench.controller.revealingForTesting == Bench.bluetooth.id)
        #expect(bench.mac.bluetooth == 18)
        return (bench, fake)
    }

    /// Whether the wait has stopped polling: no poll for well over one poll interval.
    private func pollingStopped(_ fake: Fake) async -> Bool {
        let polls = fake.polls
        try? await Task.sleep(for: .milliseconds(450))
        return fake.polls == polls
    }

    @Test func theHoldLastsWhileThePopoverIsOpenAndEndsAfterItCloses() async {
        let (bench, fake) = await holding()
        defer { bench.end() }
        fake.isOpen = false
        await waitUntil { bench.controller.revealingForTesting == nil }
        #expect(bench.controller.revealingForTesting == nil)
        #expect(bench.mac.hidesBluetooth, "hides a moment after the popover closes")
        #expect(await pollingStopped(fake))
        #expect(fake.presses == 1)
        #expect(bench.mac.writes == ["Bluetooth=8", "Bluetooth=18", "Bluetooth=8"])
        bench.controller.quit()
        #expect(bench.mac.bluetooth == 18, "the record kept the value throughout")
    }

    /// T7: the icon gets three seconds to appear, and going back to hidden never depends on it.
    @Test func anIconThatNeverAppearsIsHiddenAgain() async {
        let (bench, fake) = await hiding()
        defer { bench.end() }
        bench.controller.revealPress = { _ in fake.presses += 1; return 0 }
        let start = ContinuousClock.now
        bench.controller.reveal(Bench.bluetooth)
        await waitUntil { bench.controller.revealingForTesting == nil }
        #expect(MenuBarController.appearLimit == .seconds(3))
        #expect(ContinuousClock.now - start >= .seconds(3))
        #expect(fake.presses > 1, "it was looked for more than once")
        #expect(fake.polls == 0)
        #expect(bench.mac.hidesBluetooth)
    }

    @Test func anIconThatAppearsLateIsStillPressed() async {
        let (bench, fake) = await hiding()
        defer { bench.end() }
        let start = ContinuousClock.now
        bench.controller.revealPress = { _ in
            guard ContinuousClock.now - start > .milliseconds(1700) else {
                return 0
            }
            fake.presses += 1
            return fake.owner
        }
        bench.controller.reveal(Bench.bluetooth)
        await waitUntil { fake.polls > 0 }
        #expect(fake.presses == 1)
    }

    @Test func openingAnotherItemHidesTheFirstOneInTheSameGo() async {
        let bench = Bench(hiding: [Bench.notes, Bench.chat]) { $0.allowSwitches(["com.example.notes", "com.example.chat"]) }
        defer { bench.end() }
        let fake = Fake()
        fake.attach(to: bench.controller)
        await bench.start()
        bench.controller.reveal(Bench.notes)
        await waitUntil { fake.polls > 0 }
        #expect(bench.mac.isOn("com.example.notes") == true)
        bench.controller.reveal(Bench.chat)
        #expect(bench.mac.isOn("com.example.notes") == false)
        #expect(bench.mac.isOn("com.example.chat") == true)
        #expect(bench.mac.writes == ["apps", "apps", "apps"], "one write for both")
    }

    @Test func quitEndsTheHoldAndHandsBack() async {
        let (bench, fake) = await holding()
        defer { bench.end() }
        bench.controller.quit()
        #expect(bench.controller.revealingForTesting == nil)
        #expect(bench.mac.bluetooth == 18)
        #expect(await pollingStopped(fake))
        // Nothing is pressed or held after quit.
        bench.controller.reveal(Bench.bluetooth)
        #expect(bench.controller.revealingForTesting == nil)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(fake.presses == 1)
        #expect(bench.mac.bluetooth == 18)
    }

    @Test func losingAccessibilityEndsTheHoldAndHandsBack() async {
        let (bench, fake) = await holding()
        defer { bench.end() }
        bench.agent.isTrusted = false
        await bench.refreshAfterOthers()
        #expect(bench.controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake))
        #expect(bench.mac.bluetooth == 18)
    }

    @Test func settingTheItemToShowEndsTheHold() async {
        let (bench, fake) = await holding()
        defer { bench.end() }
        bench.model.setHidden(false, for: Bench.bluetooth)
        #expect(bench.mac.bluetooth == 18)
        #expect(bench.controller.revealingForTesting == nil)
        #expect(await pollingStopped(fake))
        #expect(fake.presses == 1)
        #expect(bench.mac.bluetooth == 18)
    }

    @Test func aClickOnAnItemThatShowsPressesOnceAndHoldsNothing() async {
        let (bench, fake) = await hiding()
        defer { bench.end() }
        bench.model.setHidden(false, for: Bench.bluetooth)
        let writes = bench.mac.writes
        bench.controller.reveal(Bench.bluetooth)
        #expect(bench.controller.revealingForTesting == nil)
        await waitUntil { fake.presses == 1 }
        try? await Task.sleep(for: .milliseconds(450))
        #expect(fake.presses == 1)
        #expect(fake.polls == 0)
        #expect(bench.mac.writes == writes)
    }

    /// The search for the item runs outside the reveal's task: quit and the next click have to
    /// reach it, and it has to know when the reveal gives up.
    @Test(arguments: ["quit", "another item"])
    func anEndingReachesAPressStillSearching(_ ending: String) async {
        let (events, event) = AsyncStream.makeStream(of: String.self)
        let canceled = DispatchSemaphore(value: 0)
        let old = Bench.bluetooth.systemIdentifiers
        let bench = Bench(adjust: {
            $0.press = { _, identifiers, deadline, isCancelled in
                guard identifiers == old else {
                    return 0
                }
                event.yield(deadline <= .now + MenuBarController.appearLimit ? "searching" : "no deadline")
                // Well past the reveal's own limit: only the cancellation can end it in time.
                let limit = ContinuousClock.now + testTimeLimit
                while !isCancelled(), ContinuousClock.now < limit {
                    usleep(1000)
                }
                canceled.signal()
                event.yield(isCancelled() ? "canceled" : "never canceled")
                return 0
            }
        })
        defer { bench.end() }
        await bench.start()
        bench.controller.reveal(Bench.bluetooth)
        var next = events.makeAsyncIterator()
        #expect(await next.next() == "searching")
        if ending == "quit" {
            bench.controller.quit()
        } else {
            bench.controller.reveal(Bench.battery)
        }
        // Without giving up the main actor: the press must not get away while that is busy.
        let isCanceledAtOnce = { canceled.wait(timeout: .now() + 1) == .success }
        #expect(isCanceledAtOnce())
        #expect(await next.next() == "canceled")
    }

    /// Presses of `identifiers` that never answer, not even to a cancellation, until released.
    private final class HungPresses: @unchecked Sendable {
        private let gate = NSCondition()
        private var isHeld = true
        private var started = 0
        private var pressDeadline: ContinuousClock.Instant?
        private var others = 0
        /// For each press that ended, whether it was told not to press anything any more.
        private var wereCanceled: [Bool] = []

        var startedCount: Int {
            gate.withLock { started }
        }

        var ended: [Bool] {
            gate.withLock { wereCanceled }
        }

        var deadline: ContinuousClock.Instant? {
            gate.withLock { pressDeadline }
        }

        /// Presses of other items, which don't hang.
        var otherCount: Int {
            gate.withLock { others }
        }

        func pressOther() {
            gate.withLock { others += 1 }
        }

        func press(_ deadline: ContinuousClock.Instant, _ isCancelled: () -> Bool) {
            gate.withLock {
                started += 1
                pressDeadline = deadline
                let limit = Date(timeIntervalSinceNow: testTimeLimit / .seconds(1))
                while isHeld, gate.wait(until: limit) {}
                wereCanceled.append(isCancelled())
            }
        }

        func release() {
            gate.withLock {
                isHeld = false
                gate.broadcast()
            }
        }
    }

    /// A controller hiding Bluetooth whose presses of it hang; Battery's press is found at once.
    private func hanging() async -> (Bench, Fake, HungPresses) {
        let hung = HungPresses()
        let slow = Bench.bluetooth.systemIdentifiers
        let (bench, fake) = await hiding {
            $0.press = { _, identifiers, deadline, isCancelled in
                if identifiers == slow {
                    hung.press(deadline, isCancelled)
                } else {
                    hung.pressOther()
                }
                return 4242
            }
        }
        bench.model.setHidden(true, for: Bench.battery)
        await bench.quiet()
        bench.controller.revealPress = nil
        return (bench, fake, hung)
    }

    @Test func aPressThatHangsEndsItsHoldAndItsLateAnswerIsDropped() async throws {
        let (bench, fake, hung) = await hanging()
        defer {
            hung.release()
            bench.end()
        }
        bench.controller.reveal(Bench.bluetooth)
        await waitUntil { hung.startedCount == 1 }
        #expect(bench.controller.revealingForTesting == Bench.bluetooth.id)
        await waitUntil { bench.controller.revealingForTesting == nil }
        #expect(bench.controller.revealingForTesting == nil)
        #expect(bench.mac.hidesBluetooth, "the item hides again with the press still out")
        #expect(MenuBarController.pressAnswerGrace == .milliseconds(500))
        #expect(try #require(hung.deadline) + .milliseconds(500) <= .now, "but not before the grace time is over")
        #expect(hung.ended.isEmpty)

        hung.release()
        await waitUntil { !hung.ended.isEmpty }
        #expect(hung.ended == [true], "and that press may press nothing any more")
        #expect(await pollingStopped(fake))
        #expect(fake.polls == 0, "nobody waits for a menu it opened")
        #expect(bench.controller.revealingForTesting == nil)
        #expect(bench.mac.hidesBluetooth)
    }

    /// A press that began in time takes 0.25 s to return once the menu is open.
    @Test func aPressThatAnswersWithinTheGraceTimeCounts() async {
        let (bench, fake) = await hiding {
            $0.press = { _, _, deadline, _ in
                while ContinuousClock.now < deadline + .milliseconds(250) {
                    usleep(5000)
                }
                return 4242
            }
        }
        defer { bench.end() }
        bench.controller.revealPress = nil
        bench.controller.reveal(Bench.bluetooth)
        await waitUntil { fake.polls > 0 }
        #expect(fake.polls > 0, "its menu is waited for")
        #expect(bench.controller.revealingForTesting == Bench.bluetooth.id)
        #expect(bench.mac.bluetooth == 18)
    }

    /// Hung presses share a queue with the reads, so one over the limit isn't made.
    @Test func aPressOverTheLimitPressesNothingAndFails() async throws {
        let (bench, fake, hung) = await hanging()
        defer {
            hung.release()
            bench.end()
        }
        for count in 1...4 {
            bench.controller.reveal(Bench.bluetooth)
            await waitUntil { hung.startedCount == count }
            try #require(hung.startedCount == count)
        }
        bench.controller.reveal(Bench.battery)
        #expect(bench.controller.revealingForTesting == Bench.battery.id)
        await waitUntil { bench.controller.revealingForTesting == nil }
        #expect(bench.controller.revealingForTesting == nil, "given up on")
        #expect(hung.otherCount == 0, "and never pressed")
        #expect(fake.polls == 0)
        let reads = bench.agent.reads
        await bench.controller.refresh()
        #expect(bench.agent.reads > reads, "reads go on")

        // Once they return, items can be pressed again.
        hung.release()
        await waitUntil { hung.ended.count == 4 }
        bench.controller.reveal(Bench.battery)
        await waitUntil { fake.polls > 0 }
        #expect(hung.otherCount == 1)
        #expect(fake.polls > 0)
    }

    /// One, and as many as may hang with a place left for the next.
    @Test(arguments: [1, 3])
    func hungPressesDoNotHoldUpTheNextReveal(_ presses: Int) async throws {
        let (bench, fake, hung) = await hanging()
        defer {
            hung.release()
            bench.end()
        }
        for count in 1...presses {
            bench.controller.reveal(Bench.bluetooth)
            await waitUntil { hung.startedCount == count }
            try #require(hung.startedCount == count)
        }
        bench.controller.reveal(Bench.battery)
        await waitUntil { fake.polls > 0 }
        #expect(fake.polls > 0, "the next item was pressed, and its menu is waited for")
        #expect(bench.controller.revealingForTesting == Bench.battery.id)
        #expect(hung.ended.isEmpty, "with the others still hung")
    }
}
