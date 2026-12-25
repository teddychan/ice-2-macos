//
//  OrderPlan.swift
//  Ice
//

import Foundation

/// Works out the fewest numbers to change so that the icons stand in the wanted order.
///
/// Every entry that isn't to be ordered keeps its number, and new numbers are distinct from all
/// numbers in the table, so an icon Ice 2 doesn't know never ends up level with another.
enum OrderPlan {
    /// A usual distance between two icons, for a place with nothing further left.
    private static let step = 32.0

    /// `groups` are the names of each item, items and names from left to right. Names in `renewing`
    /// get a new number even if theirs is right. `walls` are the empty groups of icons that are in the
    /// menu bar and can't be moved. Their numbers aren't known, so next to one only the place right
    /// beside a known icon is certain. Nil when no such numbers exist.
    static func changes(
        in table: OrderTable, groups: [[String]], renewing: Set<String> = [], walls: Set<Int> = []
    ) -> [String: Double]? {
        var names: [(name: String, group: Int, number: Double)] = []
        for (group, members) in groups.enumerated() {
            for name in members {
                guard let number = table.numbers[name] else {
                    return nil
                }
                names.append((name, group, number))
            }
        }
        guard !names.isEmpty else {
            return [:]
        }
        let rightEnd = table.numbers.filter { OrderTable.isRightEnd($0.key) }.values.sorted()
        let room = Room(taken: Set(table.numbers.values).sorted())

        /// Numbers for the names between two that stay; -1 and `names.count` stand for the ends.
        func fill(_ left: Int, _ right: Int) -> [Double]? {
            let count = right - left - 1
            let high = left < 0 ? nil : names[left].number
            if count == 0 {
                guard let high, right < names.count else {
                    return []
                }
                let low = names[right].number
                return high > low || (high == low && names[left].group == names[right].group) ? [] : nil
            }
            // New places are left of the clock and Control Center.
            let low = right < names.count ? names[right].number : rightEnd.last { $0 < high ?? .infinity } ?? 0
            let start = left < 0 ? -1 : names[left].group, end = right < names.count ? names[right].group : groups.count
            let between = walls.filter { start < $0 && $0 < end }
            if let first = between.min(), let last = between.max() {
                let run = names[(left + 1)..<right]
                let before = run.count { $0.group < first }, after = run.count { $0.group > last }
                guard
                    before + after == count,
                    let numbers = before == 0 ? [] : room.numbers(before, above: low, below: high, side: .left),
                    let others = after == 0 ? [] : room.numbers(after, above: low, below: high, side: .right),
                    numbers.last ?? .infinity > others.first ?? -1
                else {
                    return nil
                }
                return numbers + others
            }
            let side: Room.Side = if left >= 0, names[left].group == names[left + 1].group {
                .left
            } else if right < names.count, names[right].group == names[right - 1].group {
                .right
            } else {
                .widest
            }
            return room.numbers(count, above: low, below: high, side: side)
        }

        // The longest run that can stay: for each name that stays, the best one that stays before it.
        var best = [(kept: Int, previous: Int)?](repeating: nil, count: names.count + 1)
        for right in 0...names.count {
            if right < names.count, renewing.contains(names[right].name) {
                continue
            }
            for left in (-1..<right).reversed() {
                guard let kept = left < 0 ? 0 : best[left]?.kept, kept + 1 > best[right]?.kept ?? 0 else {
                    continue
                }
                if fill(left, right) != nil {
                    best[right] = (kept + 1, left)
                }
            }
        }

        var changes: [String: Double] = [:]
        var right = names.count
        while right >= 0 {
            guard let left = best[right]?.previous, let numbers = fill(left, right) else {
                return nil
            }
            for (offset, number) in numbers.enumerated() {
                changes[names[left + 1 + offset].name] = number
            }
            right = left
        }
        return changes
    }

    /// The free places between the numbers already taken.
    private struct Room {
        enum Side { case left, right, widest }

        /// From small to large.
        let taken: [Double]

        /// `count` numbers from large to small, all in one gap so that nothing stands between them.
        func numbers(_ count: Int, above low: Double, below high: Double?, side: Side) -> [Double]? {
            var edges = [low]
            edges += taken[firstIndex(above: low)...].prefix { $0 < high ?? .infinity }
            if let high {
                guard high > low else {
                    return nil
                }
                edges.append(high)
            } else if side != .right || edges.count == 1 {
                let top = edges[edges.count - 1]
                let end = top + OrderPlan.step * Double(count + 1)
                if end <= OrderTable.largestNumber, let numbers = split(count, top, end) {
                    return numbers
                }
            }
            var gaps = Array(zip(edges, edges.dropFirst()))
            switch side {
            case .left: gaps.reverse()
            case .right: break
            case .widest: gaps.sort { $0.1 - $0.0 > $1.1 - $1.0 }
            }
            for gap in gaps {
                if let numbers = split(count, gap.0, gap.1) {
                    return numbers
                }
            }
            guard high == nil, side == .right else {
                return nil
            }
            return numbers(count, above: low, below: nil, side: .widest)
        }

        private func firstIndex(above low: Double) -> Int {
            var start = 0, end = taken.count
            while start < end {
                let middle = (start + end) / 2
                if taken[middle] > low { end = middle } else { start = middle + 1 }
            }
            return start
        }

        /// Even places inside a gap, as whole numbers where they fit.
        private func split(_ count: Int, _ low: Double, _ high: Double) -> [Double]? {
            let even = (1...count).map { low + (high - low) * Double($0) / Double(count + 1) }
            for numbers in [even.map { $0.rounded() }, even] {
                // Still apart if macOS keeps them with less precision.
                let all = ([low] + numbers + [high]).map { Float($0) }
                if zip(all, all.dropFirst()).allSatisfy({ $0 < $1 }) {
                    return numbers.reversed()
                }
            }
            return nil
        }
    }
}
