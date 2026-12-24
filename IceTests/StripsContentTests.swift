//
//  StripsContentTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

struct StripsContentTests {
    private static let iceIcon = "bundle:com.dragonapp.ice"

    private func item(_ name: String, _ place: StripPlace, canBeOrdered: Bool = true) throws -> StripItem {
        StripItem(
            try #require(MenuBarItem(id: "bundle:\(name)", name: name)),
            name: name,
            place: place,
            canBeOrdered: canBeOrdered
        )
    }

    /// Shown: a, b, Ice, c. Hidden: x, y. Invisible: z. The strips' items are mixed in the order.
    private func content(lockedOrder: [String]? = nil) throws -> StripsContent {
        StripsContent(
            profile: "work",
            items: [
                try item("a", .shown), try item("x", .hidden), try item("b", .shown),
                .iceIcon(id: Self.iceIcon, name: "Ice 2"),
                try item("z", .invisible), try item("c", .shown), try item("y", .hidden),
            ],
            lockedOrder: lockedOrder
        )
    }

    private func names(_ content: StripsContent, _ place: StripPlace) -> [String] {
        content.items(in: place).map { $0.kind == .iceIcon ? "Ice" : $0.name }
    }

    // MARK: What the strips hold

    @Test func eachItemIsInItsStripInTheProfilesOrder() throws {
        let content = try content()
        #expect(names(content, .shown) == ["a", "b", "Ice", "c"])
        #expect(names(content, .hidden) == ["x", "y"])
        #expect(names(content, .invisible) == ["z"])
    }

    @Test func controlCenterAndTheClockEndShownAndAreNotCounted() throws {
        let content = try content()
        #expect(content.drawnItems(in: .shown).suffix(2).map(\.kind) == [.controlCenter, .clock])
        #expect(content.drawnItems(in: .hidden).count == 2)
        #expect(content.position(of: "bundle:c") == RowPosition(place: 4, count: 4))
        #expect(content.position(of: "fixed:clock") == nil)
    }

    @Test func anItemGivenTwiceIsShownOnce() throws {
        let content = StripsContent(profile: "work", items: [try item("a", .shown), try item("a", .hidden)])
        #expect(content.items.count == 1)
        #expect(names(content, .shown) == ["a"])
    }

    @Test func theChoicesAndTheStripsMatch() {
        for place in StripPlace.allCases {
            #expect(StripPlace(place.visibility) == place)
        }
    }

    // MARK: Dropping

    @Test func aDropWithinAStripChangesOnlyTheOrder() throws {
        let content = try content()
        let change = try #require(content.dropping("bundle:a", in: .shown, at: 1))
        #expect(change.place == nil)
        #expect(change.move == ProfileMove(profile: "work", item: "bundle:a", place: .before(Self.iceIcon)))
        let after = content.applying(change)
        #expect(names(after, .shown) == ["b", "a", "Ice", "c"])
        #expect(names(after, .hidden) == ["x", "y"])
    }

    @Test func aDropInAnotherStripChangesTheChoiceAndLandsInTheGap() throws {
        let content = try content()
        let change = try #require(content.dropping("bundle:b", in: .hidden, at: 1))
        #expect(change.place == .hidden)
        let after = content.applying(change)
        #expect(names(after, .shown) == ["a", "Ice", "c"])
        #expect(names(after, .hidden) == ["x", "b", "y"])
    }

    @Test func aDropAtTheEndOrPastItLandsLeftOfControlCenter() throws {
        let content = try content()
        for index in [3, 4, 99] {
            let change = try #require(content.dropping("bundle:a", in: .shown, at: index))
            let after = content.applying(change)
            #expect(names(after, .shown) == ["b", "Ice", "c", "a"])
            #expect(after.drawnItems(in: .shown).last?.kind == .clock)
        }
    }

    @Test func aDropInAnEmptyStripWorks() throws {
        let content = StripsContent(profile: "work", items: [try item("a", .shown), try item("b", .shown)])
        let change = try #require(content.dropping("bundle:a", in: .invisible, at: 0))
        #expect(change == StripsChange(profile: "work", item: "bundle:a", place: .invisible))
        #expect(names(content.applying(change), .invisible) == ["a"])
    }

    @Test func aDropWhereItWasChangesNothing() throws {
        let content = try content()
        #expect(content.dropping("bundle:b", in: .shown, at: 1) == nil)
        #expect(content.dropping("bundle:c", in: .shown, at: 9) == nil)
    }

