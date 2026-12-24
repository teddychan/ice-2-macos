//
//  ProfileMenuModelTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// The profile items of the Ice menu.
@MainActor
struct ProfileMenuModelTests {
    private let normal = Profile.normalID

    private func book(
        choice: ProfileChoice = .profile(Profile.normalID),
        active: Profile.ID = Profile.normalID,
        hasChosenByHand: Bool = false,
        rules: [ProfileRule] = []
    ) -> ProfileBook {
        ProfileBook(
            profiles: [
                Profile(id: "work", name: "Work", set: ProfileSet()),
                Profile(id: normal, name: "Normal", set: ProfileSet()),
                Profile(id: "presenting", name: "Presenting", set: ProfileSet()),
            ],
            choice: choice,
            active: active,
            hasChosenByHand: hasChosenByHand,
            rules: rules
        )
    }

    private func menu(_ book: ProfileBook) -> ProfileMenuModel? {
        withEnglish { ProfileMenuModel(book: book) }
    }

    @Test func withNoProfilesTheMenuGetsNothing() {
        #expect(menu(ProfileBook(liveSet: IceSettings())) == nil)
    }

    @Test func theMenuListsNormalThenEachProfileUnderAHeading() throws {
        let menu = try #require(self.menu(book()))
        #expect(menu.heading == "Profiles")
        #expect(menu.items.map(\.id) == [normal, "work", "presenting"])
        #expect(menu.items.map(\.title) == ["Default", "Work", "Presenting"])
    }

    @Test func beforeAFirstChoiceNormalIsCheckedWithNoSecondLine() throws {
        let menu = try #require(self.menu(book()))
        #expect(menu.items.filter(\.isChecked).map(\.id) == [normal])
        #expect(menu.items.allSatisfy { $0.subtitle == nil })
    }

    @Test func aHandChoiceIsCheckedAndSaysSo() throws {
        var book = book()
        book.choose("presenting")
        let menu = try #require(self.menu(book))
        #expect(menu.items.map(\.isChecked) == [false, false, true])
        #expect(menu.items.map(\.subtitle) == [nil, nil, "Chosen by you"])
    }

    @Test func aBookWithRulesOrAutomaticChecksTheProfileThatIsOnWithNoSecondLine() throws {
        let rules = [ProfileRule(id: "r1", profile: "work", conditions: [.powerSource(.battery)])]
        for book in [
            book(choice: .automatic, active: "work", hasChosenByHand: true, rules: rules),
            book(choice: .profile("work"), hasChosenByHand: true, rules: rules),
        ] {
            let menu = try #require(self.menu(book))
            #expect(menu.items.map(\.id) == [normal, "work", "presenting"], "Automatic is not listed")
            #expect(menu.items.filter(\.isChecked).map(\.id) == ["work"])
            #expect(menu.items.allSatisfy { $0.subtitle == nil })
        }
    }
}
