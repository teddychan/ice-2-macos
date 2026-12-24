//
//  StripLayout.swift
//  Ice
//

import CoreGraphics

/// Where the icons of one strip are drawn. Lines are filled from the right end, as the menu bar
/// is: the bottom line is the right end, and what doesn't fit goes on in the line above.
struct StripLayout: Equatable {
    static let lineHeight: CGFloat = 28
    static let lineSpacing: CGFloat = 2
    static let inset = CGSize(width: 8, height: 3)

    /// One per width, in the same order, inside a strip whose top left corner is zero.
    let frames: [CGRect]
    let height: CGFloat

    init(widths: [CGFloat], width: CGFloat) {
        let room = max(width - 2 * Self.inset.width, 0)
        // The line of each icon, counted from the bottom.
        var line = 0
        var used: CGFloat = 0
        var places: [(line: Int, right: CGFloat)] = []
        for cell in widths.reversed() {
            if used > 0, used + cell > room {
                line += 1
                used = 0
            }
            places.append((line, used))
            used += cell
        }
        let lines = line + 1
        frames = zip(widths, places.reversed()).map { cell, place in
            CGRect(
                x: width - Self.inset.width - place.right - cell,
                y: Self.inset.height + CGFloat(lines - 1 - place.line) * (Self.lineHeight + Self.lineSpacing),
                width: cell,
                height: Self.lineHeight
            )
        }
        height = 2 * Self.inset.height + CGFloat(lines) * Self.lineHeight + CGFloat(lines - 1) * Self.lineSpacing
    }

    /// The icon at a point; nil next to the icons.
    func index(at point: CGPoint) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }

    /// Where an icon dropped at `point` goes among the icons laid out here, which don't include
    /// it. `gap` is its width. The gap then opens under the pointer: everything left of it shifts
    /// left by that width.
    func insertionIndex(at point: CGPoint, gap: CGFloat) -> Int {
        guard let first = frames.first, let last = frames.last else {
            return 0
        }
        let step = Self.lineHeight + Self.lineSpacing
        let y = min(max(point.y, first.minY), last.maxY - 1)
        let row = ((y - first.minY) / step).rounded(.down)
        let top = first.minY + row * step
        let before = frames.filter { $0.minY < top - 1 }.count
        let line = frames.filter { abs($0.minY - top) < 1 }
        return before + line.filter { $0.midX < point.x + gap / 2 }.count
    }
}
