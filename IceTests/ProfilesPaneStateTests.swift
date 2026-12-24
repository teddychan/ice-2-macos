//
//  ProfilesPaneStateTests.swift
//  IceTests
//

import DragonKit
import Foundation
import Testing
@testable import Ice_2

/// What the Profiles pane and the delete sheet show, worked out from the book.
@MainActor
struct ProfilesPaneStateTests {
    private let normal = Profile.normalID
    private let chat = "bundle:com.example.chat"
    private let chatHelper = "bundle:com.example.chat.helper"

    private func rule(_ id: String, uses profile: Profile.ID) -> ProfileRule {
        ProfileRule(id: id, profile: profile, conditions: [.powerSource(.battery)])
    }

    /// Work, Normal and Travel, stored in that order.
    private func book(
        choice: ProfileChoice = .profile(Profile.normalID),
        active: Profile.ID = Profile.normalID,
        hasChosenByHand: Bool = false,
        rules: [ProfileRule] = [],
        noMatchProfile: Profile.ID = Profile.normalID
    ) -> ProfileBook {
        ProfileBook(
            profiles: [
                Profile(id: "work", name: "Work", set: ProfileSet(
                    hidden: ["system:0", "system:1", "system:5", chat, chatHelper],
                    invisible: ["system:5"],
                    order: ["system:0", "system:1", "system:5", "system:6", chat]
                )),
                Profile(id: normal, name: "Normal", set: ProfileSet()),
                Profile(id: "travel", name: "Travel 100%", set: ProfileSet(order: ["system:0"])),
            ],
            addedApps: ["com.example.chat": AddedApp(path: "/Applications/Chat.app", helpers: ["com.example.chat.helper"])],
            choice: choice,
            active: active,
            hasChosenByHand: hasChosenByHand,
            rules: rules,
            noMatchProfile: noMatchProfile
        )
    }

    private func state(_ book: ProfileBook, isIceIconShown: Bool = true) -> ProfilesPaneState {
        withEnglish {
            ProfilesPaneState(book: book, isIceIconShown: isIceIconShown) { id in
                book.listedItems(in: id, settings: IceSettings(), discovered: [])
            }
        }
    }

    // MARK: As many profiles as a book holds

    @Test func newProfileIsOfferedUntilThereAre200() {
        func state(_ count: Int) -> ProfilesPaneState {
            let profiles = (1..<count).map { Profile(id: "p\($0)", name: "Profile \($0)", set: ProfileSet()) }
            return ProfilesPaneState(book: ProfileBook(profiles: profiles), isIceIconShown: true) { _ in [] }
        }
        #expect(state(1).canAddProfile)
        #expect(state(199).canAddProfile)
        #expect(!state(200).canAddProfile)
    }

    // MARK: Rows

