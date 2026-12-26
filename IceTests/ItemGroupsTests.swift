//
//  ItemGroupsTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// Rule M3: the apps one switch turns are one row and share one choice.
@MainActor
final class ItemGroupsTests {
    private let defaults: UserDefaults
    private let suite: String
    private let suiteApp = MenuBarItem(id: "bundle:com.example.suite", name: "Suite")!
    private let agent = MenuBarItem(id: "bundle:com.example.suite.agent", name: "Agent")!
    private let helper = MenuBarItem(id: "bundle:com.example.suite.helper", name: "Helper")!
    private let chat = MenuBarItem(id: "bundle:com.example.chat", name: "Chat")!
    private lazy var groups = ItemGroups([agent.id: suiteApp.id, helper.id: suiteApp.id])

    init() {
        (defaults, suite) = ScratchDefaults.make(label: "ItemGroups")
    }

    deinit {
        ScratchDefaults.destroy(suite)
    }

    private func settings(_ choices: [(MenuBarItem, ItemVisibility)]) -> IceSettings {
        var settings = IceSettings()
        for (item, choice) in choices {
            settings.order.append(item.id)
            settings.setVisibility(choice, for: item.id)
        }
        return settings
    }

    private func model(_ settings: IceSettings) -> SettingsModel {
        ProfileStorage(suiteName: suite).save(ProfileBook(liveSet: settings), settings: settings)
        let model = SettingsModel(suiteName: suite, legacyDefaults: defaults)
        model.currentRunningApps = { [] }
        model.currentGroups = { [groups] in groups }
        return model
    }

    @Test func showWinsOverHideAndHideOverInvisible() {
        let ids = [suiteApp.id, agent.id, helper.id]
        func shared(_ first: ItemVisibility, _ second: ItemVisibility) -> [ItemVisibility] {
            let settings = settings([(suiteApp, first), (agent, second)]).grouped(by: groups)
            return ids.map(settings.visibility)
        }
        #expect(shared(.hide, .show) == [.show, .show, .show])
        #expect(shared(.invisible, .hide) == [.hide, .hide, .hide])
        #expect(shared(.show, .invisible) == [.show, .show, .show])
        #expect(shared(.invisible, .invisible) == [.invisible, .invisible, .invisible])
    }

    /// Never seen isn't a choice, or an app that was hidden would show because of a helper Ice
    /// never met.
    @Test func anAppWithoutAChoiceHasNoSay() {
        let settings = settings([(agent, .hide)]).grouped(by: groups)
        #expect(settings.visibility(of: suiteApp.id) == .hide)
        #expect(settings.visibility(of: helper.id) == .hide)
    }

    @Test func aRowStandsAtItsOwnPlaceAndAtAHelpersOnlyWithoutOne() {
        #expect(groups.rows(in: [agent.id, chat.id, suiteApp.id, helper.id]) == [chat.id, suiteApp.id])
        #expect(groups.rows(in: [agent.id, chat.id, helper.id]) == [suiteApp.id, chat.id])
    }

    @Test func theAppsAreOneRowAndTheStoredChoicesStayUntilTheUserChooses() {
        let model = model(settings([(agent, .hide), (chat, .show), (suiteApp, .show)]))
        model.update(discovered: [chat, suiteApp])

        #expect(model.listedItems.map(\.id) == [chat.id, suiteApp.id])
        #expect(model.visibility(of: suiteApp) == .show)
        #expect(model.hiddenForSwitches.isEmpty)
        #expect(model.settings.hidden == [agent.id], "nothing is stored by looking")

        model.setVisibility(.invisible, for: suiteApp)

        #expect(model.settings.hidden == [agent.id, suiteApp.id])
        #expect(model.settings.invisible == [agent.id, suiteApp.id])
        #expect(model.hiddenForSwitches == [agent.id, suiteApp.id, helper.id])
    }

    @Test func aRowWhoseOwnAppWasNeverSeenTakesItsHelpersPlaceAndChoice() {
        let model = model(settings([(agent, .hide), (chat, .show)]))
        model.hideNewItems = false
        model.update(discovered: [chat])

        #expect(model.listedItems.map(\.id) == [suiteApp.id, chat.id])
        #expect(model.visibility(of: suiteApp) == .hide)
        #expect(model.rowProblems(in: model.book.active) == [])
        model.move(ProfileMove(profile: model.book.active, item: suiteApp.id, place: .after(chat.id)))
        #expect(model.listedItems.map(\.id) == [chat.id, suiteApp.id])
    }

    @Test func aHelperFoundFirstJoinsAsItsRow() {
        let model = model(IceSettings())
        model.update(discovered: [helper])
        #expect(model.settings.order == [suiteApp.id])
        #expect(model.listedItems.map(\.id) == [suiteApp.id])
    }

