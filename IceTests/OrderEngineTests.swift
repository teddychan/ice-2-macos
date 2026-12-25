//
//  OrderEngineTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// One write and one look per action, and never a write without one (O5 to O13, "Going back").
/// The file and the menu bar are made up; only the saved copy is a real file, in a temporary folder.
@MainActor final class OrderEngineTests {
    private static let own = "com.dragonapp.ice.debug"
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("OrderEngineTests-\(UUID().uuidString)")
    private var folder: URL { home.appendingPathComponent("Support") }

    // The Mac.
    private var table: Any = [
        "module:Clock": 0, "status:com.a::Item-0": 400, "status:com.b::Item-0": 300,
        "status:com.c::Item-0": 200, "status:com.h::Item-0": 100,
    ]
    private var inFile: Any?
    private var fileOpens = true
    private var isOrdinary = true
    private var hasBookmark = true
    private var bookmarkOpens = true
    private var follows = true
    private var writes = 0
    private var unnamed: Set<String> = []
    private var onWait: () -> Void = {}
    private var onWrite: () -> Void = {}
    private var bar: [String]? = ["bundle:com.a", "bundle:com.b", "bundle:com.c"]
    private var reads = 0
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    deinit { try? FileManager.default.removeItem(at: home) }

    private let abc = ["bundle:com.a", "bundle:com.b", "bundle:com.c"]
    private let bca = ["bundle:com.b", "bundle:com.c", "bundle:com.a"]

    private func order() -> MenuBarOrder {
        var store = MacFileStore(home: home.path, bookmarks: folder)
        store.read = { [unowned self] _ in fileOpens ? table : nil }
        store.write = { [unowned self] value, file in
            #expect(file == .order)
            writes += 1
            table = value
            if follows { redraw() }
            onWrite()
        }
        store.bytes = { [unowned self] file in
            guard fileOpens else { throw CocoaError(.fileReadNoPermission) }
            return try PropertyListSerialization.data(fromPropertyList: [file.key: inFile ?? table], format: .binary, options: 0)
        }
        store.isOrdinaryFile = { [unowned self] _ in isOrdinary }
        store.isOrdinaryFolder = { _ in true }
        store.hasBookmark = { [unowned self] _ in hasBookmark }
        store.saveBookmark = { [unowned self] _ in hasBookmark = true }
        store.resolveBookmark = { [unowned self] _ in bookmarkOpens }
        store.removeBookmark = { [unowned self] _ in hasBookmark = false }
        store.pause = { _ in Issue.record("the main thread was held") }
        store.readSetting = { _ in Issue.record("a setting was read"); return nil }
        store.writeSetting = { _, _ in Issue.record("a setting was written") }
        return MenuBarOrder(store: store, folder: folder, ownBundle: Self.own,
                            plainName: { [unowned self] in unnamed.contains($0) ? nil : "Name of \($0)" }, now: { [unowned self] in clock },
                            sleep: { [unowned self] in clock += $0; onWait(); await Task.yield() })
    }

