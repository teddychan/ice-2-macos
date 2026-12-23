//
//  IceBarClickClose.swift
//  Ice
//

/// Tells the release of the press that closed the Ice Bar apart from a new click on the Ice icon.
///
/// The Ice Bar closes on a mouse press and the Ice icon toggles it on the release, so the release
/// of a left press that closed the bar must not reopen it. That press is remembered until its
/// release reaches the icon or another press starts, with no time or distance limit.
///
/// macOS 27 delivers a press on the icon twice: first to global monitors, then to the icon's own
/// window as a local event with a later timestamp. So a local press on the icon is never a new one.
struct IceBarClickClose {
    /// How a press reached Ice 2: seen by a global monitor, or by a local one in its own windows.
    enum Press {
        case global
        case local(onIceIcon: Bool)
    }

    private(set) var closingPressHeld = false

    /// A press closed the Ice Bar. Only a left press ends in an icon release that toggles.
    mutating func closed(byLeftPress: Bool) {
        closingPressHeld = byLeftPress
    }

    /// A press arrived after the closing one.
    mutating func pressed(_ press: Press) {
        if case .local(onIceIcon: true) = press {
            return // A press the global monitor has already reported.
        }
        forget()
    }

    /// Another press started, or the bar closed some other way: the closing press is over.
    mutating func forget() {
        closingPressHeld = false
    }

    /// The Ice icon was clicked while the bar is closed. False only for the closing press's own
    /// left release, which should leave the bar closed.
    mutating func iconClickOpens(onLeftRelease: Bool) -> Bool {
        defer { closingPressHeld = false }
        return !(closingPressHeld && onLeftRelease)
    }
}
