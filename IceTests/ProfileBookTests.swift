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

    // MARK: I1: items new to the book

    @Test func i1ANewItemJoinsTheEndOfEveryProfileWithTheDefaultAsItIsThen() {
        var book = book(choice: .profile("work"), active: "work")
        book.join(["system:3"], hidden: true)
        book.join(["system:5", "system:7"], hidden: false)

        #expect(book.profile(normal)?.set == ProfileSet(
            hidden: ["system:1", "system:6", "system:3"],
            invisible: ["system:6"],
            order: ["system:6", "system:1", "system:3", "system:5", "system:7"]
        ))
        #expect(book.profile("work")?.set == ProfileSet(
            hidden: ["bundle:com.example.chat", "system:3"],
            order: ["bundle:com.example.chat", "system:1", "system:3", "system:5", "system:7"]
        ))
        #expect(book.profile("travel")?.set == ProfileSet(
            hidden: ["system:3"],
            order: ["system:3", "system:5", "system:7"]
        ), "Travel was never on")
    }

    @Test func i1AnItemAProfileAlreadyHoldsKeepsItsChoiceAndPlaceThere() {
        var book = book()
        book.join(["system:1", "system:1"], hidden: true)
        #expect(book.profile(normal)?.set == normalSet)
        #expect(book.profile("work")?.set == workSet, "shown in Work, although the default is Hide")
        #expect(book.profile("travel")?.set == ProfileSet(hidden: ["system:1"], order: ["system:1"]))
    }

    // MARK: An older version's save

    /// What an older version left: Chat is shown now, Sound is hidden and a new app was added.
    private func olderSave(hideNewItems: Bool) -> IceSettings {
        var settings = IceSettings()
        settings.hidden = ["system:5", "bundle:com.example.notes", "bundle:com.example.notes.helper"]
        settings.invisible = ["system:5"]
        settings.order = ["system:5", "system:1", "bundle:com.example.chat", "bundle:com.example.notes"]
        settings.addedApps = ["com.example.notes": AddedApp(path: "/Applications/Notes.app", helpers: ["com.example.notes.helper"])]
        settings.hideNewItems = hideNewItems
        return settings
    }

    @Test func anOlderVersionsSaveGoesIntoTheProfileThatWasOn() {
        let rules = [rule("r1", uses: "travel")]
        var book = book(choice: .profile("work"), active: "work", rules: rules, noMatchProfile: "travel")
        book.addedApps = ["com.example.chat": AddedApp(path: "/Applications/Chat.app")]
        let settings = olderSave(hideNewItems: false)

        book.takeIn(olderSave: settings)

        #expect(book.exported(into: settings) == settings, "the profile that is on is the live set")
        #expect(book.addedApps == settings.addedApps)
        #expect(names(book) == ["Normal", "Work", "Travel"])
        #expect(book.choice == .profile("work"))
        #expect(book.active == "work")
        #expect(book.rules == rules)
        #expect(book.noMatchProfile == "travel")
    }

    @Test func anOlderVersionsSaveOnlyAddsItsNewItemsToTheOtherProfiles() {
        var book = book(choice: .profile("work"), active: "work")
        book.takeIn(olderSave: olderSave(hideNewItems: false))

        #expect(book.profile(normal)?.set == ProfileSet(
            hidden: normalSet.hidden,
            invisible: normalSet.invisible,
            order: normalSet.order + ["system:5", "bundle:com.example.chat", "bundle:com.example.notes"]
        ), "every choice Normal had is kept, system:1 included, which the save shows")
        #expect(book.profile("travel")?.set == ProfileSet(
            order: ["system:5", "system:1", "bundle:com.example.chat", "bundle:com.example.notes"]
        ))
    }

    @Test func anOlderVersionsNewItemsJoinTheOtherProfilesWithItsDefault() {
        var book = book()
        book.takeIn(olderSave: olderSave(hideNewItems: true))

        #expect(book.profile(normal)?.set == ProfileSet(liveSet: olderSave(hideNewItems: true)))
        #expect(book.profile("work")?.set == ProfileSet(
            hidden: ["bundle:com.example.chat", "system:5", "bundle:com.example.notes"],
            order: ["bundle:com.example.chat", "system:1", "system:5", "bundle:com.example.notes"]
        ), "Chat stays hidden in Work, although the save shows it")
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

    @Test func a201stProfileIsNotMade() {
        var book = ProfileBook(profiles: [Profile(id: "work", name: "Work", set: workSet)] + (3..<200).map { number in
            Profile(id: "p\(number)", name: "Profile \(number)", set: ProfileSet())
        })
        #expect(book.profiles.count == 199, "Normal included")
        let last = book.addProfile(named: "The last", reserved: reserved)
        #expect(last != nil)
        #expect(book.profiles.count == 200)
        #expect(!book.canAddProfile)
        let full = book

        let refused = book.addProfile(named: "One more", reserved: reserved)
        #expect(refused == nil)
        #expect(book == full)

        book.delete("work")
        #expect(book.canAddProfile)
        let added = book.addProfile(named: "One more", reserved: reserved)
        #expect(added != nil)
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

    /// Names as typed or stored, and as they are kept.
    static let uncleanNames: [(raw: String, clean: String)] = [
        ("Work\nand\r\nhome", "Work and home"),
        ("a\u{2028}b\u{2029}c\u{85}d\u{0}e\tf\u{7F}g", "a b c d e f g"),
        ("  Work \n\n  late  ", "Work late"),
        (String(repeating: "x", count: 51), String(repeating: "x", count: 50)),
        // The cut falls on the space.
        (String(repeating: "x", count: 49) + " yz", String(repeating: "x", count: 49)),
        // Each is one character made of several parts.
        (String(repeating: "👩‍👩‍👧", count: 60), String(repeating: "👩‍👩‍👧", count: 50)),
        (String(repeating: "e\u{301}", count: 60), String(repeating: "e\u{301}", count: 50)),
    ]

    @Test(arguments: uncleanNames.indices)
    func e3ATypedNameIsCleanedAndCutTo50Characters(index: Int) throws {
        let (raw, clean) = Self.uncleanNames[index]
        var book = book()
        let added = book.addProfile(named: raw, reserved: reserved)
        let id = try #require(added)
        #expect(book.profile(id)?.name == clean)
        book.delete(id)
        book.rename("work", to: raw, reserved: reserved)
        #expect(book.profile("work")?.name == clean)
    }

    @Test func e3ANumberStillFitsALongName() {
        var book = book()
        let long = String(repeating: "x", count: 60)
        for _ in 0..<10 {
            _ = book.addProfile(named: long, reserved: reserved)
        }
        let added = names(book).dropFirst(3)
        #expect(added.first == String(repeating: "x", count: 50))
        #expect(added.dropFirst().first == String(repeating: "x", count: 48) + " 2")
        #expect(added.last == String(repeating: "x", count: 47) + " 10")
        #expect(Set(added).count == 10)
    }

    @Test func e3ANameInUseGetsTheNextFreeNumber() {
        var book = book()
        _ = book.addProfile(named: "Work", reserved: reserved)
        _ = book.addProfile(named: " work ", reserved: reserved)
        #expect(names(book) == ["Normal", "Work", "Travel", "Work 2", "work 3"])
    }

    @Test func e3ATakenNameThatEndsInANumberGetsTheNextFreeNumber() {
        var book = book()
        book.rename("work", to: "Work 2", reserved: reserved)
        #expect(book.availableName("Work 2", reserved: reserved) == "Work 3")
        book.rename("travel", to: "Work 3", reserved: reserved)
        #expect(book.availableName("Work 2", reserved: reserved) == "Work 4")
        #expect(book.availableName("Work 7", reserved: reserved) == "Work 7", "free, so it stays as typed")

        // Numbers that can't be raised, or aren't one, get a number of their own.
        for name in ["2027", "Work 9223372036854775807", "Work -5"] {
            book.rename("work", to: name, reserved: reserved)
            #expect(book.availableName(name, reserved: reserved) == "\(name) 2")
        }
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
