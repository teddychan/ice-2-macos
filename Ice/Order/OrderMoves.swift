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

    /// ``moved(from:to:held:)`` for a change `order` takes over. After two neighbours changed places
    /// either could be the one that moved, and in an order that differs from `seen` only one of the two
    /// may bring what the user sees now: that one.
    static func moved(from seen: [String], to real: [String], held: Set<String>, for order: [String]) -> Set<String> {
        let first = moved(from: seen, to: real, held: held)
        guard !first.isEmpty else {
            return first
        }
        let other = moved(from: seen, to: real, held: Set(seen).subtracting(first))
        let before = places(seen)
        /// How many pairs that changed places stand in `order` as they do now.
        func fitting(_ moved: Set<String>) -> Int {
            let after = places(applying(moved, to: order, real: real))
            var count = 0
            for (index, left) in real.enumerated() {
                for right in real[(index + 1)...] {
                    if let a = before[left], let b = before[right], a > b, let c = after[left], let d = after[right], c < d {
                        count += 1
                    }
                }
            }
            return count
        }
        return fitting(other) > fitting(first) ? other : first
    }

    private static func places(_ order: [String]) -> [String: Int] {
        Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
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
