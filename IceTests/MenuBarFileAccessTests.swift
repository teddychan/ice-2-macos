//
//  MenuBarFileAccessTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// What Settings says and asks about the two folders, and the step before uninstalling.
@MainActor
struct MenuBarFileAccessTests {
    // MARK: The first launch

    @Test func settingsOpensOnceAndOnlyWhenAnAppIsAffected() {
        let (defaults, suite) = ScratchDefaults.make(label: "FileStep")
        defer { ScratchDefaults.destroy(suite) }
        #expect(!FileStep.takeFirstLook(access: .notChosen, hidesApps: false, defaults: defaults))
        #expect(!FileStep.takeFirstLook(access: .allowed, hidesApps: true, defaults: defaults))
        #expect(FileStep.takeFirstLook(access: .notChosen, hidesApps: true, defaults: defaults))
        #expect(!FileStep.takeFirstLook(access: .notChosen, hidesApps: true, defaults: defaults))
    }

    // MARK: What is asked

    @Test func onlyWhatIsMissingIsAskedForAndHidingComesFirst() {
        #expect(FileRequest(switches: .notChosen, order: .locked).files == [.switches, .order])
        #expect(FileRequest(switches: .lost, order: .idle).files == [.switches])
        #expect(FileRequest(switches: .allowed, order: .lost).files == [.order])
        #expect(FileRequest(switches: .unknownContents, order: .unknownContents).files.isEmpty)
    }

    @Test func onlyExactlyTheFolderIsAccepted() {
        let home = "/Users/someone"
        let folder = "\(home)/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences"
        #expect(MacFile.switches.isFolder(URL(fileURLWithPath: folder), home: home))
        for other in [
            "\(folder)/group.com.apple.controlcenter.plist", "\(folder)/more", "\(home)/Library/Group Containers",
            "\(home)/Library/Group Containers/com.apple.MenuBar/Library/Preferences", "/",
        ] {
            #expect(!MacFile.switches.isFolder(URL(fileURLWithPath: other), home: home), "\(other)")
        }
        #expect(!MacFile.switches.isFolder(URL(string: "https://example.com\(folder.replacing(" ", with: "%20"))")!, home: home))
    }

    // MARK: What General says

    @Test func generalSaysWhatStopsHiding() {
        #expect(HidingNotice.all(access: .allowed) == [])
        #expect(HidingNotice.all(access: .notChosen) == [.notChosen])
        #expect(HidingNotice.all(access: .lost, recordNeedsAnswer: true) == [.accessLost, .recordLost])
        #expect(HidingNotice.all(access: .unknownContents) == [.unknownContents])
        #expect(HidingNotice.all(access: .allowed, menuBarIsStuck: true) == [.menuBarStuck])
        #expect(HidingNotice.all(access: .lost, recordNeedsAnswer: true, otherCopyRunning: true) == [.otherCopy])
    }

    @Test func everyTextIsInTheTables() {
        let notices: [HidingNotice] = [.otherCopy, .notChosen, .accessLost, .unknownContents, .recordLost, .menuBarStuck]
        let notes: [ItemSwitchNote] = [.noSwitch, .cannotHide, .showing, .offInSystemSettings]
        var texts = notices.flatMap { [$0.title, $0.detail, $0.button].compactMap { $0 } }
        texts += notes.map(\.text)
        texts += [ItemButton.locate, .remove, .hideAgain, .turnOn].map(\.title)
        for text in texts {
            #expect(!text.hasPrefix("app."), "\(text)")
        }
    }

    // MARK: Permissions

    @Test func thePermissionRowsOfferAllowOnlyWhileAccessIsMissing() {
        withEnglish {
            let missing = PermissionRows.switchesRow(.notChosen) {}
            #expect(missing.title == "Hide app icons")
            #expect(!missing.isAllowed)
            #expect(missing.button?.title == "Allow…")
            let allowed = PermissionRows.switchesRow(.allowed) {}
            #expect(allowed.isAllowed && allowed.button == nil)
            #expect(PermissionRows.switchesRow(.lost) {}.detail.hasPrefix("Ice 2 can’t open the folder any more."))

            let order = PermissionRows.orderRow(.idle, savedAt: nil, ask: {}, putBack: { _ in })
            #expect(order.title == "Change icon order")
            #expect(order.isAllowed && order.button == nil && order.extraLine == nil)
            let saved = PermissionRows.orderRow(.locked, savedAt: Date(timeIntervalSince1970: 0), ask: {}, putBack: { _ in })
            #expect(!saved.isAllowed)
            #expect(saved.extraLine?.button.title == "Put Back…")
            let lost = PermissionRows.orderRow(.idle, savedAt: nil, originalIsLost: true, ask: {}, putBack: { _ in })
            #expect(lost.detail.hasSuffix("The order from before Ice 2 changed it is lost."))
            #expect(lost.extraLine == nil)
            let newer = PermissionRows.orderRow(.idle, savedAt: Date(), originalIsLost: true, ask: {}, putBack: { _ in })
            #expect(newer.extraLine?.title == "The order from before Ice 2 changed it is lost.")
        }
    }

    // MARK: Uninstalling

    @Test func uninstallingGoesOnOnlyOnceEverythingIsHandedBack() async throws {
        var left = ["Notes", "Chat"]
        var events: [String] = []
        let step = IceUninstallConfig.handBackStep(
            handBack: { events.append("hand back"); return left },
            allow: { events.append("allow"); left = [] },
            goOnAnyway: { events.append("anyway") },
            stopped: { events.append("stopped") }
        )
        let failure = try #require(await step.run())
        #expect(events == ["hand back"], "nothing else happens before the user chose")
        #expect(failure.title.contains("Notes") && failure.title.contains("Chat"))
        #expect(!failure.title.contains("%@"))

        await failure.tryAgain?.perform()
        #expect(await step.run() == nil)
        #expect(events == ["hand back", "allow", "hand back"])

        await failure.uninstallAnyway?.perform()
        await step.onStopped?()
        #expect(events.suffix(2) == ["anyway", "stopped"])
    }

    @Test func theUninstallListNamesTheStep() {
        withEnglish {
            let step = IceUninstallConfig.handBackStep(handBack: { [] }, allow: {}, goOnAnyway: {}, stopped: {})
            #expect(step.checklistItem == "Turn on the menu bar switches Ice 2 turned off")
            #expect(IceUninstallConfig.config(step: step).stepBeforeUninstalling != nil)
        }
    }
}