    @Test func theProfileSheetStoresAChoiceForTheWholeRow() throws {
        let model = model(settings([(suiteApp, .hide), (agent, .show), (chat, .show)]))
        model.update(discovered: [chat, agent])
        var draft = try #require(model.profileDraft(editing: model.book.active))
        #expect(draft.rows.map(\.id) == [suiteApp.id, chat.id])
        #expect(draft.visibility(of: suiteApp.id) == .show)

        draft.setVisibility(.hide, for: suiteApp.id)
        model.save(draft)

        #expect(model.settings.hidden == [suiteApp.id, agent.id])
    }

    @Test func anIconOfARowIsOpenedAtTheAppThatDrewItLast() {
        let model = model(settings([(suiteApp, .hide)]))
        #expect(model.revealTarget(for: suiteApp) == suiteApp, "none of them runs")
        #expect(model.revealTarget(for: chat) == chat)
    }

    // MARK: Hand choices

    @Test func onlyAChoiceByHandInTheProfileThatIsOnAsksToTurnASwitchOn() throws {
        let model = model(settings([(chat, .hide), (suiteApp, .show)]))
        model.update(discovered: [suiteApp])
        var asked: [String] = []
        model.onShowByHand = { asked.append($0) }
        var draft = model.newProfileDraft()
        draft.name = "Work"
        draft.setVisibility(.show, for: chat.id)
        let work = try #require(model.save(draft))
        #expect(asked.isEmpty, "Work isn't on")

        model.choose(work)
        #expect(asked.isEmpty, "turning a profile on isn't a choice for the item (H4)")

        model.setVisibility(.show, for: chat, in: Profile.normalID)
        #expect(asked.isEmpty, "Normal isn't on")
        model.setVisibility(.hide, for: chat, in: work)
        model.setVisibility(.show, for: chat, in: work)
        #expect(asked == [chat.id])
    }

    // MARK: The order

    @Test func theRealOrderIsTakenOverByTheShownItemsOnly() {
        let model = model(settings([(chat, .show), (helper, .hide), (suiteApp, .hide), (agent, .hide)]))
        let radio = MenuBarItem(id: "bundle:com.example.radio", name: "Radio")!
        model.update(discovered: [chat, radio])
        var orderChanges = 0
        model.onOrderChange = { orderChanges += 1 }

        model.takeOrder([radio.id, SettingsModel.iceIconID, chat.id])

        let order = model.settings.order
        #expect(order.filter { [chat.id, radio.id, SettingsModel.iceIconID].contains($0) } == [radio.id, SettingsModel.iceIconID, chat.id])
        #expect(order.filter { [helper.id, suiteApp.id, agent.id].contains($0) } == [helper.id, suiteApp.id, agent.id])
        #expect(order.first == helper.id && order.last == chat.id, "hidden items don't go along with Chat")
        #expect(orderChanges == 0)
        #expect(!model.listedItems.map(\.id).contains(SettingsModel.iceIconID), "the Ice icon is no item")
    }

    @Test func theIceIconMovesInGeneralAndInTheSheet() throws {
        let model = model(settings([(chat, .show), (suiteApp, .show)]))
        model.update(discovered: [chat, suiteApp])
        let profile = model.book.active
        let ice = SettingsModel.iceIconID
        #expect(model.stripIDs(in: profile) == [chat.id, suiteApp.id, ice])

        model.move(ProfileMove(profile: profile, item: ice, place: .before(chat.id)))
        #expect(model.stripIDs(in: profile) == [ice, chat.id, suiteApp.id])

        var draft = try #require(model.profileDraft(editing: profile))
        #expect(draft.places == [ice, chat.id, suiteApp.id])
        draft.move(ProfileMove(profile: profile, item: ice, place: .after(chat.id)))
        #expect(draft.rows.map(\.id) == [chat.id, suiteApp.id])
        model.save(draft)
        #expect(model.stripIDs(in: profile) == [chat.id, ice, suiteApp.id])
    }

    // MARK: Settings of older versions

    @Test func theFieldsWithoutAUseAreKept() {
        var old = settings([(chat, .hide)])
        old.pausesHidingForAppsMacOSHides = false
        old.appsMacOSHides = ["com.example.radio": "1.0 (1) abc"]
        let model = model(old)
        model.update(discovered: [suiteApp])
        model.setVisibility(.show, for: chat)
        model.hideNewItems = true

        let stored = ProfileStorage(suiteName: suite).load().settings
        #expect(!stored.pausesHidingForAppsMacOSHides)
        #expect(stored.appsMacOSHides == ["com.example.radio": "1.0 (1) abc"])
    }
}