    /// The screen test of 1649: the numbers macOS had for the four hidden icons and those around them.
    /// Dropbox stood between two icons of Stats, which are one row, so it comes right behind that.
    @Test func theFourIconsOfTheScreenTestGetTheirPlaces() throws {
        func app(_ bundle: String, _ icon: String = "Item-0") -> String { "status:\(bundle)::\(icon)" }
        table = [
            app("pro.betterdisplay.BetterDisplay"): 935, app("eu.exelban.Stats", "RAM_memory"): 857,
            app("eu.exelban.Stats", "GPU_mini"): 810, app("eu.exelban.Stats", "CPU_mini"): 763,
            app("com.getdropbox.dropbox"): 727, app("eu.exelban.Stats", "RAM_mini"): 680,
            app("eu.exelban.Stats", "Network_speed"): 562, app("com.dragonapp.spectacle-2"): 528,
            app("com.dragonapp.clipmenu-2"): 494, app("com.apple.weather.menu"): 476, app("com.1password.1password"): 458,
            "module:Bluetooth": 374, app("io.kandji.Kandji"): 344, app("io.tailscale.ipn.macsys"): 306,
            app("com.apple.campo"): 295, "module:WiFi": 284, app("com.lingsmbp.StatusTrio"): 212, "module:BentoBox-0": 120,
        ]
        let real = [
            "pro.betterdisplay.BetterDisplay", "eu.exelban.Stats", "com.dragonapp.spectacle-2", "com.dragonapp.clipmenu-2",
            "com.apple.weather.menu", "com.1password.1password", "io.tailscale.ipn.macsys", "com.apple.campo", "com.lingsmbp.StatusTrio",
        ].map { "bundle:\($0)" }
        let placed = try #require(order().placing(
            ["system:1", "system:6", "bundle:io.kandji.Kandji", "bundle:com.getdropbox.dropbox", "system:0"], in: real
        ))
        #expect(placed == [
            real[0], real[1], "bundle:com.getdropbox.dropbox", real[2], real[3], real[4], real[5],
            "system:1", "bundle:io.kandji.Kandji", real[6], real[7], "system:6", real[8],
        ])
        #expect(writes == 0)
        fileOpens = false
        #expect(order().placing(["system:1"], in: real) == nil)
    }

    /// Draws the icons that are in the menu bar by their numbers.
    private func redraw() {
        guard let shown = bar else { return }
        let numbers = OrderTable(table)!.numbers
        bar = shown.sorted { numbers["status:\($0.dropFirst(7))::Item-0"] ?? 0 > numbers["status:\($1.dropFirst(7))::Item-0"] ?? 0 }
    }

    private func read() async -> [String]? {
        reads += 1
        return bar
    }

    private func number(_ letter: String) -> Double? { OrderTable(table)?.numbers["status:com.\(letter)::Item-0"] }

    private func apply(_ order: MenuBarOrder, _ ids: [String]) async {
        await order.apply(order: ids, shown: Set(ids), read: read)
    }

    // MARK: Applying

    @Test func aMoveIsOneWriteAndOneLook() async {
        let order = order()
        #expect(order.state == .idle && writes == 0 && order.savedAt == nil)
        await order.apply(order: bca + ["bundle:com.h"], shown: Set(bca), read: read)
        #expect(order.state == .idle)
        #expect(writes == 1 && reads == 1)
        #expect(order.realOrder == bca)
        #expect(number("b") == 300 && number("c") == 200 && number("h") == 100)
    }

    @Test func anIconThatDidNotFollowIsMarkedAndNothingIsTriedAgain() async {
        follows = false
        let order = order()
        let start = clock
        await apply(order, bca)
        #expect(order.state == .didNotMove(["bundle:com.a": nil]))
        #expect(writes == 1)
        #expect((2...2.2).contains(clock.timeIntervalSince(start)))
        for _ in 0..<5 { order.observe(realOrder: abc, wanted: bca, isFull: false) }
        #expect(order.state == .didNotMove(["bundle:com.a": nil]))
        #expect(writes == 1)
        // "Try Again" is a new action: one more write, with other numbers.
        let old = number("a")
        follows = true
        await apply(order, bca)
        #expect(order.state == .idle && writes == 2 && number("a") != old)
    }

    @Test func aMenuBarThatCannotBeReadIsNeverReportedAsDone() async {
        bar = nil
        let order = order()
        await apply(order, bca)
        #expect(order.state == .cannotCheck && writes == 1)
        order.observe(realOrder: bca, wanted: bca, isFull: true)
        #expect(order.state == .cannotCheck)
        order.observe(realOrder: nil, wanted: bca, isFull: false)
        #expect(order.state == .cannotCheck)
        order.observe(realOrder: bca, wanted: bca, isFull: false)
        #expect(order.state == .idle && writes == 1)
    }

    @Test func aHiddenIconGetsItsNumberBeforeItIsSwitchedOn() async {
        let order = order()
        var switchedOn = 0
        let wanted = ["bundle:com.h"] + abc
        await order.apply(order: wanted, shown: Set(wanted), arriving: ["bundle:com.h"], thenSwitchOn: {
            switchedOn += 1
            #expect(writes == 1 && number("h")! > 400)
            bar = abc + ["bundle:com.h"]
            redraw()
        }, read: read)
        #expect(switchedOn == 1 && order.state == .idle && order.realOrder == wanted)
    }

    @Test func aNewerActionReplacesTheLook() async {
        follows = false
        let order = order()
        async let first: Void = apply(order, bca)
        while writes == 0 { await Task.yield() }
        follows = true
        await apply(order, abc)
        await first
        #expect(order.state == .idle && writes == 2 && order.realOrder == abc)
    }

    @Test func anIconWithoutACertainNameIsReportedAndDoesNotCount() async {
        bar = ["bundle:com.x"] + abc
        let order = order()
        await apply(order, bca + ["bundle:com.x"])
        #expect(order.unmatched == ["bundle:com.x"] && order.state == .idle)
    }

    // MARK: Icons that can't be moved

    private func ids(_ letters: String) -> [String] { letters.map { "bundle:com.\($0)" } }

    /// x and y have numbers macOS uses, under names Ice 2 can't be sure of. Entries of apps that are
    /// gone stand far left.
    private func placeUnmovable(_ letters: String) {
        var numbers: [String: Any] = ["module:Clock": 0, "status:com.gone::Item-0": 2000, "status:com.old::Item-0": 435]
        for (index, letter) in letters.enumerated() { numbers["status:com.\(letter)::Item-0"] = 500 - index * 50 }
        table = numbers
        bar = ids(letters)
        unnamed = ["com.x", "com.y"]
    }

    /// Fault 1 of the screen test: Move Right on an icon sent its neighbour past x and y.
    @Test(arguments: [("xyab", "xyba"), ("axyb", "bxya"), ("xab", "axb"), ("abx", "axb"), ("axb", "abx"), ("abxc", "acbx"), ("xayb", "axyb"), ("xayb", "xyab")])
    func anIconStandsWhereItWasPutAmongThoseThatCannotMove(before: String, after: String) async {
        placeUnmovable(before)
        let order = order()
        order.observe(realOrder: bar, wanted: ids(before), isFull: false)
        #expect(!order.unmatched.isEmpty)
        await apply(order, ids(after))
        #expect(bar == ids(after))
        #expect(order.state == .idle && writes == 1)
    }

    /// Nobody can tell which number is between x and y. The icon stays, and says so.
    @Test func anIconIsNeverPutOnTheWrongSideOfOneThatCannotMove() async {
        placeUnmovable("xyab")
        let order = order()
        order.observe(realOrder: bar, wanted: ids("xyab"), isFull: false)
        await apply(order, ids("xayb"))
        #expect(bar == ids("xyab") && writes == 0)
        #expect(order.state == .didNotMove(["bundle:com.a": "bundle:com.y"]))
        order.observe(realOrder: bar, wanted: ids("xayb"), isFull: false)
        #expect(order.state == .didNotMove(["bundle:com.a": "bundle:com.y"]), "it keeps its mark")
    }

    @Test func anIconOnTheWrongSideOfOneThatCannotMoveIsSaid() {
        placeUnmovable("bxya")
        let order = order()
        order.observe(realOrder: bar, wanted: ids("xyba"), isFull: false)
        #expect(order.differing == ["bundle:com.b"])
        // x and y stand the other way round than in the profile. Nobody can change that, so the
        // strips show it as it is.
        placeUnmovable("xyab")
        order.observe(realOrder: bar, wanted: ids("yxab"), isFull: false)
        #expect(order.differing.isEmpty)
        #expect(order.shownOrder(of: ids("yxab")) == ids("xyab"))
    }

    /// Any menu bar and any wish: either it is so afterwards, or some icon is said to stand elsewhere.
    @Test func noDifferenceIsEverSilent() async {
        var random = Seeded(state: 1649)
        for _ in 0..<400 {
            let letters = Array("abcdxy").shuffled(using: &random).prefix(Int.random(in: 2...6, using: &random))
            placeUnmovable(String(letters))
            writes = 0
            let order = order()
            order.observe(realOrder: bar, wanted: ids(String(letters)), isFull: false)
            let wish = ids(String(letters.shuffled(using: &random)))
            let before = bar!
            await apply(order, wish)
            let shown = order.shownOrder(of: wish)
            if bar == shown {
                #expect(order.state == .idle)
            } else if case let .didNotMove(icons) = order.state {
                #expect(!icons.isEmpty && !icons.keys.contains { order.unmatched.contains($0) })
            } else {
                Issue.record("\(before) to \(wish) gave \(bar!) without a word")
            }
            order.observe(realOrder: bar, wanted: wish, isFull: false)
            #expect((bar == shown) == (order.state == .idle && order.differing.isEmpty))
            #expect(order.unmatched.isSubset(of: ["bundle:com.x", "bundle:com.y"]))
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    // MARK: The screen test of 1655

    /// The menu bar of that test, from left to right after its drag, with macOS's names. The three debug
    /// apps are there under names that Ice 2 can't be sure of, and Orca's icon belongs to a helper.
    private static let icons: [(id: String, names: [String])] = [
        ("com.dragonapp.clipmenu-2.debug", ["ClipMenu::ClipMenuMainStatusItem-com.dragonapp.clipmenu-2.debug"]),
        ("com.sw33tlie.macshot.macshot", ["com.sw33tlie.macshot.macshot::Item-0"]),
        ("com.abhishek.Clocker", ["com.abhishek.Clocker::ClockerStatusItem"]),
        (own, ["Ice 2 Debug::IceIcon-com.dragonapp.ice.debug"]),
        ("com.bbilous.Mouse-Jiggler-Pro", ["com.bbilous.Mouse-Jiggler-Pro::Item-0"]),
        ("com.stablyai.orca", ["com.stablyai.orca.menu-bar::Item-0"]),
        ("com.dragonapp.orca-needs-you", ["com.dragonapp.orca-needs-you::OrcaNeedsYouStatusItem-com.dragonapp.orca-needs-you"]),
        ("pro.betterdisplay.BetterDisplay", ["pro.betterdisplay.BetterDisplay::Item-0"]),
        ("eu.exelban.Stats", ["RAM_memory", "GPU_mini", "CPU_mini", "RAM_mini", "Disk_mini", "Network_speed"].map { "eu.exelban.Stats::\($0)" }),
        ("com.dragonapp.spectacle-2", ["com.dragonapp.spectacle-2::Spectacle2StatusItem-com.dragonapp.spectacle-2"]),
    ]

    /// `numbers` are those of ``icons``, in the same order; `others` those of apps that aren't in the menu bar.
    private func placeIcons(_ numbers: [[Double]], others: [String: Double]) {
        var entries: [String: Any] = ["module:Clock": 0, "module:BentoBox-0": 125]
        for (name, number) in others { entries["status:\(name)::Item-0"] = number }
        for (icon, numbers) in zip(Self.icons, numbers) {
            for (name, number) in zip(icon.names, numbers) { entries["status:\(name)"] = number }
        }
        table = entries
        unnamed = ["com.dragonapp.clipmenu-2.debug"]
    }

    /// Every icon from left to right as macOS draws it, so one app can be there several times.
    private func drawn(without hidden: Set<String> = []) -> [String] {
        let numbers = OrderTable(table)!.numbers
        return Self.icons.filter { !hidden.contains($0.id) }
            .flatMap { icon in icon.names.map { (icon.id, numbers["status:\($0)"]!) } }
            .sorted { $0.1 > $1.1 }.map { "bundle:\($0.0)" }
    }

    private static func each(_ order: [String]) -> [String] {
        order.flatMap { id in Array(repeating: id, count: id == "bundle:eu.exelban.Stats" ? 6 : 1) }
    }

    private func orderOfTheScreenTest() -> MenuBarOrder {
        let order = order()
        order.helpers = ["bundle:com.stablyai.orca.menu-bar": "bundle:com.stablyai.orca"]
        return order
    }

    /// Fault A: after a drag that renumbered the others, the icons of Stats still had their old numbers. Two of
    /// these stayed, and Stats came back on both sides of the Ice icon and of Orca's.
    @Test(arguments: [true, false]) func anAppWithSeveralIconsComesBackInOnePiece(withDebugApps: Bool) async {
        placeIcons(
            [[756], [684], [672], [648], [610], [572], [527], [495], [754, 707, 660, 613, 566, 495], [461]],
            others: ["com.stablyai.orca": 591, "com.getdropbox.dropbox": 478, "com.vinz.codenotch": 862.5]
        )
        if !withDebugApps {
            // Without an icon that can't be moved, as on the Mac of nearly everyone.
            var entries = table as! [String: Any]
            entries["status:\(Self.own)::IceIcon"] = entries.removeValue(forKey: "status:Ice 2 Debug::IceIcon-com.dragonapp.ice.debug")
            entries["status:ClipMenu::ClipMenuMainStatusItem-com.dragonapp.clipmenu-2.debug"] = nil
            table = entries
        }
        let icons = Self.icons.map { "bundle:\($0.id)" }.filter { withDebugApps || $0 != "bundle:com.dragonapp.clipmenu-2.debug" }
        let numbers = { [unowned self] in OrderTable(table)!.numbers }
        func inBar(_ hidden: Set<String>) -> [String] {
            let all = numbers()
            return Self.icons.filter { icons.contains("bundle:\($0.id)") && !hidden.contains($0.id) }.flatMap { icon in
                (withDebugApps || icon.id != Self.own ? icon.names : ["\(Self.own)::IceIcon"]).map { (icon.id, all["status:\($0)"]!) }
            }.sorted { $0.1 > $1.1 }.map { "bundle:\($0.0)" }
        }
        let stats: Set = ["eu.exelban.Stats"]
        let order = orderOfTheScreenTest()
        order.observe(realOrder: OrderCheck.unique(inBar(stats)), wanted: icons, isFull: false)
        let before = numbers()
        await order.apply(order: icons, shown: Set(icons), arriving: ["bundle:eu.exelban.Stats"]) { OrderCheck.unique(inBar([])) }
        #expect(inBar([]) == Self.each(icons))
        #expect(order.state == .idle)
        let moved = before.keys.filter { before[$0] != numbers()[$0] && !$0.hasPrefix("status:com.stablyai.orca::") }
        #expect(moved.allSatisfy { $0.hasPrefix("status:eu.exelban.Stats::") }, "nothing else moves: \(moved)")
    }

    /// Its place is between two icons that can't be moved, where no number is certain. It still comes back in
    /// one piece, as near as can be, and General says so.
    @Test func anAppThatCannotGetItsPlaceComesBackInOnePiece() async {
        placeUnmovable("axyb")
        var entries = table as! [String: Any]
        entries["status:com.h::One"] = 520
        entries["status:com.h::Two"] = 420
        table = entries
        let order = order()
        order.observe(realOrder: bar, wanted: ids("axhyb"), isFull: false)
        #expect(!order.differs)
        func inBar() -> String {
            OrderTable(table)!.numbers.filter { $0.key.hasPrefix("status:com.") && $0.key.dropFirst(11).prefix(2).last == ":" }
                .sorted { $0.value > $1.value }.map { String($0.key.dropFirst(11).first!) }.joined()
        }
        await order.apply(order: ids("axhyb"), shown: Set(ids("axhyb")), arriving: ["bundle:com.h"]) { OrderCheck.unique(self.ids(inBar())) }
        #expect(inBar() == "ahhxyb")
        #expect(order.state == .didNotMove(["bundle:com.h": "bundle:com.a"]))
        #expect(order.differs, "the line and its button are there")
        #expect(writes == 1)
    }

    /// The first repair of that test: only Orca's icon stood wrong, and Try Again wrote the number of Orca itself,
    /// which has an old entry and no icon. The icon is its helper's.
    @Test func anIconOfAHelperIsMovedByTheHelpersNumber() async {
        placeIcons(
            [[1127], [1055], [976], [940], [902], [613], [1010], [870], [792, 745, 698, 651, 566, 495], [461]],
            others: ["com.stablyai.orca": 878, "com.getdropbox.dropbox": 767, "com.vinz.codenotch": 862.5]
        )
        let order = orderOfTheScreenTest()
        let ids = Self.icons.map { "bundle:\($0.id)" }
        let wanted = [ids[0], ids[1], ids[6], ids[2], ids[3], ids[4], ids[5], ids[7], ids[8], ids[9]]
        order.observe(realOrder: OrderCheck.unique(drawn()), wanted: wanted, isFull: false)
        #expect(order.differing == [ids[5]])
        await order.apply(order: wanted, shown: Set(wanted)) { [unowned self] in OrderCheck.unique(drawn()) }
        #expect(drawn() == Self.each(wanted))
        #expect(order.state == .idle)
    }

    // MARK: Not now

    @Test func anOpenItemMakesTheOrderWait() async {
        let order = order()
        order.itemIsOpen = true
        async let done: Void = apply(order, bca)
        while order.state != .waitingForItem { await Task.yield() }
        #expect(writes == 0)
        order.itemIsOpen = false
        await done
        #expect(writes == 1 && order.state == .idle && order.realOrder == bca)
    }

    @Test func nothingIsWrittenWithoutTheIceIcon() async {
        let order = order()
        order.iceIconIsOn = false
        var switchedOn = false
        await order.apply(order: bca, shown: Set(bca), thenSwitchOn: { switchedOn = true }, read: read)
        #expect(order.state == .iceIconOff && writes == 0 && switchedOn)
        order.observe(realOrder: abc, wanted: bca, isFull: false)
        #expect(order.state == .iceIconOff)
        order.iceIconIsOn = true
        #expect(order.state == .idle)
    }

    // MARK: Moved elsewhere

    /// The controller takes over what the user moved; the engine only says what macOS didn't move.
    @Test func anotherOrderLaterIsNoMarkAndNeverWritten() async {
        let order = order()
        order.observe(realOrder: abc, wanted: bca, isFull: false)
        #expect(order.state == .idle && order.realOrder == abc && writes == 0)
    }

    @Test func aMarkStaysOnlyWhileTheIconStandsWrong() async {
        follows = false
        let order = order()
        await apply(order, bca)
        order.observe(realOrder: ["bundle:com.a", "bundle:com.c", "bundle:com.b"], wanted: bca, isFull: false)
        #expect(order.state == .didNotMove(["bundle:com.a": nil]))
        order.observe(realOrder: bca, wanted: bca, isFull: false)
        #expect(order.state == .idle && order.heldBack.isEmpty && writes == 1)
    }

    // MARK: Folded icons

    @Test func foldedIconsStandByMacOSsNumbers() {
        #expect(order().places(of: ["bundle:com.b", "bundle:com.a"], leftOf: ["bundle:com.c"]) == ["bundle:com.a", "bundle:com.b"])
    }

    /// Nothing is guessed: not for an icon without a number, nor for one whose number is an old one.
    @Test func aFoldedIconWithoutACertainPlaceIsLeftOut() {
        let order = order()
        #expect(order.places(of: ["bundle:com.x", "bundle:com.a"], leftOf: ["bundle:com.c"]) == ["bundle:com.a"])
        #expect(order.places(of: ["bundle:com.a", "bundle:com.c"], leftOf: ["bundle:com.b"]) == ["bundle:com.a"])
        // macOS shows c left of b, and its numbers don't say so yet.
        #expect(order.places(of: ["bundle:com.a"], leftOf: ["bundle:com.c", "bundle:com.b"]).isEmpty)
        hasBookmark = false
        #expect(self.order().places(of: ["bundle:com.a"], leftOf: ["bundle:com.c"]).isEmpty)
    }

    // MARK: Contents and access

    @Test func unknownContentsAreNeverWritten() async {
        table = ["a", "list"]
        let order = order()
        #expect(order.state == .unknownContents)
        await apply(order, bca)
        #expect(order.state == .unknownContents && writes == 0 && order.savedAt == nil)
    }

    @Test func contentsThatBecomeUnknownAreNeverWritten() async {
        let order = order()
        table = "text"
        await apply(order, bca)
        #expect(order.state == .unknownContents && writes == 0)
    }

    @Test func nothingIsWrittenWhileTheFileSaysSomethingElse() async {
        inFile = ["status:com.a::Item-0": 1]
        let order = order()
        await apply(order, bca)
        #expect(writes == 0 && order.state == .didNotMove(["bundle:com.a": nil]))
    }

    @Test func aRefusedWriteIsNotReportedAsDone() async {
        inFile = table
        follows = false
        let order = order()
        await apply(order, bca)
        #expect(writes == 1 && order.state == .didNotMove(["bundle:com.a": nil]))
    }

    @Test func anotherChangeWithTheWriteStopsAllWrites() async {
        onWrite = { [unowned self] in
            var changed = table as! [String: Any]
            changed["status:com.h::Item-0"] = 7
            table = changed
        }
        let order = order()
        await apply(order, bca)
        #expect(order.state == .unknownContents && writes == 1)
        await apply(order, abc)
        #expect(await !order.putBack() && writes == 1)
    }

    @Test func onlyTheExpectedPlaceIsAccepted() async {
        hasBookmark = false
        let order = order()
        #expect(order.state == .locked)
        await apply(order, bca)
        #expect(order.state == .locked && writes == 0)
        let right = MacFile.order.url(home: home.path).deletingLastPathComponent()
        #expect(!order.choose(home) && !order.choose(MacFile.switches.url(home: home.path).deletingLastPathComponent()))
        #expect(!hasBookmark)
        isOrdinary = false
        #expect(!order.choose(right) && !hasBookmark)
        isOrdinary = true
        #expect(order.choose(right) && hasBookmark && order.state == .idle && writes == 0)
    }

    @Test func lostAccessIsSaidAndCanBeGivenAgain() async {
        bookmarkOpens = false
        let first = order()
        #expect(first.state == .lost)
        #expect(first.choose(MacFile.order.url(home: home.path).deletingLastPathComponent()) && first.state == .idle)
        fileOpens = false
        await apply(first, bca)
        #expect(first.state == .lost && writes == 0)
    }

    // MARK: Going back

    @Test func puttingBackRestoresTheFirstNumbersAndLocksTheOrder() async throws {
        let before = table as! [String: Any]
        let order = order()
        await apply(order, bca)
        let saved = try #require(order.savedAt)
        clock += 100
        await apply(order, ["bundle:com.c", "bundle:com.a", "bundle:com.b"])
        #expect(order.savedAt == saved)
        let file = folder.appendingPathComponent(OrderCopy.fileName)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)

        // c is gone and n is new since; the clock's number is macOS's own business.
        var now = table as! [String: Any]
        now["status:com.c::Item-0"] = nil
        now["status:com.n::Item-0"] = 77
        now["module:Clock"] = 3
        table = now
        let count = writes
        #expect(self.order().savedAt == saved)
        #expect(await order.putBack())
        var wanted = before
        wanted["status:com.c::Item-0"] = nil
        wanted["status:com.n::Item-0"] = 77
        wanted["module:Clock"] = 3
        #expect((table as! NSDictionary).isEqual(wanted))
        #expect(writes == count + 1 && order.state == .locked && order.savedAt == nil && !hasBookmark)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await apply(order, bca)
        #expect(writes == count + 1)
    }

    @Test func aFailedPutBackKeepsTheCopyAndTheAccess() async {
        let order = order()
        await apply(order, bca)
        inFile = table
        #expect(await !order.putBack())
        #expect(order.savedAt != nil && hasBookmark && OrderCopy(in: folder) != nil)
        inFile = nil
        order.observe(realOrder: abc, wanted: abc, isFull: false)
        #expect(order.state == .idle)
        #expect(await order.putBack())
    }

    @Test func nothingIsPutBackWhileAnItemIsOpen() async {
        let order = order()
        await apply(order, bca)
        order.itemIsOpen = true
        #expect(await !order.putBack())
        order.itemIsOpen = false
        // One that opens during the wait for the file counts too.
        inFile = ["status:com.a::Item-0": 1]
        onWait = { [unowned self] in
            order.itemIsOpen = true
            inFile = nil
        }
        #expect(await !order.putBack())
        #expect(writes == 1 && order.savedAt != nil && hasBookmark)
    }

    @Test func anOrderAskedForDuringPutBackIsNotWritten() async {
        let order = order()
        await apply(order, bca)
        let before = number("a")
        inFile = ["status:com.a::Item-0": 1]
        var asked: Task<Void, Never>?
        onWait = { [unowned self] in
            if asked == nil { asked = Task { await self.apply(order, self.abc) } }
            else { inFile = nil }
        }
        #expect(await order.putBack())
        await asked?.value
        #expect(before != 400 && number("a") == 400 && writes == 2 && order.state == .locked)
    }

    @Test func aDamagedCopyIsKeptAsideAndTheOriginalIsSaidToBeLost() async throws {
        let first = order()
        await apply(first, bca)
        #expect(!first.originalIsLost)
        let file = folder.appendingPathComponent(OrderCopy.fileName)
        let aside = folder.appendingPathComponent(OrderCopy.damagedFileName)
        for (index, wanted) in [abc, bca].enumerated() {
            let damaged = Data("damaged \(index)".utf8)
            try damaged.write(to: file)
            let order = order()
            #expect(order.originalIsLost && order.savedAt == nil)
            #expect(await !order.putBack() && writes == 1 + index)
            clock += 1000
            let now = clock, numbers = OrderTable(table)!.numbers
            await apply(order, wanted)
            #expect(order.originalIsLost && order.savedAt == now && writes == 2 + index)
            #expect(try OrderCopy(in: folder)?.numbers == numbers && Data(contentsOf: aside) == damaged)
        }
        let last = order()
        #expect(last.originalIsLost && last.savedAt != nil)
        #expect(await last.putBack() && !last.originalIsLost)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func anAppWithoutAKnownNameIsNotMoved() async {
        unnamed = ["com.a"]
        let order = order()
        await apply(order, bca)
        #expect(order.unmatched == ["bundle:com.a"] && writes == 0 && number("a") == 400)
        unnamed = []
        await apply(order, bca)
        #expect(order.unmatched.isEmpty && writes == 1)
    }

    @Test func withoutACopyNothingIsWritten() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data().write(to: folder)
        let order = order()
        await apply(order, bca)
        #expect(writes == 0 && order.savedAt == nil)
    }
}
