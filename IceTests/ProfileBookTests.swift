//
//  ProfileBookTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// ``ProfileBook`` as plain values: which profile is on, what each one stores, and what happens
/// to the choice and the rules when a profile is added, renamed or deleted.
struct ProfileBookTests {
    private let normal = Profile.normalID
    private let reserved = ["Normal", "Automatic"]
    private let normalSet = ProfileSet(hidden: ["system:1", "system:6"], invisible: ["system:6"], order: ["system:6", "system:1"])
    private let workSet = ProfileSet(hidden: ["bundle:com.example.chat"], order: ["bundle:com.example.chat", "system:1"])

    private func rule(_ id: String, uses profile: Profile.ID) -> ProfileRule {
        ProfileRule(id: id, profile: profile, conditions: [.powerSource(.battery)])
    }

    /// Normal, Work and Travel.
    private func book(
        choice: ProfileChoice = .profile(Profile.normalID),
        active: Profile.ID = Profile.normalID,
        hasChosenByHand: Bool = true,
        rules: [ProfileRule] = [],
        noMatchProfile: Profile.ID = Profile.normalID
    ) -> ProfileBook {
        ProfileBook(
            profiles: [
                Profile(id: normal, name: "Normal", set: normalSet),
                Profile(id: "work", name: "Work", set: workSet),
                Profile(id: "travel", name: "Travel", set: ProfileSet()),
            ],
            choice: choice,
            active: active,
            hasChosenByHand: hasChosenByHand,
            rules: rules,
            noMatchProfile: noMatchProfile
        )
    }

    private func names(_ book: ProfileBook) -> [String] {
        book.profiles.map(\.name)
    }

    // MARK: The live set

    @Test func todaysChoicesBecomeNormalAndNothingElseIsSetUp() {
        var settings = IceSettings()
        settings.hidden = ["system:1", "system:6"]
        settings.invisible = ["system:6"]
        settings.order = ["system:6", "system:1"]
        settings.addedApps = ["com.example.chat": AddedApp(path: "/Applications/Chat.app", helpers: ["com.example.chat.helper"])]

        let book = ProfileBook(liveSet: settings)

        #expect(book.profiles == [Profile(id: normal, name: "Normal", set: normalSet)])
        #expect(book.addedApps == settings.addedApps)
        #expect(book.choice == .profile(normal))
        #expect(book.active == normal)
        #expect(!book.hasChosenByHand, "nobody chose yet: the reason line is \"Your usual choices\"")
        #expect(book.rules.isEmpty)
        #expect(book.noMatchProfile == normal)
        #expect(!book.allowsReordering)
        #expect(!book.hasSavedNormalOrder)
    }

    @Test func theLiveSetIsTheProfileThatIsOnAndLeavesOtherSettingsAlone() {
        var settings = IceSettings()
        settings.hidden = ["system:0"]
        settings.names = ["system:0": "Battery"]
        settings.hideNewItems = true
        var book = book(choice: .profile("work"), active: "work")
        book.addedApps = ["com.example.chat": AddedApp(path: "/Applications/Chat.app")]

        let live = book.exported(into: settings)

        var expected = settings
        expected.hidden = ["bundle:com.example.chat"]
        expected.invisible = []
        expected.order = ["bundle:com.example.chat", "system:1"]
        expected.addedApps = ["com.example.chat": AddedApp(path: "/Applications/Chat.app")]
        #expect(live == expected)
    }

    @Test func replacingOneProfilesSetLeavesTheOthersAlone() {
        var book = book()
        book.replaceSet(of: "travel", with: workSet)
        #expect(book.profile("travel")?.set == workSet)
        #expect(book.profile(normal)?.set == normalSet)

        let before = book
        book.replaceSet(of: "gone", with: ProfileSet())
        #expect(book == before)
    }

    // MARK: C1, C2, C4: choosing

    @Test func c1NormalCannotBeRenamedOrDeleted() {
        var book = book()
        let before = book
        let renamed = book.rename(normal, to: "Home", reserved: reserved)
        #expect(!renamed)
        book.delete(normal)
        #expect(book == before)
    }