    @Test func normalIsFirstThenEachProfileWithItsCounts() {
        let rows = state(book()).rows
        #expect(rows.map(\.id) == [normal, "work", "travel"])
        #expect(rows.map(\.name) == ["Default", "Work", "Travel 100%"])
        #expect(rows.map(\.detail) == ["Your usual choices", "3 hidden, 1 invisible", "0 hidden, 0 invisible"],
                "Chat's helper is not a row, and the Invisible item is not also hidden")
    }

    @Test func onNowMarksTheProfileThatIsOn() {
        #expect(state(book()).rows.filter(\.isOn).map(\.id) == [normal])
        #expect(state(book(choice: .profile("travel"))).rows.filter(\.isOn).map(\.id) == ["travel"])
    }

    @Test func everyProfileButTheOneThatIsOnOffersUseThis() {
        #expect(state(book()).rows.filter { $0.spokenUse != nil }.map(\.id) == ["work", "travel"])
        #expect(state(book(choice: .profile("work"))).rows.filter { $0.spokenUse != nil }.map(\.id) == [normal, "travel"])
    }

    @Test func voiceOverHearsWhoseButtonItIs() {
        let rows = state(book()).rows
        #expect(rows.map(\.spokenUse) == [nil, "Use this Work", "Use this Travel 100%"])
        #expect(rows.map(\.spokenEdit) == ["Edit… Default", "Edit… Work", "Edit… Travel 100%"])
    }

    @Test func defaultIsListedAndOnWhenItIsTheOnlyProfile() {
        for book in [ProfileBook(liveSet: IceSettings()), afterDeletingTheOnlyOther()] {
            let rows = state(book).rows
            #expect(rows.map(\.id) == [normal])
            #expect(rows.map(\.name) == ["Default"])
            #expect(rows.map(\.detail) == ["Your usual choices"])
            #expect(rows.map(\.isOn) == [true])
        }
    }

    private func afterDeletingTheOnlyOther() -> ProfileBook {
        var book = ProfileBook(profiles: [Profile(id: "work", name: "Work", set: ProfileSet())], choice: .profile("work"))
        book.delete("work")
        return book
    }

    @Test func normalIsShownInTheCurrentLanguage() {
        let book = book()
        let state = LocalizationManager.shared.withLanguage(.ru) {
            ProfilesPaneState(book: book, isIceIconShown: true) { _ in [] }
        }
        #expect(state.rows.first?.name == "По умолчанию")
    }

    // MARK: Under the list

    @Test func withDefaultAloneTheTextUnderTheListSaysWhatAProfileIs() {
        let book = ProfileBook(liveSet: IceSettings())
        for isIceIconShown in [true, false] {
            #expect(state(book, isIceIconShown: isIceIconShown).footer == """
            A profile is a saved set of Show, Hide and Invisible choices, and an icon order. \
            Make one for work, for presenting or for a low battery, and switch when you need it. \
            A new profile starts as a copy of the choices you have now.
            """)
        }
    }

    @Test func withMoreProfilesItIsTheTipWhileTheIceIconIsShown() {
        #expect(state(book()).footer == "Tip: Right-click the Ice icon to switch without opening Settings.")
        #expect(state(book(), isIceIconShown: false).footer == nil)
    }

    // MARK: A later version's book

    @Test func aBookWithRulesOrAutomaticMarksTheProfileThatIsOnAndNothingElse() {
        let rules = [rule("r1", uses: "travel")]
        for (book, active) in [
            (book(choice: .automatic, active: "travel", hasChosenByHand: true, rules: rules), "travel"),
            (book(choice: .profile("work"), hasChosenByHand: true, rules: rules), "work"),
        ] {
            let rows = state(book).rows
            #expect(rows.map(\.id) == [normal, "work", "travel"], "Automatic is not listed")
            #expect(rows.filter(\.isOn).map(\.id) == [active])
            #expect(rows.filter { $0.spokenUse == nil }.map(\.id) == [active])
        }
    }

    // MARK: The delete sheet

    private func deletion(_ id: Profile.ID, from book: ProfileBook, automaticProfile: Profile.ID? = nil) -> ProfileDeletion? {
        withEnglish { ProfileDeletion(of: id, in: book, automaticProfile: automaticProfile) }
    }

    @Test func deletingAProfileThatIsNotOnWithNoRulesSaysNothingMore() throws {
        let sheet = try #require(deletion("work", from: book()))
        #expect(sheet.title == "Delete “Work”?")
        #expect(sheet.rules == nil)
        #expect(sheet.lastProfile == nil)
        #expect(sheet.noMatchBecomesNormal == nil)
        #expect(sheet.switchesTo == nil)
        #expect(sheet.next == normal)
    }

    @Test func normalOrAProfileThatIsGoneHasNoDeleteSheet() {
        #expect(deletion(normal, from: book()) == nil)
        #expect(deletion("gone", from: book()) == nil)
    }

    @Test func d1TheSheetCountsTheProfilesRulesAndNamesTheProfileOnNext() throws {
        let rules = [rule("r1", uses: "work"), rule("r2", uses: "travel"), rule("r3", uses: "work")]
        let book = book(choice: .automatic, active: "work", rules: rules)
        let sheet = try #require(deletion("work", from: book, automaticProfile: "travel"))
        #expect(sheet.rules == "Its 2 rules are deleted too.")
        #expect(sheet.next == "travel")
        #expect(sheet.switchesTo == "Work is on now. Ice 2 will switch to Travel 100%.")
        #expect(sheet.noMatchBecomesNormal == nil)
        #expect(sheet.lastProfile == nil)
        // With no answer from the rules it is the "no rule matches" profile.
        #expect(deletion("work", from: book)?.switchesTo == "Work is on now. Ice 2 will switch to Default.")
    }

    @Test func d2TheSheetSaysWhenNormalTakesOverWhenNoRuleMatches() throws {
        let sheet = try #require(deletion("work", from: book(rules: [rule("r1", uses: "travel")], noMatchProfile: "work")))
        #expect(sheet.noMatchBecomesNormal == "When no rule matches, Ice 2 will use Default instead.")
        #expect(sheet.rules == nil)
        #expect(sheet.switchesTo == nil)
    }

    @Test func theNoRuleMatchesLineNeedsRulesThatStay() {
        #expect(deletion("work", from: book(noMatchProfile: "work"))?.noMatchBecomesNormal == nil)
        let onlyItsOwn = book(rules: [rule("r1", uses: "work")], noMatchProfile: "work")
        #expect(deletion("work", from: onlyItsOwn)?.noMatchBecomesNormal == nil)
        #expect(deletion("work", from: onlyItsOwn)?.rules == "Its 1 rule is deleted too.")
    }

    @Test func d3DeletingTheHandChoiceNamesNormalOrWhatTheRulesAskFor() {
        #expect(deletion("work", from: book(choice: .profile("work"), hasChosenByHand: true))?.switchesTo
            == "Work is on now. Ice 2 will switch to Default.")
        let withRules = book(choice: .profile("work"), rules: [rule("r1", uses: "travel")])
        #expect(deletion("work", from: withRules, automaticProfile: "travel")?.switchesTo
            == "Work is on now. Ice 2 will switch to Travel 100%.")
    }

    @Test func d4WhenTheLastRuleGoesTheNoRuleMatchesProfileIsOnNext() {
        let book = book(choice: .automatic, active: "work", rules: [rule("r1", uses: "work")], noMatchProfile: "travel")
        #expect(deletion("work", from: book)?.next == "travel")
        #expect(deletion("work", from: book)?.switchesTo == "Work is on now. Ice 2 will switch to Travel 100%.")
    }

    @Test func d5DeletingTheLastProfileSaysThatTheOtherRulesGoToo() throws {
        let work = Profile(id: "work", name: "Work", set: ProfileSet())
        let rules = [rule("r1", uses: normal), rule("r2", uses: "work")]
        let last = ProfileBook(profiles: [work], choice: .automatic, active: "work", rules: rules, noMatchProfile: "work")
        let sheet = try #require(deletion("work", from: last))
        #expect(sheet.lastProfile == "No profiles are left, so your other rules are deleted too.")
        #expect(sheet.rules == "Its 1 rule is deleted too.")
        #expect(sheet.noMatchBecomesNormal == nil)
        #expect(sheet.next == normal)
        #expect(sheet.switchesTo == "Work is on now. Ice 2 will switch to Default.")

        let noOthers = ProfileBook(profiles: [work], rules: [rule("r2", uses: "work")])
        #expect(deletion("work", from: noOthers)?.lastProfile == nil)
        #expect(deletion("work", from: ProfileBook(profiles: [work]))?.lastProfile == nil)
    }

    // MARK: Count forms

    private func ruleLine(_ count: Int, in language: DragonLanguage) -> String? {
        let book = book(rules: (1...count).map { rule("r\($0)", uses: "work") })
        return LocalizationManager.shared.withLanguage(language) { ProfileDeletion(of: "work", in: book)?.rules }
    }

    @Test func russianHasThreeCountForms() {
        for count in [1, 21, 31, 101] {
            #expect(ruleLine(count, in: .ru)?.contains("удалено \(count) правило ") == true)
        }
        for count in [2, 3, 4, 22, 24] {
            #expect(ruleLine(count, in: .ru)?.contains("удалены \(count) правила ") == true)
        }
        for count in [5, 10, 11, 12, 13, 14, 20, 25, 111, 112] {
            #expect(ruleLine(count, in: .ru)?.contains("удалено \(count) правил ") == true)
        }
    }

    @Test func otherLanguagesHaveAFormForOneAndOneForTheRest() {
        #expect(ruleLine(1, in: .en) == "Its 1 rule is deleted too.")
        for count in [2, 5, 21] {
            #expect(ruleLine(count, in: .en) == "Its \(count) rules are deleted too.")
        }
        #expect(ruleLine(1, in: .fr)?.hasPrefix("1 règle ") == true)
        #expect(ruleLine(21, in: .fr)?.hasPrefix("21 règles ") == true)
    }
}
