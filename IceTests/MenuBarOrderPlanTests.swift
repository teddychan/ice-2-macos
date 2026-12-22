import Testing
@testable import Ice_2

struct MenuBarOrderPlanTests {
    @Test func noMovesWhenTheBarMatches() {
        let moves = MenuBarOrderPlan.moves(current: ["a", "b", "c"], desired: ["a", "b", "c"])
        #expect(moves.isEmpty)
    }

    @Test func movesAnItemToTheFront() {
        let moves = MenuBarOrderPlan.moves(current: ["a", "b", "c"], desired: ["c", "a", "b"])
        #expect(moves == [MenuBarOrderPlan.Move(item: "c", after: nil, before: "a")])
    }

    @Test func movesAnItemToTheEnd() {
        let moves = MenuBarOrderPlan.moves(current: ["a", "b", "c"], desired: ["b", "c", "a"])
        #expect(moves == [MenuBarOrderPlan.Move(item: "a", after: "c", before: nil)])
    }

    @Test func keepsVisibleItemsTheOrderDoesNotListAfterTheListedOnes() {
        let moves = MenuBarOrderPlan.moves(current: ["a", "b", "c"], desired: ["b"])
        #expect(moves == [MenuBarOrderPlan.Move(item: "b", after: nil, before: "a")])
    }

    @Test func ignoresOrderEntriesThatAreNotOnScreen() {
        let moves = MenuBarOrderPlan.moves(current: ["a", "b"], desired: ["c", "b", "a"])
        #expect(moves == [MenuBarOrderPlan.Move(item: "b", after: nil, before: "a")])
    }

    @Test func movesTheSmallestSetThatFixesTheOrder() {
        let moves = MenuBarOrderPlan.moves(
            current: ["a", "b", "c", "d", "e"],
            desired: ["a", "c", "b", "d", "e"]
        )
        #expect(moves == [MenuBarOrderPlan.Move(item: "c", after: "a", before: "b")])
    }

    @Test func anchorsStayPutWhileOtherItemsMoveAroundThem() {
        let moves = MenuBarOrderPlan.moves(
            current: ["anchor", "a", "b"],
            desired: ["a", "b", "anchor"],
            anchors: ["anchor"]
        )
        #expect(moves == [
            MenuBarOrderPlan.Move(item: "a", after: nil, before: "anchor"),
            MenuBarOrderPlan.Move(item: "b", after: "a", before: "anchor"),
        ])
    }
}