    @Test func c1NormalKeepsItsNameWhateverABookIsMadeFrom() {
        let book = ProfileBook(profiles: [Profile(id: normal, name: "Home", set: normalSet)])
        #expect(names(book) == ["Normal"])
    }

    @Test func c1AHandChoiceAndTheProfileThatIsOnAreAlwaysTheSame() {
        let book = book(choice: .profile("work"), active: "travel")
        #expect(book.active == "work")
    }

    @Test func c2ChoosingAProfileTurnsItOnAndHoldsItOverTheRules() {
        var book = book(choice: .automatic, active: "travel", hasChosenByHand: false, rules: [rule("r1", uses: "travel")])
        book.choose("work")
        #expect(book.choice == .profile("work"))
        #expect(book.active == "work")
        #expect(book.hasChosenByHand)
        #expect(book.rules == [rule("r1", uses: "travel")])

        book.choose(normal)
        #expect(book.choice == .profile(normal))
        #expect(book.active == normal)
    }

    @Test func choosingAProfileThatIsGoneChangesNothing() {
        var book = book()
        let before = book
        book.choose("gone")
        #expect(book == before)
    }

    @Test func c4ChoosingTheProfileARuleTurnedOnMakesItAHandChoice() {
        var book = book(choice: .automatic, active: "work", rules: [rule("r1", uses: "work")])
        let live = book.exported(into: IceSettings())
        book.choose("work")
        #expect(book.choice == .profile("work"))
        #expect(book.active == "work")
        #expect(book.exported(into: IceSettings()) == live, "no Show or Hide choice changed")
    }

    // MARK: C6: a new profile

    @Test func c6ANewProfileCopiesTheChoicesOnNowAndIsNotTurnedOn() throws {
        var book = book(choice: .profile("work"), active: "work")
        let added = book.addProfile(named: "  Presenting ", reserved: reserved)
        let id = try #require(added)
        #expect(names(book) == ["Normal", "Work", "Travel", "Presenting"])
        #expect(book.profile(id)?.set == workSet)
        #expect(book.active == "work")
        #expect(book.choice == .profile("work"))
    }

    @Test func aNewProfileWithNoNameIsNotMade() {
        var book = book()
        let before = book
        let id = book.addProfile(named: " \n ", reserved: reserved)
        #expect(id == nil)
        #expect(book == before)
    }

    // MARK: E3: names

    @Test func e3NamesAreTrimmedAndAnEmptyOneIsRefused() {
        var book = book()
        let renamed = book.rename("work", to: "  Office \n", reserved: reserved)
        #expect(renamed)
        let emptied = book.rename("work", to: "   ", reserved: reserved)
        #expect(!emptied)
        #expect(names(book) == ["Normal", "Office", "Travel"])
    }

    @Test func e3ANameInUseGetsTheNextFreeNumber() {
        var book = book()
        _ = book.addProfile(named: "Work", reserved: reserved)
        _ = book.addProfile(named: " work ", reserved: reserved)
        #expect(names(book) == ["Normal", "Work", "Travel", "Work 2", "work 3"])
    }

    @Test func e3TheReservedWordsAreTheOnesTheCallerPasses() {
        let book = book()
        #expect(book.availableName("Normal", reserved: reserved) == "Normal 2")
        #expect(book.availableName("automatic", reserved: reserved) == "automatic 2")
        #expect(book.availableName("Automatisch", reserved: ["Normal", "Automatisch"]) == "Automatisch 2")
        #expect(book.availableName("Automatic", reserved: ["Normal", "Automatisch"]) == "Automatic")
    }

    @Test func e3AProfileMayKeepItsOwnNameButNotTakeAnothers() {
        var book = book()
        let keptItsName = book.rename("work", to: "Work", reserved: reserved)
        #expect(keptItsName)
        #expect(names(book) == ["Normal", "Work", "Travel"])
        let changedCase = book.rename("work", to: "WORK", reserved: reserved)
        #expect(changedCase)
        #expect(names(book) == ["Normal", "WORK", "Travel"])
        let tookAnothers = book.rename("work", to: "Travel", reserved: reserved)
        #expect(tookAnothers)
        #expect(names(book) == ["Normal", "Travel 2", "Travel"])
    }

    // MARK: D1 to D5: deleting

