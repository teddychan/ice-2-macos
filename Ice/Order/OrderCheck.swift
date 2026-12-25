//
//  OrderCheck.swift
//  Ice
//

import Foundation

/// Compares the wanted order with what the menu bar shows. Values only.
enum OrderCheck {
    /// Each id once, at its leftmost place.
    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// The icons that stand wrong: as few as possible, and rather one of `suspects` than another.
    /// Only ids in both lists count. One of `fixed`, which nobody can move, is never the wrong one: they
    /// must stand in the same order in both lists (see ``withFixed(_:in:real:)``).
    static func misplaced(
        real: [String], wanted: [String], suspects: Set<String> = [], fixed: Set<String> = []
    ) -> Set<String> {
        let real = unique(real), wanted = unique(wanted)
        let places = Dictionary(uniqueKeysWithValues: real.enumerated().map { ($1, $0) })
        let both = wanted.filter { places[$0] != nil }
        guard !both.isEmpty else {
            return []
        }
        // The heaviest run that stands right. One more icon always outweighs who is suspected.
        var best: [(weight: Int, previous: Int?)] = []
        for (index, id) in both.enumerated() {
            let before = (0..<index)
                .filter { (places[both[$0]] ?? 0) < (places[id] ?? 0) }
                .max { best[$0].weight < best[$1].weight }
            // A fixed one outweighs all others together.
            let own = fixed.contains(id)
                ? (both.count + 2) * (both.count + 2) : both.count + 1 + (suspects.contains(id) ? 0 : 1)
            best.append(((before.map { best[$0].weight } ?? 0) + own, before))
        }
        var wrong = Set(both)
        var next = best.indices.max { best[$0].weight < best[$1].weight }
        while let index = next {
            wrong.remove(both[index])
            next = best[index].previous
        }
        return wrong
    }

    /// For each of `ids` the icon it stands right of now; nil when it is the leftmost.
    static func places(of ids: Set<String>, in real: [String]) -> [String: String?] {
        var places: [String: String?] = [:]
        for (index, id) in unique(real).enumerated() where ids.contains(id) {
            places.updateValue(index == 0 ? nil : unique(real)[index - 1], forKey: id)
        }
        return places
    }

    /// O11: the icons in the menu bar take its order; every other item keeps its place in the list.
    static func takingOver(_ order: [String], real: [String]) -> [String] {
        let known = Set(order)
        var next = unique(real).filter(known.contains).makeIterator()
        let moving = Set(real)
        return order.map { moving.contains($0) ? next.next() ?? $0 : $0 }
    }

    /// `order` as it can be: the icons Ice 2 can't move stand among each other as in the menu bar.
    /// All others keep their places.
    static func withFixed(_ fixed: Set<String>, in order: [String], real: [String]) -> [String] {
        takingOver(order, real: real.filter(fixed.contains))
    }

    /// O10: each new icon joins behind the nearest icon left of it, or before the nearest one right of it.
    static func joining(_ new: [String], to order: [String], real: [String]) -> [String] {
        let real = unique(real)
        let new = Set(new).subtracting(order)
        var order = order
        for (index, id) in real.enumerated() where new.contains(id) {
            if let left = real[..<index].last(where: order.contains), let place = order.firstIndex(of: left) {
                order.insert(id, at: place + 1)
            } else if let place = real[(index + 1)...].lazy.compactMap({ order.firstIndex(of: $0) }).first {
                order.insert(id, at: place)
            } else {
                order.append(id)
            }
        }
        return order
    }
}
