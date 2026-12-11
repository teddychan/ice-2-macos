//
//  ItemListTests.swift
//  IceTests
//

import Testing
@testable import Ice_2

/// How discovered items and saved settings combine into the list Settings shows.
struct ItemListTests {
    private let dropbox = MenuBarItem(id: "bundle:com.getdropbox.dropbox", name: "Dropbox")!
    private let stats = MenuBarItem(id: "bundle:eu.exelban.Stats", name: "Stats")!
    private let wifi = MenuBarItem(id: "system:6", name: "Wi-Fi")!

    @Test func newItemsAreAppendedAndShown() {
        var settings = IceSettings()
        settings.order = [stats.id]

        settings.merge(discovered: [dropbox, stats])

        #expect(settings.order == [stats.id, dropbox.id])
        #expect(!settings.isHidden(dropbox.id))
    }

    @Test func mergeRemembersEachAppsName() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, wifi])
        #expect(settings.names[dropbox.id] == "Dropbox")
    }

    @Test func listFollowsTheSavedOrder() {
        var settings = IceSettings()
        settings.order = [wifi.id, dropbox.id, stats.id]

        let ids = settings.listedItems(discovered: [stats, dropbox, wifi]).map(\.id)

        #expect(ids == [wifi.id, dropbox.id, stats.id])
    }

    @Test func aHiddenAppThatQuitStaysListedUnderItsLastName() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, stats])
        settings.setHidden(true, for: dropbox.id)

        let listed = settings.listedItems(discovered: [stats])

        #expect(listed.map(\.id) == [dropbox.id, stats.id])
        #expect(listed.first?.name == "Dropbox")
    }

    @Test func aShownAppThatQuitLeavesTheListButKeepsItsPlace() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, stats])

        #expect(settings.listedItems(discovered: [stats]).map(\.id) == [stats.id])

        settings.merge(discovered: [dropbox, stats])
        #expect(settings.order == [dropbox.id, stats.id])
    }

    @Test func anItemJustShownStaysListedInPlaceUntilAReadSettlesIt() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, stats, wifi])
        settings.setHidden(true, for: stats.id)
        settings.setHidden(false, for: stats.id)

        // Not hidden and not discovered, only just shown.
        let listed = settings.listedItems(discovered: [dropbox, wifi], pendingShown: [stats.id])
        #expect(listed.map(\.id) == [dropbox.id, stats.id, wifi.id])
        // Once the read has settled it (the app quit), it drops as before.
        #expect(settings.listedItems(discovered: [dropbox, wifi]).map(\.id) == [dropbox.id, wifi.id])
    }

    @Test func idsThatNameNothingHideableAreNotListed() {
        var settings = IceSettings()
        settings.order = ["system:2", "bundle:com.dragonapp.ice", dropbox.id]
        settings.hidden = ["system:2", "bundle:com.dragonapp.ice"]

        #expect(settings.listedItems(discovered: [dropbox]).map(\.id) == [dropbox.id])
    }

    @Test func showingAnItemAgainClearsItFromHidden() {
        var settings = IceSettings()
        settings.setHidden(true, for: wifi.id)
        #expect(settings.isHidden(wifi.id))
        settings.setHidden(false, for: wifi.id)
        #expect(!settings.isHidden(wifi.id))
        #expect(settings.hidden.isEmpty)
    }

    @Test func theIceBarLeavesOutHiddenAppsThatAreNotRunning() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, stats, wifi])
        settings.setHidden(true, for: dropbox.id)
        settings.setHidden(true, for: stats.id)
        settings.setHidden(true, for: wifi.id)

        // Hidden items are absent from MenuBarAgent's tree, so "running" is the only sign an
        // app still has an item to open. System items are always there.
        let ids = settings.iceBarItems(discovered: [], runningBundles: ["eu.exelban.Stats"]).map(\.id)

        #expect(ids == [stats.id, wifi.id])
    }

    @Test func invisibleItemsStayConcealedAndLeaveTheIceBar() {
        var settings = IceSettings()
        settings.merge(discovered: [dropbox, stats, wifi])
        settings.setVisibility(.invisible, for: dropbox.id)
        settings.setVisibility(.hide, for: stats.id)
        settings.setVisibility(.show, for: wifi.id)

        #expect(settings.visibility(of: dropbox.id) == .invisible)
        #expect(settings.visibility(of: stats.id) == .hide)
        #expect(settings.visibility(of: wifi.id) == .show)
        // Invisible is still concealed from the menu bar, like Hide.
        #expect(settings.isHidden(dropbox.id))
        #expect(settings.invisible == [dropbox.id])

        let ids = settings.iceBarItems(
            discovered: [],
            runningBundles: ["com.getdropbox.dropbox", "eu.exelban.Stats"]
        ).map(\.id)

        #expect(ids == [stats.id])
    }

    @Test func choosingShowClearsTheInvisibleState() {
        var settings = IceSettings()
        settings.setVisibility(.invisible, for: wifi.id)
        settings.setVisibility(.show, for: wifi.id)

        #expect(settings.visibility(of: wifi.id) == .show)
        #expect(settings.invisible.isEmpty)
        #expect(settings.hidden.isEmpty)
    }
}
