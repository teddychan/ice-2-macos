//
//  OrderPlanTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// The numbers Ice 2 would give macOS for an order (O1 to O4). Values only.
struct OrderPlanTests {
    private func table(_ numbers: [String: Any]) -> OrderTable { OrderTable(numbers)! }

    private func ids(_ letters: String) -> [String] { letters.map { "bundle:com.\($0)" } }

    private func name(_ letter: String, _ icon: Int = 0) -> String { "status:com.\(letter)::Item-\(icon)" }

    private func changes(_ table: OrderTable, _ wanted: [String]) -> [String: Double]? {
        OrderPlan.changes(in: table, groups: wanted.map { table.names(of: $0, ownBundle: "com.dragonapp.ice", plainName: "An App") })
    }

    // MARK: Fewest changes

    @Test func anOrderThatIsRightAlreadyChangesNothing() {
        let table = table([name("a"): 300, name("b"): 200, name("c"): 100])
        #expect(changes(table, ids("abc")) == [:])
        #expect(changes(table, []) == [:])
    }

    @Test func movingOneIconChangesOnlyItsNumber() throws {
        let table = table(["module:Clock": 0, name("a"): 400, name("b"): 300, name("c"): 200, name("d"): 100])
        #expect(try #require(changes(table, ids("bcad"))) == [name("a"): 150])
        #expect(try #require(changes(table, ids("bcda"))) == [name("a"): 50])
        let first = try #require(changes(table, ids("dabc")))
        #expect(Array(first.keys) == [name("d")] && first[name("d")]! > 400)
    }