    @Test func theIceIconMovesInShownAndNeverLeavesIt() throws {
        let content = try content()
        let change = try #require(content.dropping(Self.iceIcon, in: .shown, at: 0))
        #expect(names(content.applying(change), .shown) == ["Ice", "a", "b", "c"])
        for place in [StripPlace.hidden, .invisible] {
            #expect(content.dropping(Self.iceIcon, in: place, at: 0) == nil)
            #expect(content.choosing(place, for: Self.iceIcon) == nil)
            #expect(content.landing(of: Self.iceIcon, in: place, at: 0) == nil)
        }
    }

    @Test func theClockAndControlCenterNeverMove() throws {
        let content = try content()
        for item in StripItem.fixedItems {
            #expect(!content.canRearrange(item.id))
            #expect(content.dropping(item.id, in: .shown, at: 0) == nil)
            #expect(content.dropping(item.id, in: .hidden, at: 0) == nil)
            #expect(content.choosing(.hidden, for: item.id) == nil)
            #expect(content.stepping(item.id, .back) == nil)
        }
    }

    @Test func anIconIceCannotMoveStaysInShownButCanBeHidden() throws {
        let content = StripsContent(
            profile: "work",
            items: [try item("a", .shown, canBeOrdered: false), try item("b", .shown), try item("x", .hidden)]
        )
        #expect(content.stepping("bundle:a", .forward) == nil)
        #expect(content.dropping("bundle:a", in: .shown, at: 1) == nil)
        let change = try #require(content.dropping("bundle:a", in: .hidden, at: 1))
        #expect(names(content.applying(change), .hidden) == ["x", "a"])
        // The others are arranged around it.
        #expect(content.stepping("bundle:b", .back) != nil)
    }

    @Test func theGapIsWhereTheIconLands() throws {
        let content = try content()
        for place in StripPlace.allCases {
            for index in 0...5 {
                let landing = try #require(content.landing(of: "bundle:b", in: place, at: index))
                let after = content.dropping("bundle:b", in: place, at: index).map(content.applying) ?? content
                #expect(after.items(in: place)[landing].id == "bundle:b")
            }
        }
    }

    // MARK: Rows

    @Test func aRowDroppedOnAnotherTakesItsPlace() throws {
        let content = try content()
        let down = try #require(content.dropping("bundle:a", onto: Self.iceIcon))
        #expect(names(content.applying(down), .shown) == ["b", "Ice", "a", "c"])
        let up = try #require(content.dropping("bundle:c", onto: "bundle:b"))
        #expect(names(content.applying(up), .shown) == ["a", "c", "b", "Ice"])
        let across = try #require(content.dropping("bundle:a", onto: "bundle:y"))
        #expect(names(content.applying(across), .hidden) == ["x", "a", "y"])
        #expect(content.dropping("bundle:a", onto: "bundle:a") == nil)
        #expect(content.dropping("bundle:a", onto: "bundle:gone") == nil)
    }

    // MARK: Keys, menu and choices

    @Test func movingLeftAndRightGoesOneIconAndStopsAtTheEnds() throws {
        let content = try content()
        let right = try #require(content.stepping("bundle:a", .forward))
        #expect(names(content.applying(right), .shown) == ["b", "a", "Ice", "c"])
        let left = try #require(content.stepping("bundle:c", .back))
        #expect(names(content.applying(left), .shown) == ["a", "b", "c", "Ice"])
        #expect(content.stepping("bundle:a", .back) == nil)
        #expect(content.stepping("bundle:c", .forward) == nil)
        #expect(content.stepping("bundle:z", .back) == nil)
    }

    @Test func aChoiceKeepsThePlaceInTheOrder() throws {
        let content = try content()
        let change = try #require(content.choosing(.hidden, for: "bundle:b"))
        #expect(change.move == nil)
        let after = content.applying(change)
        #expect(names(after, .hidden) == ["x", "b", "y"])
        #expect(after.items.map(\.id) == content.items.map(\.id))
        #expect(content.choosing(.shown, for: "bundle:b") == nil)
    }

