//
//  ProfileMovesTests.swift
//  IceTests
//

import Foundation
import SwiftUI
import Testing
@testable import Ice_2

/// Moves in the item lists, named by profile, item and neighbour as they were on screen (E1).
struct ProfileMovesTests {
    private let battery = "system:0"
    private let bluetooth = "system:1"
    private let sound = "system:5"
    private let wifi = "system:6"

    /// Normal, Work and Travel, each with an order of its own.
    private func book() -> ProfileBook {
        ProfileBook(
            profiles: [
                Profile(id: Profile.normalID, name: "Normal", set: ProfileSet(order: [battery, bluetooth, sound, wifi])),
                Profile(id: "work", name: "Work", set: ProfileSet(hidden: [sound], order: [wifi, sound, bluetooth, battery])),
                Profile(id: "travel", name: "Travel", set: ProfileSet(order: [sound, wifi, battery, bluetooth])),
            ],
            choice: .profile("travel")
        )
    }

    private func order(_ id: Profile.ID, in book: ProfileBook) -> [String]? {
        book.profile(id)?.set.order
    }

    // MARK: E1

    @Test func e1AMoveGoesBesideTheNeighbourItNamesInItsOwnProfileOnly() {
        let rows = [wifi, sound, bluetooth, battery]
        var book = book()
        let before = book

        book.move(ProfileMove(profile: "work", item: battery, place: .before(sound)), within: rows)
        #expect(order("work", in: book) == [wifi, battery, sound, bluetooth])
        #expect(book.profile("work")?.set.hidden == [sound])
        #expect(book.profile(Profile.normalID) == before.profile(Profile.normalID))
        #expect(book.profile("travel") == before.profile("travel"), "Travel is on, Work's rows were on screen")
        #expect(book.active == "travel")

        book = before
        book.move(ProfileMove(profile: "work", item: wifi, place: .after(bluetooth)), within: rows)
        #expect(order("work", in: book) == [sound, bluetooth, wifi, battery])
    }

    @Test func e1AMoveFindsItsNeighbourWhereverItIsNow() {
        // The rows were wifi, sound, bluetooth, battery on screen. They changed before the drop.
        var book = book()
        book.replaceSet(of: "work", with: ProfileSet(order: [battery, bluetooth, "system:3", sound, wifi]))
        book.move(
            ProfileMove(profile: "work", item: wifi, place: .before(bluetooth)),
            within: [battery, bluetooth, "system:3", sound, wifi]
        )
        #expect(order("work", in: book) == [battery, wifi, bluetooth, "system:3", sound])
    }

    @Test func e1AMoveToTheEndOfTheList() {
        var book = book()
        book.move(ProfileMove(profile: "work", item: wifi, place: .end), within: [wifi, sound, bluetooth, battery])
        #expect(order("work", in: book) == [sound, bluetooth, battery, wifi])
    }

    @Test func aMoveKeepsThePlacesOfItemsThatAreNotListed() {
        // Bluetooth isn't in the list now, so it stays second.
        var book = book()
        book.move(ProfileMove(profile: Profile.normalID, item: battery, place: .end), within: [battery, sound, wifi])
        #expect(order(Profile.normalID, in: book) == [sound, bluetooth, wifi, battery])
    }

    @Test func e1NothingHappensWhenTheProfileTheItemOrTheNeighbourIsGone() {
        let rows = [wifi, sound, bluetooth, battery]
        let before = book()
        let moves: [(ProfileMove, [String])] = [
            (ProfileMove(profile: "gone", item: wifi, place: .end), rows),
            (ProfileMove(profile: "work", item: "bundle:com.example.gone", place: .end), rows),
            (ProfileMove(profile: "work", item: wifi, place: .before("bundle:com.example.gone")), rows),
            (ProfileMove(profile: "work", item: wifi, place: .after("bundle:com.example.gone")), rows),
            // Still stored, but no longer a row.
            (ProfileMove(profile: "work", item: wifi, place: .end), [sound, bluetooth, battery]),
            (ProfileMove(profile: "work", item: wifi, place: .before(battery)), [wifi, sound, bluetooth]),
        ]
        for (move, rows) in moves {
            var book = before
            book.move(move, within: rows)
            #expect(book == before, "\(move)")
        }
    }

    @Test func aMoveBesideItselfChangesNothing() {
        let rows = [wifi, sound, bluetooth, battery]
        var book = book()
        let before = book
        book.move(ProfileMove(profile: "work", item: sound, place: .before(sound)), within: rows)
        book.move(ProfileMove(profile: "work", item: sound, place: .after(sound)), within: rows)
        #expect(book == before)
    }

    // MARK: Drags

    @Test func aDropOntoAnItemTakesItsPlaceAndNamesIt() {
        let rows = ["a", "b", "c", "d"]
        let right = ProfileMove(dropping: "a", onto: "c", rows: rows, profile: "work")
        #expect(right == ProfileMove(profile: "work", item: "a", place: .after("c")))
        #expect(right?.applied(to: rows) == ["b", "c", "a", "d"])
        let left = ProfileMove(dropping: "d", onto: "b", rows: rows, profile: "work")
        #expect(left == ProfileMove(profile: "work", item: "d", place: .before("b")))
        #expect(left?.applied(to: rows) == ["a", "d", "b", "c"])
        #expect(left?.applied(to: ["a", "c", "d"]) == nil, "the target left before the drop landed")
        #expect(ProfileMove(dropping: "a", onto: "a", rows: rows, profile: "work") == nil)
        #expect(ProfileMove(dropping: "gone", onto: "a", rows: rows, profile: "work") == nil)
    }
}