    @Test func d1DeletingAProfileDeletesItsRulesAndNoOthers() {
        var book = book(rules: [rule("r1", uses: "work"), rule("r2", uses: "travel"), rule("r3", uses: "work"), rule("r4", uses: normal)])
        book.delete("work")
        #expect(names(book) == ["Normal", "Travel"])
        #expect(book.rules.map(\.id) == ["r2", "r4"])
        #expect(book.choice == .profile(normal))
        #expect(book.active == normal)
        #expect(book.profile(normal)?.set == normalSet)
    }

    @Test func d1UnderAutomaticTheProfileTheRulesAskForIsOnNext() {
        let rules = [rule("r1", uses: "work"), rule("r2", uses: "travel")]
        var book = book(choice: .automatic, active: "work", rules: rules)
        book.delete("work", automaticProfile: "travel")
        #expect(book.choice == .automatic)
        #expect(book.active == "travel")
    }

    @Test func d1UnderAutomaticWithNoAnswerFromTheRulesTheNoRuleMatchesProfileIsOnNext() {
        let rules = [rule("r1", uses: "work"), rule("r2", uses: normal)]
        var book = book(choice: .automatic, active: "work", rules: rules, noMatchProfile: "travel")
        var stale = book
        book.delete("work")
        #expect(book.active == "travel")
        stale.delete("work", automaticProfile: "work")
        #expect(stale.active == "travel", "the deleted profile can't be on next")
    }

    @Test func deletingAProfileThatIsNotOnKeepsTheOneThatIs() {
        let rules = [rule("r1", uses: "work"), rule("r2", uses: "travel")]
        var book = book(choice: .automatic, active: "travel", rules: rules)
        book.delete("work")
        #expect(book.choice == .automatic)
        #expect(book.active == "travel")
    }

    @Test func d2DeletingTheNoRuleMatchesProfilePutsNormalInItsPlace() {
        var book = book(rules: [rule("r1", uses: "travel")], noMatchProfile: "work")
        book.delete("work")
        #expect(book.noMatchProfile == normal)
    }

    @Test func d3DeletingTheHandChoiceSelectsAutomaticWhenRulesRemain() {
        var book = book(choice: .profile("work"), active: "work", rules: [rule("r1", uses: "travel")], noMatchProfile: "travel")
        book.delete("work")
        #expect(book.choice == .automatic)
        #expect(book.active == "travel")
    }

    @Test func d3DeletingTheHandChoiceSelectsNormalWhenNoRuleRemains() {
        var book = book(choice: .profile("work"), active: "work", rules: [rule("r1", uses: "work")], noMatchProfile: "travel")
        book.delete("work")
        #expect(book.choice == .profile(normal))
        #expect(book.active == normal)
        #expect(book.profile(normal)?.set == normalSet)
    }

    @Test func d4WhenTheLastRuleGoesUnderAutomaticTheNoRuleMatchesProfileIsTheHandChoice() {
        var book = book(choice: .automatic, active: "work", rules: [rule("r1", uses: "work")], noMatchProfile: "travel")
        book.delete("work")
        #expect(book.rules.isEmpty)
        #expect(book.choice == .profile("travel"))
        #expect(book.active == "travel")
    }

    @Test func d5DeletingTheLastProfileDeletesTheRulesForNormalAndSelectsNormal() {
        var book = book(choice: .automatic, active: "travel", rules: [rule("r1", uses: normal), rule("r2", uses: "travel")], noMatchProfile: "travel")
        book.delete("work")
        #expect(book.rules.count == 2)
        book.delete("travel")
        #expect(names(book) == ["Normal"])
        #expect(book.rules.isEmpty)
        #expect(book.choice == .profile(normal))
        #expect(book.active == normal)
        #expect(book.noMatchProfile == normal)
        #expect(book.profile(normal)?.set == normalSet)
    }

    @Test func deletingAProfileNobodyTurnedOnIsNotAChoice() {
        var book = book(hasChosenByHand: false)
        book.delete("work")
        book.delete("travel")
        #expect(!book.hasChosenByHand)
    }

    @Test func deletingAProfileThatIsGoneChangesNothing() {
        var book = book()
        let before = book
        book.delete("gone")
        #expect(book == before)
    }
}
