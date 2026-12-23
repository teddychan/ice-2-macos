//
//  IceBarClickCloseTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

struct IceBarClickCloseTests {
    @Test @MainActor func onlyEscapeClosesTheBarAndConsumesTheKey() {
        var closes = 0
        let delete = IceBarPanel.handleKeyDown(51) { closes += 1 }
        #expect(!delete)
        #expect(closes == 0)
        let escape = IceBarPanel.handleKeyDown(53) { closes += 1 }
        #expect(escape)
        #expect(closes == 1)
    }

    /// The Ice icon is clicked while the bar is closed: does the bar open?
    private func release(_ click: inout IceBarClickClose, onLeft: Bool) -> Bool {
        click.iconClickOpens(onLeftRelease: onLeft)
    }

    @Test func aClickOnTheIconOpensTheBar() {
        var click = IceBarClickClose()
        #expect(release(&click, onLeft: true))
    }

    @Test func theIconsOwnToggleClosingTheBarLeavesTheNextClickToOpenIt() {
        var click = IceBarClickClose()
        #expect(release(&click, onLeft: true))
        click.forget()
        #expect(release(&click, onLeft: true))
    }

    @Test func theReleaseOfTheLeftPressThatClosedTheBarDoesNotReopenIt() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        #expect(!release(&click, onLeft: true))
        #expect(release(&click, onLeft: true))
    }

    /// There is no clock: a press held for seconds is still the closing press when it is released.
    @Test func aLongPressThatClosedTheBarDoesNotReopenItOnRelease() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        Thread.sleep(forTimeInterval: 1.2)
        #expect(!release(&click, onLeft: true))
    }

    /// A click beside the icon closes the bar; a new click on the icon right after opens it.
    @Test func aSeparateClickRightAfterTheClosingOneOpensTheBar() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        click.forget()
        #expect(release(&click, onLeft: true))
    }

    @Test func aRightClickThatClosedTheBarLeavesTheNextLeftClickToOpenIt() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: false)
        #expect(release(&click, onLeft: true))
    }

    @Test func aToggleThatIsNotAMouseReleaseOpensTheBar() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        #expect(release(&click, onLeft: false))
    }

    /// The reported macOS 27 sequence: the global monitor's left press closes the bar, then the
    /// same press reaches the Ice icon's own window as a local event before the icon's release.
    @Test func theClosingPressDeliveredAgainToTheIconDoesNotReopenTheBar() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        click.pressed(.local(onIceIcon: true))
        #expect(!release(&click, onLeft: true))
    }

    /// Every click on the icon arrives twice: a global press, then the same press as a local one.
    @Test func aNewIconClickAfterTheClosingOneOpensTheBar() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        click.pressed(.local(onIceIcon: true))
        #expect(!release(&click, onLeft: true))
        click.pressed(.global)
        click.pressed(.local(onIceIcon: true))
        #expect(release(&click, onLeft: true))
    }

    @Test func aClosingPressReleasedAwayFromTheIconDoesNotBlockTheNextIconClick() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        click.pressed(.global)
        click.pressed(.local(onIceIcon: true))
        #expect(release(&click, onLeft: true))
    }

    @Test func aPressInAnotherIceWindowEndsTheClosingPress() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: true)
        click.pressed(.local(onIceIcon: false))
        #expect(release(&click, onLeft: true))
    }

    @Test func aRightPressThatClosedTheBarDoesNotBlockTheNextIconClick() {
        var click = IceBarClickClose()
        click.closed(byLeftPress: false)
        click.pressed(.global)
        click.pressed(.local(onIceIcon: true))
        #expect(release(&click, onLeft: true))
    }
}
