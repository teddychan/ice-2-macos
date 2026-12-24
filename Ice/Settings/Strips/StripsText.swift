//
//  StripsText.swift
//  Ice
//

import DragonKit
import Foundation

// The words the strips and the list share, on screen and for VoiceOver.

@MainActor
extension StripPlace {
    var title: String { L("app.strips.\(rawValue)") }

    /// What VoiceOver and the line under the strips say, such as "Shown, 2 of 16".
    func positionText(_ position: RowPosition) -> String {
        String(format: L("app.strips.\(rawValue).position"), position.place, position.count)
    }

    /// The choice that puts an item here: Show, Hide or Invisible.
    var choiceTitle: String {
        switch self {
        case .shown: L("app.general.items.show")
        case .hidden: L("app.general.items.hide")
        case .invisible: L("app.general.items.invisible")
        }
    }

    func detail(isLocked: Bool, inList: Bool = false) -> String {
        guard self == .shown else {
            return L("app.strips.\(rawValue).detail")
        }
        if isLocked {
            return L("app.strips.shown.locked")
        }
        return L(inList ? "app.strips.shown.listDetail" : "app.strips.shown.detail")
    }

    /// What an empty strip says. Shown always has the clock.
    var emptyText: String? {
        self == .shown ? nil : L("app.strips.\(rawValue).empty")
    }
}

@MainActor
extension StripItem {
    var displayName: String {
        switch kind {
        case .clock: L("app.strips.clock")
        case .controlCenter: L("app.strips.controlCenter")
        case .item, .iceIcon: name
        }
    }

    /// Everything there is to say about it: what macOS did with it, then its own notes. The list
    /// has room only for the short form.
    func allNotes(isOrderLocked: Bool, short: Bool = false) -> [String] {
        if isFixed {
            return [L("app.strips.fixedNote")]
        }
        var all: [String] = []
        if case let .didNotMove(neighbour) = mark {
            if let neighbour, !short {
                all.append(String(format: L("app.order.didNotMove.rightOf"), neighbour))
            } else {
                all.append(L("app.order.didNotMove"))
            }
        } else if place == .shown, !isOrderLocked, !canBeOrdered {
            all.append(L("app.order.cannotMove"))
        }
        return all + notes
    }
}

@MainActor
extension StripsContent {
    func positionText(of id: String) -> String? {
        guard let item = self[id], let position = position(of: id) else {
            return nil
        }
        return item.place.positionText(position)
    }

    /// What VoiceOver says after a change, such as "Dropbox, Shown, 3 of 16".
    func announcement(for id: String) -> String? {
        guard let item = self[id], let position = positionText(of: id) else {
            return nil
        }
        return "\(item.displayName), \(position)"
    }
}
