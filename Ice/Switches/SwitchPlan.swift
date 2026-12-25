//
//  SwitchPlan.swift
//  Ice
//

import Foundation

/// What Ice 2 knows about the switches only while it runs.
struct SwitchSession: Equatable {
    /// Hidden by choice and seen off since the launch.
    var seenOff: Set<String> = []
    /// Of those, the ones found on again: the user or macOS did that, so they stay on (K7).
    var leftOn: Set<String> = []
    /// Turned on by Ice 2 while its icon is open from the Ice Bar. The record keeps them.
    var revealed: Set<String> = []
    /// Not turned off although Ice 2 tried. Tried again at the next change, not by itself.
    var refused: Set<String> = []

    /// Forgets switches that aren't hidden by choice any more: a new choice starts afresh.
    mutating func keepOnly(_ ids: Set<String>) {
        seenOff.formIntersection(ids)
        leftOn.formIntersection(ids)
        refused.formIntersection(ids)
    }

    mutating func forget(_ id: String) {
        seenOff.remove(id)
        leftOn.remove(id)
        revealed.remove(id)
        refused.remove(id)
    }
}

/// Which switches to turn: choices, switches and record in, changes out. Every id is a row's.
struct SwitchPlan: Equatable {
    var turnOff: Set<String> = []
    /// Get the recorded value back, and leave the record (K3).
    var handBack: Set<String> = []
    /// Get the recorded value back for a while, and stay in the record.
    var reveal: Set<String> = []
    /// Leave the record as they are: someone else changed them, or macOS dropped them.
    var forget: Set<String> = []
    /// Hidden by choice, turned on by someone else while Ice 2 ran (K7).
    var leaveOn: Set<String> = []

    init(
        wanted: Set<String>,
        revealing: String?,
        record: [String: SwitchValue],
        session: SwitchSession,
        status: (String) -> SwitchStatus
    ) {
        for id in wanted.union(record.keys) {
            let isRecorded = record[id] != nil, now = status(id)
            // Ice 2 turned it on, so whoever turned it off since then wasn't Ice 2.
            if now == .off, session.revealed.contains(id) {
                if isRecorded { forget.insert(id) }
            } else if wanted.contains(id), id == revealing {
                if now == .off, isRecorded { reveal.insert(id) }
                // On already, and not by Ice 2: as for any other item, nothing is owed.
                if now == .on, !session.revealed.contains(id) {
                    if session.seenOff.contains(id) { leaveOn.insert(id) }
                    if isRecorded { forget.insert(id) }
                }
            } else if wanted.contains(id) {
                // An entry that is gone may come back as it was, so the record keeps it.
                guard now == .on else { continue }
                if session.revealed.contains(id) {
                    turnOff.insert(id)
                } else if session.leftOn.contains(id) || session.seenOff.contains(id) {
                    leaveOn.insert(id)
                    if isRecorded { forget.insert(id) }
                } else if session.refused.contains(id) {
                    // Still on some time after the try: nothing is owed.
                    if isRecorded { forget.insert(id) }
                } else {
                    turnOff.insert(id)
                }
            } else {
                switch now {
                case .off: handBack.insert(id)
                case .on, .gone: forget.insert(id)
                case .unclear:
                    // A macOS item with a value nobody knows is off no more. An app's entry may
                    // only be unreadable for now.
                    if MacItemSwitch.byItemID[id] != nil { forget.insert(id) }
                }
            }
        }
    }
}