    @Test func iconsWithTheSameNumberAreSetApart() throws {
        let table = table([name("a"): 100, name("b"): 100, name("c"): 100])
        for wanted in ["abc", "cba"] {
            let new = table.setting(try #require(changes(table, ids(wanted))))
            let numbers = wanted.map { new.numbers[name(String($0))]! }
            #expect(numbers[0] > numbers[1] && numbers[1] > numbers[2])
            #expect(numbers.contains(100))
        }
    }

    @Test func aNeighbourMovesWhenThereIsNoRoom() throws {
        let high = Double(Float(100).nextUp)
        let table = table([name("a"): high, name("b"): 100, name("c"): 50, name("d"): 40])
        // Only d is out of place, but nothing fits between a and b, so a moves as well.
        let new = try #require(changes(table, ids("adbc")))
        #expect(Set(new.keys) == [name("a"), name("d")])
        #expect(new[name("a")]! > new[name("d")]! && new[name("d")]! > 100)
    }

    // MARK: What stays

    @Test func unknownIconsInBetweenStayAndNobodyGetsTheirNumber() throws {
        let table = table([name("a"): 300, name("x"): 200, "module:FocusModes": 150, name("b"): 100])
        let new = try #require(changes(table, ids("ba")))
        #expect(new.count == 1)
        #expect(!new.values.contains { [100, 150, 200, 300].contains($0) })
        #expect(new.keys.allSatisfy { [name("a"), name("b")].contains($0) })
    }

    @Test func severalIconsOfOneAppMoveTogetherInTheirOwnOrder() throws {
        let table = table([name("a", 0): 310, name("a", 1): 300, name("b"): 200, name("x"): 150, name("c"): 100, name("d"): 90])
        let new = table.setting(try #require(changes(table, ids("bcda"))))
        #expect(new.numbers[name("b")] == 200 && new.numbers[name("c")] == 100 && new.numbers[name("d")] == 90)
        #expect(new.numbers[name("a", 0)]! > new.numbers[name("a", 1)]!)
        #expect(new.numbers[name("a", 0)]! < 90)
    }

    @Test func iconsOfOneAppOnTheSameNumberMayStay() {
        let table = table([name("a", 0): 300, name("a", 1): 300, name("b"): 200])
        #expect(changes(table, ids("ab")) == [:])
    }

    @Test func nothingIsPutRightOfTheClockAndControlCenter() throws {
        let table = table(["module:Clock": 10, "module:ControlCenter": 40, name("a"): 200, name("b"): 100])
        for number in try #require(changes(table, ids("ba"))).values { #expect(number > 40) }
    }

    // MARK: Certain names only

    @Test func theClockAndControlCenterAreNeverWritten() {
        let fixed = ["module:Clock", "module:ControlCenter", "module:BentoBox", "status:com.apple.controlcenter::BentoBox"]
        let table = table(Dictionary(uniqueKeysWithValues: fixed.map { ($0, 5 as Any) }))
        let new = table.setting(Dictionary(uniqueKeysWithValues: fixed.map { ($0, 99) }))
        #expect(new.isSame(as: table))
        #expect(table.names(of: "bundle:com.apple.controlcenter", ownBundle: "x", plainName: "An App").isEmpty)
        #expect(table.names(of: "system:2", ownBundle: "x").isEmpty)
        #expect(table.names(of: "system:8", ownBundle: "x").isEmpty)
    }

    @Test func onlyCertainMatchesAreUsed() {
        let table = table([
            name("a"): 9, "status:com.b": 8, name("b"): 7, "com.c::Item-0": 6, name("c"): 5, "status:Dee::Item-0": 4, name("d"): 3,
            "status:com.dragonapp.ice::Ice": 2, "status:com.dragonapp.ice.debug::Ice": 1, "module:WiFi": 10,
            "module:UserSwitcher": 11, name("e"): -1, name("f"): true,
        ])
        func names(_ id: String, plain: String? = "An App") -> [String] {
            table.names(of: id, ownBundle: "com.dragonapp.ice.debug", plainName: plain)
        }
        #expect(names("bundle:com.a") == [name("a")])
        #expect(names("bundle:com.b").isEmpty)
        #expect(names("bundle:com.c").isEmpty)
        #expect(names("bundle:com.d") == [name("d")])
        #expect(names("bundle:com.d", plain: "Dee").isEmpty)
        #expect(names("bundle:com.d", plain: nil).isEmpty && names("bundle:com.d", plain: "").isEmpty)
        #expect(names("system:6", plain: nil) == ["module:WiFi"])
        #expect(names("bundle:com.e").isEmpty)
        #expect(names("bundle:com.f").isEmpty)
        #expect(names("bundle:com.dragonapp.ice.debug") == ["status:com.dragonapp.ice.debug::Ice"])
        #expect(names("bundle:com.dragonapp.ice").isEmpty)
        #expect(names("system:6") == ["module:WiFi"])
        #expect(names("system:9") == ["module:UserSwitcher"])
        #expect(names("system:5").isEmpty)
        #expect(names("module:WiFi").isEmpty)
    }

    @Test func userSwitcherNeedsItsOrderTableEntry() {
        let table = table(["module:WiFi": 10])
        #expect(table.names(of: "system:9", ownBundle: "x").isEmpty)
        #expect(table.names(of: "system:6", ownBundle: "x") == ["module:WiFi"])
    }

    @Test func onlyMacOSItemsSeenInTheTrialAreMoved() {
        let seen = ["module:WiFi", "module:Bluetooth", "module:Sound", "module:Display", "module:UserSwitcher"]
        let others = ["module:Battery", "module:KeyboardBrightness", "module:ScreenMirroring", "module:NowPlaying", "module:FocusModes"]
        let agents = ["com.apple.campo", "com.apple.TextInputMenuAgent", "com.apple.weather.menu"]
        let names = seen + others + agents.map { "status:\($0)::Item-0" }
        let table = table(Dictionary(uniqueKeysWithValues: names.map { ($0, 5 as Any) }))
        let moved = MenuBarItem.systemKeys.keys.flatMap { table.names(of: "system:\($0)", ownBundle: "x") }
        #expect(Set(moved) == Set(seen))
        for agent in agents {
            #expect(table.names(of: "bundle:\(agent)", ownBundle: "x", plainName: "Agent") == ["status:\(agent)::Item-0"])
        }
    }

    @Test func aBadEntryBlocksItselfAndStaysAsItWas() {
        let table = table([name("a"): 3, name("b"): "seven", name("c"): Double.infinity])
        let new = table.setting([name("a"): 5, name("b"): 6, name("c"): 7, name("new"): 8])
        #expect((new.entries as NSDictionary).isEqual([name("a"): 5, name("b"): "seven", name("c"): Double.infinity] as [String: Any]))
    }

    @Test func otherShapesAreNoTable() {
        for value in [nil, [Any](), [String: Any](), "text", 3, ["a": "b"]] as [Any?] { #expect(OrderTable(value) == nil) }
        #expect(OrderTable(bytes: Data(count: OrderTable.largestFile + 1)) == nil)
    }

    // MARK: Any table

    /// Made-up tables with ties, unknown names and several icons per app. The number of changes is
    /// compared with trying every set of icons that could stay.
    @Test func randomOrdersTakeTheFewestChanges() throws {
        var random = Seeded(state: 1748)
        for _ in 0..<1500 {
            var numbers: [String: Any] = ["module:Clock": 0, "module:ControlCenter": 1]
            var apps: [String] = []
            for app in 0..<Int.random(in: 1...5, using: &random) {
                apps.append("bundle:com.\(app)")
                for icon in 0..<(Int.random(in: 0..<4, using: &random) == 0 ? 2 : 1) {
                    numbers[name("\(app)", icon)] = Double(Int.random(in: 2...12, using: &random)) * 10
                }
            }
            for other in 0..<Int.random(in: 0...3, using: &random) {
                numbers[name("x\(other)")] = Double.random(in: 1...130, using: &random)
            }
            let table = table(numbers)
            let wanted = apps.shuffled(using: &random)
            let groups = wanted.map { table.names(of: $0, ownBundle: "", plainName: "An App") }
            let changed = try #require(OrderPlan.changes(in: table, groups: groups))
            let after = table.setting(changed)

            #expect(after.entries.keys.count == table.entries.count)
            let names = groups.flatMap(\.self)
            #expect(Set(changed.keys).isSubset(of: names))
            for (name, number) in table.numbers where changed[name] == nil { #expect(after.numbers[name] == number) }
            for (left, right) in zip(groups, groups.dropFirst()) {
                #expect(left.map { after.numbers[$0]! }.min()! > right.map { after.numbers[$0]! }.max()!)
            }
            for group in groups {
                let own = group.map { after.numbers[$0]! }
                #expect(own == own.sorted(by: >))
            }
            #expect(Set(changed.values).count == changed.count)
            #expect(changed.values.allSatisfy { $0.isFinite && $0 > 1 && !table.numbers.values.contains($0) })

            let owner = groups.enumerated().flatMap { index, group in group.map { _ in index } }
            var most = 0
            for set in 0..<(1 << names.count) {
                let stay = names.indices.filter { set & (1 << $0) != 0 }
                let fits = zip(stay, stay.dropFirst()).allSatisfy {
                    let left = table.numbers[names[$0]]!, right = table.numbers[names[$1]]!
                    return left > right || (left == right && owner[$0] == owner[$1] && $1 == $0 + 1)
                }
                if fits { most = max(most, stay.count) }
            }
            #expect(changed.count == names.count - most)
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Comparing

    @Test func theIconThatDidNotFollowIsNamedWithItsPlace() {
        #expect(OrderCheck.misplaced(real: ["a", "b", "c", "d"], wanted: ["b", "c", "d", "a"]) == ["a"])
        #expect(OrderCheck.misplaced(real: ["a", "b"], wanted: ["b", "a"], suspects: ["a"]) == ["a"])
        #expect(OrderCheck.misplaced(real: ["a", "b"], wanted: ["b", "a"], suspects: ["b"]) == ["b"])
        #expect(OrderCheck.misplaced(real: ["a", "x", "b", "a"], wanted: ["a", "gone", "b"]) == [])
        let places: [String: String?] = ["a": nil, "c": "b"]
        #expect(OrderCheck.places(of: ["a", "c"], in: ["a", "b", "c"]) == places)
    }

    @Test func allowingTakesOverTheRealOrderOfTheShownIcons() {
        #expect(OrderCheck.takingOver(["a", "hidden", "b", "c"], real: ["c", "new", "a", "b"]) == ["c", "hidden", "a", "b"])
    }

    /// The place Show gives a hidden icon (x, y): behind the neighbour it had, wherever that is in the list.
    @Test func hiddenIconsStayBehindTheirLeftNeighbour() {
        func after(_ order: String, _ real: String, moved: String = "") -> String {
            OrderCheck.following(real.map(String.init), in: order.map(String.init), moved: Set(moved.map(String.init))).joined()
        }
        #expect(after("abxcd", "bcda") == "bxcda")
        #expect(after("abxycd", "bcda") == "bxycda", "two side by side")
        #expect(after("abxcyd", "dabc") == "dabxcy", "two apart")
        #expect(after("xabc", "bca") == "xbca", "at the left end")
        #expect(after("abcx", "cab") == "cabx", "at the right end")
        #expect(after("abcx", "bac") == "bacx")
        // The neighbour itself goes: x stays, behind the next one to the left, or at the left end.
        #expect(after("abxcd", "acdb") == "axcdb")
        #expect(after("axbc", "bca") == "xbca")
        #expect(after("abxcd", "bacd", moved: "b") == "baxcd")
        #expect(after("abxcd", "bacd", moved: "a") == "bxacd")
        #expect(after("abxcd", "abdc", moved: "d") == "abxdc", "dropped beside a hidden one")
        #expect(after("abxcd", "abcd") == "abxcd")
        #expect(after("abxcd", "dcba") .filter { "xy".contains($0) } == "x")
        #expect(after("abx", "az") == "abx", "not a part of the order")
        #expect(after("abx", "aab") == "abx")
    }

    /// Whatever moves, hidden icons keep the order among themselves that the user gave them in the Ice Bar.
    @Test func hiddenIconsKeepTheirOwnOrder() {
        for real in ["dcba", "bdac", "cabd", "dabc", "badc"] {
            let result = OrderCheck.following(real.map(String.init), in: ["y", "a", "x", "b", "z", "c", "d", "w"])
            #expect(result.filter { real.contains($0) }.joined() == real)
            #expect(result.filter { !real.contains($0) } == ["y", "x", "z", "w"])
        }
    }

    @Test func hiddenIconsArePlacedByMacOSsNumbers() {
        let known = ["a": 400.0, "b": 300, "c": 200]
        func placed(_ numbers: [String: Double], _ real: String = "abc", known: [String: Double] = known) -> String {
            OrderCheck.placing(numbers, in: real.map(String.init), known: known).joined()
        }
        #expect(placed(["x": 250]) == "abxc")
        #expect(placed(["x": 250, "y": 280]) == "abyxc")
        #expect(placed(["x": 500, "y": 100]) == "xabcy")
        #expect(placed(["x": 250], "aubc") == "aubxc", "u has no number")
        #expect(placed(["x": 250], "cab") == "cabx", "c was moved, and its number is old")
        #expect(placed(["x": 250], known: [:]) == "abc", "nothing to go by")
    }

    @Test func aNewIconJoinsWhereMacOSPutIt() {
        #expect(OrderCheck.joining(["n"], to: ["a", "h", "b"], real: ["a", "n", "b"]) == ["a", "n", "h", "b"])
        #expect(OrderCheck.joining(["n", "m"], to: ["a", "b"], real: ["n", "m", "a", "b"]) == ["n", "m", "a", "b"])
        #expect(OrderCheck.joining(["n"], to: [], real: ["n"]) == ["n"])
    }

    // MARK: What the user moved

    @Test func onlyAChangeFromWhatWasSeenIsAMove() {
        // x never followed: the profile has it first, the menu bar last. That is no move.
        #expect(OrderMoves.moved(from: ["a", "b", "x"], to: ["a", "b", "x"]).isEmpty)
        #expect(OrderMoves.moved(from: ["a", "b", "c", "x"], to: ["c", "a", "b", "x"]) == ["c"])
        #expect(OrderMoves.applying(["c"], to: ["x", "a", "gone", "b", "c"], real: ["c", "a", "b", "x"]) == ["x", "c", "a", "gone", "b"])
    }

    @Test func ofTwoNeighboursTheOneThatBringsTheNewOrderCounts() {
        for held in [Set<String>(), ["a"], ["b"]] {
            let moved = OrderMoves.moved(from: ["c", "a", "b"], to: ["c", "b", "a"], held: held, for: ["a", "b", "c"])
            #expect(OrderMoves.applying(moved, to: ["a", "b", "c"], real: ["c", "b", "a"]) == ["b", "a", "c"])
        }
    }

    @Test func anIconThatIsAwayStandsWhereItWasWritten() {
        #expect(OrderMoves.afterWrite(real: ["b", "a"], written: ["b", "away", "a"], unmatched: [], seen: ["a", "away", "b"])
            == ["b", "away", "a"])
        #expect(OrderMoves.afterWrite(real: ["b", "a"], written: ["b", "away", "a"], unmatched: ["away"], seen: ["a", "away", "b"])
            == ["b", "a", "away"])
    }

    @MainActor @Test func onlyADragAlongTheMenuBarCounts() {
        let screens = [MenuBarDragWatch.Screen(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), menuBar: 30)]
        let start = CGPoint(x: 500, y: 790)
        #expect(MenuBarDragWatch.isInMenuBar(start, screens: screens))
        #expect(!MenuBarDragWatch.isInMenuBar(CGPoint(x: 500, y: 760), screens: screens))
        #expect(MenuBarDragWatch.isDrag(from: start, to: CGPoint(x: 700, y: 755), screens: screens))
        #expect(!MenuBarDragWatch.isDrag(from: start, to: CGPoint(x: 501, y: 790), screens: screens), "a click")
        #expect(!MenuBarDragWatch.isDrag(from: start, to: CGPoint(x: 700, y: 400), screens: screens), "dropped outside")
    }
}
