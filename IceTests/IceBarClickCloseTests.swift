//
//  IceBarClickCloseTests.swift
//  IceTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Ice_2

struct IceBarClickCloseTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1000)
    private let icon = CGPoint(x: 1500, y: 1070)

    private func previous(at location: CGPoint = CGPoint(x: 1500, y: 1070), ago: TimeInterval = 0.1)
        -> (time: Date, location: CGPoint) {
        (time: now.addingTimeInterval(-ago), location: location)
    }

    @Test func aFirstClickOpensTheBar() {
        #expect(!IceBarClickClose.isSameClick(previous: nil, now: now, mouse: icon))
    }

    @Test func theMouseUpOfTheClosingClickDoesNotReopen() {
        #expect(IceBarClickClose.isSameClick(previous: previous(), now: now, mouse: icon))
    }

    @Test func aLittleDriftBetweenMouseDownAndMouseUpStillCounts() {
        let mouse = CGPoint(x: icon.x + 4, y: icon.y - 3)
        #expect(IceBarClickClose.isSameClick(previous: previous(), now: now, mouse: mouse))
    }

    @Test func aClickFarFromTheClosingOneOpens() {
        let mouse = CGPoint(x: icon.x + 200, y: icon.y)
        #expect(!IceBarClickClose.isSameClick(previous: previous(), now: now, mouse: mouse))
    }

    @Test func aClickLongAfterTheClosingOneOpens() {
        #expect(!IceBarClickClose.isSameClick(previous: previous(ago: 2), now: now, mouse: icon))
    }

    @Test func aClosingClickFromTheFutureDoesNotCount() {
        #expect(!IceBarClickClose.isSameClick(previous: previous(ago: -1), now: now, mouse: icon))
    }
}
