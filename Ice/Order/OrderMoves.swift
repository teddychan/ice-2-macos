//
//  OrderMoves.swift
//  Ice
//

import Foundation

/// What the user moved in the menu bar, told from the order it had before. Values only.
///
/// `seen` is that order: the menu bar as Ice 2 last saw it, or left it after a write. Only a change
/// from it is the user's. The profile can differ from the menu bar for other reasons, such as an
/// icon macOS refused to move, and those are no moves.
enum OrderMoves {
    /// The icons that stand elsewhere than before: as few as possible. Where two could be the one
    /// that moved, rather one of `held`, which didn't stand where the profile has it anyway.
    static func moved(from seen: [String], to real: [String], held: Set<String> = []) -> Set<String> {
        OrderCheck.misplaced(real: real, wanted: seen, suspects: held)
    }

    /// `order` with the icons of `moved` where the menu bar has them. All others keep their places
    /// among each other, those that aren't in the menu bar included.
    static func applying(_ moved: Set<String>, to order: [String], real: [String]) -> [String] {
        OrderCheck.joining(Array(moved), to: order.filter { !moved.contains($0) }, real: real)
    }

    /// The order after a write: what the menu bar shows, moved or not. An icon that isn't in it
    /// stands where it was written, and one that can't be written where it was before.
    static func afterWrite(real: [String], written: [String], unmatched: Set<String>, seen: [String]) -> [String] {
        let order = OrderCheck.joining(written.filter { !unmatched.contains($0) }, to: real, real: written)
        return OrderCheck.joining(seen, to: order, real: seen)
    }
}
