//
//  StripsSourceTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// What the strips in General and in the profile sheet get from the settings, the switches and the
/// order.
@MainActor
final class StripsSourceTests {
    private let defaults: UserDefaults
    private let suite: String
    private let notes = MenuBarItem(id: "bundle:com.example.notes", name: "Notes")!
    private let chat = MenuBarItem(id: "bundle:com.example.chat", name: "Chat")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!
    private let ice = SettingsModel.iceIconID

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "StripsSource")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    private func model() -> SettingsModel {
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        model.update(discovered: [notes, chat, wifi])
        return model
    }

    @Test func notesAndButtonsComeFromTheSwitches() {
        let model = model()
        model.setVisibility(.hide, for: notes)
        model.currentNotes = { [self.notes.id: .showing, self.chat.id: .offInSystemSettings, self.wifi.id: .cannotHide] }

        let content = model.generalStrips(order: StripsOrder(isAllowed: true))

        #expect(content[notes.id]?.place == .hidden)
        #expect(content[notes.id]?.notes == [ItemSwitchNote.showing.text])
        #expect(content[notes.id]?.buttons.map(\.id) == ["hideAgain"])
        #expect(content[chat.id]?.isFaded == true)
        #expect(content[chat.id]?.buttons.map(\.id) == ["turnOn"])
        #expect(content[wifi.id]?.notes == [ItemSwitchNote.cannotHide.text])
        #expect(content[wifi.id]?.buttons.isEmpty == true)
    }

    @Test func theIceIconIsInShownWhileItIsInTheMenuBar() {
        let model = model()
        #expect(model.generalStrips(order: StripsOrder()).items(in: .shown).map(\.id).contains(ice))
        #expect(model.generalStrips(order: StripsOrder(hasIceIcon: false))[ice] == nil)
    }

    @Test func withoutAccessShownHasTheRealOrder() {
        let content = model().generalStrips(order: StripsOrder(realOrder: [wifi.id, ice, notes.id, chat.id]))
        #expect(content.isOrderLocked)
        #expect(content.items(in: .shown).map(\.id) == [wifi.id, ice, notes.id, chat.id])
    }

    @Test func anIconThatDidNotMoveNamesItsNeighbour() {
        let order = StripsOrder(isAllowed: true, didNotMove: [notes.id: ice, chat.id: nil])
        let content = model().generalStrips(order: order)
        #expect(content[notes.id]?.mark == .didNotMove(rightOf: Constants.displayName))
        #expect(content[chat.id]?.mark == .didNotMove(rightOf: nil))
        #expect(content[wifi.id]?.mark == nil)
    }

    @Test func theSheetChangesOnlyItsDraft() throws {
        let model = model()
        let before = model.book
        var draft = try #require(model.profileDraft(editing: model.book.active))
        let content = model.strips(of: draft, order: StripsOrder(isAllowed: true))
        let change = try #require(content.dropping(chat.id, in: .hidden, at: 0))
        draft.apply(change)

        #expect(model.strips(of: draft, order: StripsOrder(isAllowed: true))[chat.id]?.place == .hidden)
        #expect(model.book == before)
        model.save(draft)
        #expect(model.settings.hidden == [chat.id])
    }

    @Test func generalSaysOnlyWhatIsTrueAboutTheOrder() {
        func notice(_ state: MenuBarOrder.State, isFull: Bool = false) -> StripsNotice? {
            StripsNotice(state: state, isFull: isFull, profile: "Work")
        }
        #expect(notice(.locked) == .orderNotAllowed)
        #expect(notice(.lost) == .orderNotAllowed)
        #expect(notice(.movedElsewhere) == .movedElsewhere(profile: "Work"))
        #expect(notice(.cannotCheck, isFull: true) == .menuBarFull)
        #expect(notice(.cannotCheck) == nil)
        #expect(notice(.idle) == nil)
    }
}