    @Test func arrowKeysReachEveryIconAndTheClock() throws {
        let content = try content()
        #expect(content.neighbour(of: nil, in: .shown, .forward) == "bundle:a")
        #expect(content.neighbour(of: nil, in: .shown, .back) == "fixed:clock")
        #expect(content.neighbour(of: "bundle:c", in: .shown, .forward) == "fixed:controlCenter")
        #expect(content.neighbour(of: "fixed:clock", in: .shown, .forward) == nil)
        // The selected icon is in another strip.
        #expect(content.neighbour(of: "bundle:a", in: .hidden, .forward) == "bundle:x")
    }

    // MARK: Locked

    @Test func lockedShownFollowsTheMenuBarWithClosedAppsFirst() throws {
        // b isn't in the menu bar now. An id of another strip or an unknown one doesn't matter.
        let content = try content(lockedOrder: ["bundle:c", "bundle:other", "bundle:x", Self.iceIcon, "bundle:a"])
        #expect(names(content, .shown) == ["b", "c", "Ice", "a"])
        #expect(names(content, .hidden) == ["x", "y"])
    }

    @Test func lockedShownCannotBeRearranged() throws {
        let content = try content(lockedOrder: ["bundle:c", "bundle:a"])
        #expect(content.isOrderLocked)
        #expect(content.dropping("bundle:a", in: .shown, at: 0) == nil)
        #expect(content.landing(of: "bundle:a", in: .shown, at: 0) == nil)
        #expect(content.stepping("bundle:a", .back) == nil)
        #expect(content.stepping(Self.iceIcon, .forward) == nil)
    }

    @Test func whileLockedHiddenCanBeRearrangedAndIconsChangeStrips() throws {
        let content = try content(lockedOrder: ["bundle:c", "bundle:a", "bundle:b"])
        let swap = try #require(content.stepping("bundle:x", .forward))
        #expect(names(content.applying(swap), .hidden) == ["y", "x"])

        let hide = try #require(content.dropping("bundle:a", in: .hidden, at: 0))
        #expect(names(content.applying(hide), .hidden) == ["a", "x", "y"])

        // The menu bar decides where a shown icon stands, so the profile's order stays.
        let show = try #require(content.dropping("bundle:x", in: .shown, at: 2))
        #expect(show == StripsChange(profile: "work", item: "bundle:x", place: .shown))
    }

    // MARK: Late changes

    @Test func aChangeForAnotherProfileOrAGoneItemDoesNothing() throws {
        let content = try content()
        let other = StripsChange(profile: "home", item: "bundle:a", place: .hidden)
        #expect(content.applying(other) == content)
        let gone = StripsChange(profile: "work", item: "bundle:gone", place: .hidden)
        #expect(content.applying(gone) == content)
        #expect(content.dropping("bundle:gone", in: .hidden, at: 0) == nil)
        #expect(content.position(of: "bundle:gone") == nil)
    }

    // MARK: Text

    @MainActor
    @Test func theNotesSayWhatMacOSDid() throws {
        try withEnglish {
            var moved = try item("a", .shown)
            moved.notes = ["Not running. Applies when it opens."]
            moved.mark = .didNotMove(rightOf: "Slack")
            #expect(moved.allNotes(isOrderLocked: false) == [
                "macOS didn’t move this icon. In the menu bar it’s still right of Slack.",
                "Not running. Applies when it opens.",
            ])
            #expect(moved.allNotes(isOrderLocked: false, short: true).first == "macOS didn’t move this icon.")
            moved.mark = .didNotMove(rightOf: nil)
            #expect(moved.allNotes(isOrderLocked: false).first == "macOS didn’t move this icon.")

            let unmatched = try item("b", .shown, canBeOrdered: false)
            #expect(unmatched.allNotes(isOrderLocked: false) == ["Ice 2 can’t move this icon."])
            // While the order is locked, that goes for every icon.
            #expect(unmatched.allNotes(isOrderLocked: true).isEmpty)
            #expect(StripItem.fixedItems[1].displayName == "Clock")
        }
    }

    @MainActor
    @Test func voiceOverSaysNameStripAndPlace() throws {
        try withEnglish {
            let content = try content()
            #expect(content.announcement(for: "bundle:b") == "b, Shown, 2 of 4")
            #expect(content.announcement(for: "bundle:y") == "y, Hidden, 2 of 2")
            #expect(content.positionText(of: "bundle:z") == "Invisible, 1 of 1")
            #expect(content.announcement(for: "fixed:clock") == nil)
        }
    }
}
