//
//  StripsLayoutTests.swift
//  IceTests
//

import CoreGraphics
import Testing
@testable import Ice_2

struct StripsLayoutTests {
    private let cell: CGFloat = 28

    /// Room for exactly `count` icons on a line.
    private func width(for count: Int) -> CGFloat {
        CGFloat(count) * cell + 2 * StripLayout.inset.width
    }

    private func layout(_ count: Int, perLine: Int) -> StripLayout {
        StripLayout(widths: Array(repeating: cell, count: count), width: width(for: perLine))
    }

    @Test func iconsStandAtTheRightEnd() {
        let layout = layout(2, perLine: 5)
        #expect(layout.frames.map(\.minX) == [width(for: 5) - 8 - 56, width(for: 5) - 8 - 28])
        #expect(Set(layout.frames.map(\.minY)).count == 1)
    }

    @Test func whatDoesNotFitGoesOnInTheLineAbove() {
        let layout = layout(7, perLine: 5)
        // Two icons on top, and the bottom line is full.
        #expect(layout.frames[1].minY < layout.frames[2].minY)
        #expect(Set(layout.frames[0...1].map(\.minY)).count == 1)
        #expect(Set(layout.frames[2...6].map(\.minY)).count == 1)
        #expect(layout.frames[1].maxX == layout.frames[6].maxX)
        #expect(layout.height == self.layout(5, perLine: 5).height + StripLayout.lineHeight + StripLayout.lineSpacing)
    }

    @Test func aWideClockTakesItsOwnRoom() {
        let layout = StripLayout(widths: [cell, cell, 60], width: 60 + 28 + 16)
        #expect(layout.frames[2].width == 60)
        #expect(layout.frames[1].maxX == layout.frames[2].minX)
        #expect(layout.frames[0].minY < layout.frames[1].minY)
    }

    @Test func anEmptyOrNarrowStripHasAHeight() {
        #expect(StripLayout(widths: [], width: 300).height == layout(1, perLine: 5).height)
        #expect(StripLayout(widths: [], width: 300).insertionIndex(at: .zero, gap: cell) == 0)
        #expect(StripLayout(widths: [cell, cell], width: 0).frames.count == 2)
    }

    @Test func aPointFindsItsIcon() {
        let layout = layout(7, perLine: 5)
        for (index, frame) in layout.frames.enumerated() {
            #expect(layout.index(at: CGPoint(x: frame.midX, y: frame.midY)) == index)
        }
        #expect(layout.index(at: CGPoint(x: 9, y: 10)) == nil)
    }

    @Test func theGapOpensUnderThePointer() {
        let layout = layout(3, perLine: 5)
        for (index, frame) in layout.frames.enumerated() {
            // The gap before an icon is the cell left of it.
            #expect(layout.insertionIndex(at: CGPoint(x: frame.minX - 1, y: 10), gap: cell) == index)
            #expect(layout.insertionIndex(at: CGPoint(x: frame.minX - cell + 1, y: 10), gap: cell) == index)
        }
        #expect(layout.insertionIndex(at: CGPoint(x: 0, y: 10), gap: cell) == 0)
        #expect(layout.insertionIndex(at: CGPoint(x: 999, y: 10), gap: cell) == 3)
    }

    @Test func theLineUnderThePointerCounts() {
        let layout = layout(7, perLine: 5)
        let top = layout.frames[0].midY
        let bottom = layout.frames[6].midY
        #expect(layout.insertionIndex(at: CGPoint(x: 0, y: top), gap: cell) == 0)
        #expect(layout.insertionIndex(at: CGPoint(x: 999, y: top), gap: cell) == 2)
        #expect(layout.insertionIndex(at: CGPoint(x: 0, y: bottom), gap: cell) == 2)
        #expect(layout.insertionIndex(at: CGPoint(x: 999, y: bottom), gap: cell) == 7)
        // Above and below the icons the nearest line counts.
        #expect(layout.insertionIndex(at: CGPoint(x: 999, y: -20), gap: cell) == 2)
        #expect(layout.insertionIndex(at: CGPoint(x: 999, y: 500), gap: cell) == 7)
    }
}
