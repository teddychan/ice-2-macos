//
//  SettingsModel+Switches.swift
//  Ice
//

import DragonKit
import Foundation

// What the choices mean for the macOS switches, and what the switches say about the rows.

extension SettingsModel {
    /// Lets the rows follow the switches: which apps share one, and what each row says.
    func follow(_ switches: MenuBarSwitches) {
        currentGroups = { [weak switches] in ItemGroups(switches?.groups ?? [:]) }
        currentNotes = { [weak switches] in switches?.notes ?? [:] }
    }

    /// The items whose switches the profile that is on turns off. The apps of a row share one
    /// choice, also when an older version stored different ones (M3).
    var hiddenForSwitches: Set<String> {
        settings.grouped(by: currentGroups()).hidden
    }

    /// Every item that any profile hides.
    var hiddenInAnyProfile: Set<String> {
        let groups = currentGroups()
        return book.profiles.reduce(into: []) { $0.formUnion($1.set.grouped(by: groups).hidden) }
    }

    /// Whether the profile that is on hides an app, which needs the file. macOS items don't.
    var hidesApps: Bool {
        settings.hidden.contains { MenuBarItem(id: $0, name: "")?.bundleIdentifier != nil }
    }

    /// The name to show for an item's id.
    func name(of id: String) -> String {
        MenuBarItem(id: id, name: settings.names[id] ?? "").map { ItemAppearance.name(for: $0) } ?? id
    }

    /// What `item`'s row says about its switch. It can come from a helper of the row's app.
    func switchNote(of item: MenuBarItem) -> ItemSwitchNote? {
        let notes = currentNotes()
        guard !notes.isEmpty else {
            return nil
        }
        return currentGroups().members(of: item.id).lazy.compactMap { notes[$0] }.first
    }
}

/// The text of a row's note.
extension ItemSwitchNote {
    @MainActor var text: String {
        switch self {
        case .noSwitch: L("app.switches.row.noSwitch")
        case .cannotHide: L("app.switches.row.cannotHide")
        case .showing: L("app.switches.row.showing")
        case .offInSystemSettings: L("app.switches.row.offInSystemSettings")
        }
    }
}
