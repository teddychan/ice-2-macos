//
//  ProfileBookCodingTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// The stored text of a ``ProfileBook``. Ice 2 3.4.0 fixed this format: the literals here are
/// what it wrote, so never edit them. Every later release must read them to the same values.
struct ProfileBookCodingTests {
    // MARK: The format

    /// One saved example of each kind of condition.
    private static let storedConditions: [(text: String, condition: RuleCondition)] = [
        (
            #"{"days":["mon","tue","wed","thu","fri"],"end":1020,"kind":"time","start":540}"#,
            .time(start: 540, end: 1020, days: [.monday, .tuesday, .wednesday, .thursday, .friday])
        ),
        (
            #"{"days":["sat","sun"],"end":0,"kind":"time","start":1439}"#,
            .time(start: 1439, end: 0, days: [.saturday, .sunday])
        ),
        (#"{"comparison":"below","kind":"batteryLevel","percent":5}"#, .batteryLevel(.below, percent: 5)),
        (#"{"comparison":"above","kind":"batteryLevel","percent":95}"#, .batteryLevel(.above, percent: 95)),
        (#"{"kind":"powerSource","source":"battery"}"#, .powerSource(.battery)),
        (#"{"kind":"powerSource","source":"adapter"}"#, .powerSource(.adapter)),
        (
            #"{"bundle":"us.zoom.xos","kind":"appRunning","name":"zoom.us"}"#,
            .appRunning(RuleApp(bundle: "us.zoom.xos", name: "zoom.us"))
        ),
        (
            #"{"bundle":"com.apple.iWork.Keynote","kind":"appInFront","name":"Keynote"}"#,
            .appInFront(RuleApp(bundle: "com.apple.iWork.Keynote", name: "Keynote"))
        ),
    ]

    @Test(arguments: storedConditions.indices)
    func aStoredConditionReadsAndWritesTheSame(index: Int) throws {
        let (text, condition) = Self.storedConditions[index]
        #expect(try JSONDecoder().decode(RuleCondition.self, from: Data(text.utf8)) == condition)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(condition), as: UTF8.self) == text)
    }

    /// A whole book, one line of stored text (a backslash at the end of a line joins them).
    private static let storedBook = #"""
    {"active":"5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10",\#
    "addedApps":{"com.example.chat":{"helpers":["com.example.chat.helper"],"iconBundle":"com.example.chat.helper","path":"/Applications/Chat.app"}},\#
    "choice":{"kind":"automatic"},\#
    "everChosenByHand":true,\#
    "format":1,\#
    "noMatchProfile":"normal",\#
    "normalOrderSaved":true,\#
    "profiles":[\#
    {"id":"normal","name":"Normal","set":{"hidden":["bundle:com.example.chat","bundle:com.example.chat.helper","system:1"],"invisible":["system:1"],"order":["system:6","bundle:com.example.chat","system:1"]}},\#
    {"id":"5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10","name":"Work","set":{"hidden":["system:6"],"invisible":[],"order":["system:1","system:6","bundle:com.example.chat"]}}],\#
    "reorderingAllowed":true,\#
    "revision":42,\#
    "rules":[\#
    {"conditions":[{"days":["mon","tue","wed","thu","fri"],"end":1020,"kind":"time","start":540},{"kind":"powerSource","source":"adapter"}],"id":"E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C01","profile":"5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10"},\#
    {"conditions":[{"comparison":"below","kind":"batteryLevel","percent":30},{"bundle":"com.apple.iWork.Keynote","kind":"appInFront","name":"Keynote"}],"id":"E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C02","profile":"normal"},\#
    {"conditions":[{"bundle":"us.zoom.xos","kind":"appRunning","name":"zoom.us"}],"id":"E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C03","profile":"5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10"}]}
    """#

    @Test func aStoredBookReadsToTheSameValues() throws {
        let work = "5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10"
        let book = try read(Self.storedBook)

        #expect(book.revision == 42)
        #expect(book.profiles == [
            Profile(id: "normal", name: "Normal", set: ProfileSet(
                hidden: ["bundle:com.example.chat", "bundle:com.example.chat.helper", "system:1"],
                invisible: ["system:1"],
                order: ["system:6", "bundle:com.example.chat", "system:1"]
            )),
            Profile(id: work, name: "Work", set: ProfileSet(
                hidden: ["system:6"],
                order: ["system:1", "system:6", "bundle:com.example.chat"]
            )),
        ])
        #expect(book.addedApps == ["com.example.chat": AddedApp(
            path: "/Applications/Chat.app",
            helpers: ["com.example.chat.helper"],
            iconBundle: "com.example.chat.helper"
        )])
        #expect(book.choice == .automatic)
        #expect(book.active == work)
        #expect(book.hasChosenByHand)
        #expect(book.rules == [
            ProfileRule(id: "E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C01", profile: work, conditions: [
                .time(start: 540, end: 1020, days: [.monday, .tuesday, .wednesday, .thursday, .friday]),
                .powerSource(.adapter),
            ]),
            ProfileRule(id: "E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C02", profile: "normal", conditions: [
                .batteryLevel(.below, percent: 30),
                .appInFront(RuleApp(bundle: "com.apple.iWork.Keynote", name: "Keynote")),
            ]),
            ProfileRule(id: "E1B7C0D2-0F43-4B6E-8A7C-2D5E9F1A3C03", profile: work, conditions: [
                .appRunning(RuleApp(bundle: "us.zoom.xos", name: "zoom.us")),
            ]),
        ])
        #expect(book.noMatchProfile == "normal")
        #expect(book.allowsReordering)
        #expect(book.hasSavedNormalOrder)
    }

    @Test func aBookIsWrittenAsTheStoredText() throws {
        #expect(String(decoding: try read(Self.storedBook).encoded(), as: UTF8.self) == Self.storedBook)
    }

    /// The first test builds of 3.4.0 showed the built-in profile as Normal and stored that name.
    @MainActor
    @Test func theBuiltInProfileIsShownAsDefaultAndStoredAsNormal() throws {
        let stored = #"""
        {"active":"normal","addedApps":{},"choice":{"kind":"profile","profile":"normal"},"everChosenByHand":true,\#
        "format":1,"noMatchProfile":"normal","normalOrderSaved":false,"profiles":[\#
        {"id":"normal","name":"Normal","set":{"hidden":["system:1"],"invisible":[],"order":["system:6","system:1"]}},\#
        {"id":"5B0C4A0E-7A52-4C1B-9E57-0C1D3F6A2B10","name":"Work","set":{"hidden":[],"invisible":[],"order":[]}}],\#
        "reorderingAllowed":false,"revision":7,"rules":[]}
        """#
        let book = try read(stored)
        #expect(withEnglish { book.profiles.map(\.displayName) } == ["Default", "Work"])
        #expect(book.profile("normal")?.set == ProfileSet(hidden: ["system:1"], order: ["system:6", "system:1"]))
        #expect(String(decoding: try book.encoded(), as: UTF8.self) == stored)
    }

    @Test func aHandChoiceIsStoredWithItsProfile() throws {
        var book = try read(Self.storedBook)
        book.choose("normal")
        let text = String(decoding: try book.encoded(), as: UTF8.self)
        #expect(text.contains(#""choice":{"kind":"profile","profile":"normal"}"#))
        #expect(try read(text) == book)
    }

    @Test func aBookMadeFromTodaysChoicesComesBackTheSame() throws {
        var settings = IceSettings()
        settings.hidden = ["system:1"]
        settings.order = ["system:1"]
        let book = ProfileBook(liveSet: settings)
        #expect(ProfileBook.read(try book.encoded()) == .book(book))
    }

    // MARK: Restored data

    private static let normalText = #"{"id":"normal","name":"Normal","set":{"hidden":["system:1"],"invisible":[],"order":["system:1"]}}"#
    private static let workText = #"{"id":"work","name":"Work","set":{"hidden":[],"invisible":[],"order":[]}}"#
    private static let goodRule = #"{"id":"good","profile":"work","conditions":[{"kind":"powerSource","source":"battery"}]}"#

    private func read(_ text: String) throws -> ProfileBook {
        guard case let .book(book) = ProfileBook.read(Data(text.utf8)) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return book
    }

    /// A book's stored text, with one part replaced at a time.
    private func stored(
        profiles: String = "\(normalText),\(workText)",
        rules: String = goodRule,
        choice: String = #"{"kind":"automatic"}"#,
        active: String = #""work""#,
        noMatchProfile: String = #""normal""#,
        more: String = ""
    ) -> String {
        """
        {"format":1,"revision":3,"profiles":[\(profiles)],"addedApps":{},"choice":\(choice),"active":\(active),\
        "everChosenByHand":true,"rules":[\(rules)],"noMatchProfile":\(noMatchProfile),\
        "reorderingAllowed":false,"normalOrderSaved":false\(more)}
        """
    }

    private static let keynoteInFront = #"{"kind":"appInFront","bundle":"com.apple.iWork.Keynote","name":"Keynote"}"#

    /// Conditions that can't be read, each stored beside a good one.
    private static let badConditions = [
        #"{"kind":"batteryLevel","comparison":"below","percent":300}"#,
        #"{"kind":"batteryLevel","comparison":"below","percent":4}"#,
        #"{"kind":"batteryLevel","comparison":"above","percent":96}"#,
        #"{"kind":"batteryLevel","comparison":"around","percent":30}"#,
        #"{"kind":"batteryLevel","comparison":"below"}"#,
        #"{"kind":"batteryLevel","comparison":"below","percent":"30"}"#,
        #"{"kind":"time","start":-1,"end":60,"days":["mon"]}"#,
        #"{"kind":"time","start":0,"end":1440,"days":["mon"]}"#,
        #"{"kind":"time","start":0,"end":60,"days":[]}"#,
        #"{"kind":"time","start":0,"end":60,"days":["mon","someday"]}"#,
        #"{"kind":"powerSource","source":"sun"}"#,
        #"{"kind":"appRunning","bundle":"","name":"Nothing"}"#,
        #"{"kind":"appRunning","name":"Nothing"}"#,
        #"{"kind":"wifi","network":"Office"}"#,
        #"{"percent":30}"#,
        "null",
        "7",
    ]

    /// "Below 30 and Keynote in front" with a bad battery value must not become "Keynote in
    /// front", which would match far more often.
    @Test(arguments: badConditions)
    func aRuleWithOneBadConditionIsDroppedWhole(bad: String) throws {
        let rule = #"{"id":"bad","profile":"work","conditions":[\#(bad),\#(Self.keynoteInFront)]}"#
        let book = try read(stored(rules: "\(rule),\(Self.goodRule)"))
        #expect(book.rules.map(\.id) == ["good"])
        #expect(book.profiles.map(\.name) == ["Normal", "Work"])
        #expect(book.choice == .automatic)
        #expect(book.active == "work")
    }

    @Test(arguments: [
        #"{"id":"bad","profile":"gone","conditions":[{"kind":"powerSource","source":"battery"}]}"#,
        #"{"id":"bad","profile":"work","conditions":[]}"#,
        #"{"id":"bad","profile":"work"}"#,
        #"{"id":"bad","conditions":[{"kind":"powerSource","source":"battery"}]}"#,
        #"{"id":"","profile":"work","conditions":[{"kind":"powerSource","source":"battery"}]}"#,
        #"{"profile":"work","conditions":[{"kind":"powerSource","source":"battery"}]}"#,
        #""rule""#,
        "null",
    ])
    func aBadRuleIsDroppedAndTheOthersStay(bad: String) throws {
        let book = try read(stored(rules: "\(bad),\(Self.goodRule)"))
        #expect(book.rules.map(\.id) == ["good"])
        #expect(book.profiles.map(\.name) == ["Normal", "Work"])
    }

    @Test func aSecondRuleWithTheSameIdIsDropped() throws {
        let second = #"{"id":"good","profile":"normal","conditions":[{"kind":"powerSource","source":"adapter"}]}"#
        let book = try read(stored(rules: "\(Self.goodRule),\(second)"))
        #expect(book.rules.map(\.profile) == ["work"])
    }

    @Test func whenEveryRuleIsBadAutomaticEndsAsIfTheLastRuleWasDeleted() throws {
        let book = try read(stored(rules: "7", noMatchProfile: #""work""#))
        #expect(book.rules.isEmpty)
        #expect(book.choice == .profile("work"))
        #expect(book.active == "work")
    }

    @Test func anIdIceCannotHideIsDroppedFromItsSet() throws {
        let work = #"""
        {"id":"work","name":"Work","set":{"hidden":["system:1","system:2","bundle:","bundle:com.apple.MenuBarAgent",4,null],\#
        "invisible":["nonsense","system:1"],"order":["system:8","bundle:com.example.chat","system:1"]}}
        """#
        let book = try read(stored(profiles: "\(Self.normalText),\(work)"))
        #expect(book.profile("work")?.set == ProfileSet(
            hidden: ["system:1"],
            invisible: ["system:1"],
            order: ["bundle:com.example.chat", "system:1"]
        ))
    }

    /// Fault 2 of the screen test: after a relaunch the strip had the Ice icon at the right end.
    @Test func theIceIconKeepsItsPlaceInTheOrderAndIsNeverHidden() throws {
        let ice = SettingsModel.iceIconID
        let work = #"{"id":"work","name":"Work","set":{"hidden":["\#(ice)"],"invisible":["\#(ice)"],"order":["system:6","\#(ice)","system:1"]}}"#
        let book = try read(stored(profiles: "\(Self.normalText),\(work)"))
        #expect(book.profile("work")?.set == ProfileSet(order: ["system:6", ice, "system:1"]))
        #expect(try read(String(decoding: book.encoded(), as: UTF8.self)) == book)
    }

    /// A move is refused in an order that holds an id twice.
    @Test func ofAnIdStoredTwiceInAnOrderTheFirstCounts() throws {
        let order = ["system:6", "system:1", "system:6", "system:5", "system:1"]
        let work = #"{"id":"work","name":"Work","set":{"order":["system:6","system:1","system:6","system:5","system:1"]}}"#
        var book = try read(stored(profiles: "\(Self.normalText),\(work)"))
        #expect(book.profile("work")?.set.order == ["system:6", "system:1", "system:5"])

        book.move(ProfileMove(profile: "work", item: "system:5", place: .before("system:6")), within: ["system:6", "system:1", "system:5"])
        #expect(book.profile("work")?.set.order == ["system:5", "system:6", "system:1"])

        // The same in settings from before profiles.
        var settings = IceSettings()
        settings.order = order
        #expect(ProfileBook(liveSet: settings).profile("normal")?.set.order == ["system:6", "system:1", "system:5"])
    }

    @Test(arguments: [#""gone""#, "null", "7"])
    func anUnknownNoRuleMatchesProfileBecomesNormal(stored value: String) throws {
        #expect(try read(stored(noMatchProfile: value)).noMatchProfile == "normal")
    }

    @Test(arguments: [#"{"kind":"profile","profile":"gone"}"#, #"{"kind":"profile"}"#, #"{"kind":"dice"}"#, "null", "7"])
    func anUnknownChoiceBecomesNormal(value: String) throws {
        let book = try read(stored(choice: value))
        #expect(book.choice == .profile("normal"))
        #expect(book.active == "normal")
        #expect(book.rules.map(\.id) == ["good"])
    }

    @Test func underAutomaticAnUnknownProfileThatIsOnBecomesTheNoRuleMatchesProfile() throws {
        let book = try read(stored(active: #""gone""#, noMatchProfile: #""work""#))
        #expect(book.choice == .automatic)
        #expect(book.active == "work")
    }

    @Test func aRenamedNormalGetsItsNameBackAndKeepsItsSet() throws {
        let renamed = Self.normalText.replacingOccurrences(of: #""name":"Normal""#, with: #""name":"Home""#)
        let unnamed = Self.normalText.replacingOccurrences(of: #""name":"Normal","#, with: "")
        for text in [renamed, unnamed] {
            let book = try read(stored(profiles: "\(text),\(Self.workText)"))
            #expect(book.profiles.map(\.name) == ["Normal", "Work"])
            #expect(book.profile("normal")?.set.hidden == ["system:1"])
        }
    }

    @Test func aBookWithoutNormalGetsOneThatShowsEverything() throws {
        let book = try read(stored(profiles: Self.workText))
        #expect(book.profiles.map(\.name) == ["Normal", "Work"])
        #expect(book.profile("normal")?.set == ProfileSet())
    }

    @Test func aBadProfileIsDroppedAndTheOthersStay() throws {
        let bad = [
            #"{"id":"","name":"No id","set":{}}"#,
            #"{"id":"blank","name":"  ","set":{}}"#,
            #"{"id":"work","name":"Second Work","set":{}}"#,
            "null",
        ].joined(separator: ",")
        let book = try read(stored(profiles: "\(Self.normalText),\(Self.workText),\(bad)"))
        #expect(book.profiles.map(\.name) == ["Normal", "Work"])
    }

    @Test(arguments: ProfileBookTests.uncleanNames.indices)
    func aStoredNameIsCleanedAndCutTo50Characters(index: Int) throws {
        let (raw, clean) = ProfileBookTests.uncleanNames[index]
        let name = String(decoding: try JSONEncoder().encode(raw), as: UTF8.self)
        let book = try read(stored(profiles: #"\#(Self.normalText),{"id":"work","name":\#(name),"set":{}}"#))
        #expect(book.profile("work")?.name == clean)
    }

    @Test func aStoredNameOfControlCharactersIsNone() throws {
        let blank = #"{"id":"blank","name":"\u0000 \n","set":{}}"#
        #expect(try read(stored(profiles: "\(Self.normalText),\(Self.workText),\(blank)")).profiles.map(\.name) == ["Normal", "Work"])
    }

    /// Stored text of the profiles p1 to p`count`.
    private func manyProfiles(_ count: Int) -> String {
        (1...count).map { #"{"id":"p\#($0)","name":"Profile \#($0)","set":{"order":["system:1"]}}"# }.joined(separator: ",")
    }

    private func rule(_ id: String, uses profile: Profile.ID) -> String {
        #"{"id":"\#(id)","profile":"\#(profile)","conditions":[{"kind":"powerSource","source":"battery"}]}"#
    }

    @Test func onlyTheFirst200ProfilesAreReadAndTheOthersRulesGoWithThem() throws {
        let rules = [rule("kept", uses: "p199"), rule("dropped", uses: "p200")].joined(separator: ",")
        let book = try read(stored(
            profiles: "\(Self.normalText),\(manyProfiles(250))",
            rules: rules,
            choice: #"{"kind":"profile","profile":"p250"}"#,
            noMatchProfile: #""p200""#
        ))
        #expect(book.profiles.map(\.id) == ["normal"] + (1...199).map { "p\($0)" })
        #expect(book.rules.map(\.id) == ["kept"])
        #expect(book.choice == .profile("normal"))
        #expect(book.noMatchProfile == "normal")
    }

    @Test func normalIsAmongTheFirst200WhereverItIsStored() throws {
        let last = try read(stored(profiles: "\(manyProfiles(250)),\(Self.normalText)"))
        #expect(last.profiles.map(\.id) == (1...199).map { "p\($0)" } + ["normal"])
        #expect(last.profile("normal")?.set.hidden == ["system:1"])
        let missing = try read(stored(profiles: manyProfiles(250)))
        #expect(missing.profiles.count == 200)
        #expect(missing.profile("normal") != nil)
    }

    @Test func rulesWithoutAnyProfileAreDroppedAsWhenTheLastProfileIsDeleted() throws {
        let rule = #"{"id":"r","profile":"normal","conditions":[{"kind":"powerSource","source":"battery"}]}"#
        let book = try read(stored(profiles: Self.normalText, rules: rule, active: #""normal""#))
        #expect(book.rules.isEmpty)
        #expect(book.choice == .profile("normal"))
    }

    @Test func aBadAddedAppIsDroppedAndTheOthersStay() throws {
        let apps = #"""
        "addedApps":{"com.example.bad":{"helpers":[]},"com.dragonapp.ice":{"path":"/a","helpers":[]},\#
        "com.example.chat":{"path":"/Applications/Chat.app","helpers":["com.apple.finder","com.example.chat.helper"]}}
        """#
        let book = try read(stored().replacingOccurrences(of: #""addedApps":{}"#, with: apps))
        #expect(book.addedApps == ["com.example.chat": AddedApp(path: "/Applications/Chat.app", helpers: ["com.example.chat.helper"])])
    }

    @Test func aRevisionThatCouldNotBeRaisedStartsAgain() throws {
        for value in ["9223372036854775807", "-1", #""x""#] {
            let text = stored().replacingOccurrences(of: #""revision":3"#, with: #""revision":\#(value)"#)
            #expect(try read(text).revision == 0)
        }
    }

    @Test func unknownKeysAreIgnored() throws {
        #expect(try read(stored(more: #","later":{"a":[1]}"#)) == read(stored()))
    }

    // MARK: Newer and unreadable books

    @Test func aNewerFormatIsReportedAndNotReadAsThisOne() {
        let newer = stored().replacingOccurrences(of: #""format":1"#, with: #""format":2"#)
        #expect(ProfileBook.read(Data(newer.utf8)) == .newerFormat(2))
        #expect(ProfileBook.read(Data(#"{"format":9,"profiles":"moved"}"#.utf8)) == .newerFormat(9))
    }

    @Test(arguments: ["", "{}", "[]", "not a book", #"{"format":0,"profiles":[]}"#, #"{"profiles":[]}"#, #"{"format":1}"#])
    func whatIsNotABookIsUnreadable(text: String) {
        #expect(ProfileBook.read(Data(text.utf8)) == .unreadable)
    }
}
