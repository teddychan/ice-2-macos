//
//  IceBarClickClose.swift
//  Ice
//

/// Tells the release of the press that closed the Ice Bar apart from a new click on the Ice icon.
///
/// The Ice Bar closes on a mouse press and the Ice icon toggles it on the release, so the release
/// of a left press that closed the bar must not reopen it. That press is remembered until its
/// release reaches the icon or another press starts, with no time or distance limit.
struct IceBarClickClose {
    private var closingPressHeld = false

    /// A press closed the Ice Bar. Only a left press ends in an icon release that toggles.
    mutating func closed(byLeftPress: Bool) {
        closingPressHeld = byLeftPress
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
