import Foundation

struct MenuBarOrderPlan {
    struct Move: Equatable {
        let item: String
        let after: String?
        let before: String?
    }

    static func moves(current: [String], desired: [String], anchors: Set<String> = []) -> [Move] {
        guard !current.isEmpty else {
            return []
        }
        let visible = Set(current)
        var target: [String] = []
        var seen = Set<String>()
        for id in desired where visible.contains(id) && seen.insert(id).inserted {
            target.append(id)
        }
        for id in current where seen.insert(id).inserted {
            target.append(id)
        }
        guard target != current else {
            return []
        }
        let index = Dictionary(target.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sequence = current.compactMap { index[$0] }
        let unit = current.count + 1
        let weights = current.map { anchors.contains($0) ? unit * (unit + 1) : unit + 1 }
        let staying = Set(
            longestIncreasingSubsequence(sequence, weights: weights).map { current[$0] }
        )
        var placed = staying
        var moves: [Move] = []
        for (position, id) in target.enumerated() where !staying.contains(id) {
            let after = target[..<position].last { placed.contains($0) }
            let before = target[(position + 1)...].first { staying.contains($0) }
            moves.append(Move(item: id, after: after, before: before))
            placed.insert(id)
        }
        return moves
    }

    private static func longestIncreasingSubsequence(_ values: [Int], weights: [Int]) -> [Int] {
        guard !values.isEmpty else {
            return []
        }
        var best = Array(repeating: 0, count: values.count)
        var previous = Array(repeating: -1, count: values.count)
        for position in values.indices {
            best[position] = weights[position]
            for earlier in 0..<position where values[earlier] < values[position] {
                let candidate = best[earlier] + weights[position]
                if candidate > best[position] {
                    best[position] = candidate
                    previous[position] = earlier
                }
            }
        }
        var end = 0
        for position in values.indices where best[position] > best[end] {
            end = position
        }
        var result: [Int] = []
        var cursor = end
        while cursor >= 0 {
            result.append(cursor)
            cursor = previous[cursor]
        }
        return result.reversed()
    }
}
