//
//  DebugLaunchRouteTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

#if DEBUG
/// The Debug-only QA routes: each launch argument or defaults key maps to its destination.
/// A Release build compiles none of this (docs/testing/debug-launch-routes.md).
struct DebugLaunchRouteTests {
    private let executable = "/Applications/Ice 2 Debug.app/Contents/MacOS/Ice 2"

    @Test func eachSwitchMapsToItsDestination() {
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugOpenIceBar"]) == [.openIceBar])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugOpenMenuBarItems"]) == [.openMenuBarItems])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugOpenAddApp"]) == [.openAddApp])
    }

    @Test func revealTakesTheNameAfterIt() {
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugReveal", "Bartender Test"]) == [.reveal("Bartender Test")])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugReveal", "com.example.App"]) == [.reveal("com.example.App")])
    }

    @Test func addAppTakesAPathAndAnOptionalVisibility() {
        let path = "/Applications/Some App.app"
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugAddApp", path]) == [.addApp(path: path, visibility: .hide)])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugAddApp", path, "invisible"]) == [.addApp(path: path, visibility: .invisible)])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugAddApp", path, "Hide"]) == [.addApp(path: path, visibility: .hide)])
    }

    @Test func argumentDomainYesAndNo() {
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugOpenIceBar", "YES"]) == [.openIceBar])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugOpenIceBar", "NO"]).isEmpty)
    }

    @Test func severalRoutesRunInOrder() {
        let arguments = [executable, "-IceDebugOpenIceBar", "-IceDebugReveal", "Clock", "-IceDebugOpenAddApp"]
        #expect(DebugLaunchRoute.routes(arguments: arguments) == [.openIceBar, .reveal("Clock"), .openAddApp])
    }

    @Test func missingValuesAndUnknownArgumentsAreIgnored() {
        #expect(DebugLaunchRoute.routes(arguments: [executable]).isEmpty)
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugReveal"]).isEmpty)
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-IceDebugAddApp", "-IceDebugOpenAddApp"]) == [.openAddApp])
        #expect(DebugLaunchRoute.routes(arguments: [executable, "-NSDocumentRevisionsDebugMode", "YES", "IceDebugOpenIceBar"]).isEmpty)
    }

    @Test func defaultsKeysMapToTheSameDestinations() {
        #expect(DebugLaunchRoute.route(key: "IceDebugOpenIceBar", defaultsValue: true) == .openIceBar)
        #expect(DebugLaunchRoute.route(key: "IceDebugOpenIceBar", defaultsValue: false) == nil)
        #expect(DebugLaunchRoute.route(key: "IceDebugOpenMenuBarItems", defaultsValue: "YES") == .openMenuBarItems)
        #expect(DebugLaunchRoute.route(key: "IceDebugOpenAddApp", defaultsValue: NSNumber(value: true)) == .openAddApp)
        #expect(DebugLaunchRoute.route(key: "IceDebugReveal", defaultsValue: "Clock") == .reveal("Clock"))
        #expect(DebugLaunchRoute.route(key: "IceDebugReveal", defaultsValue: "  ") == nil)
        #expect(DebugLaunchRoute.route(key: "IceDebugAddApp", defaultsValue: "/Applications/A.app") == .addApp(path: "/Applications/A.app", visibility: .hide))
        #expect(DebugLaunchRoute.route(key: "IceDebugAddApp", defaultsValue: ["/Applications/A.app", "invisible"]) == .addApp(path: "/Applications/A.app", visibility: .invisible))
        #expect(DebugLaunchRoute.route(key: "IceDebugAddApp", defaultsValue: ["/Applications/A.app", "sideways"]) == nil)
        #expect(DebugLaunchRoute.route(key: "SomethingElse", defaultsValue: true) == nil)
    }

    @Test func revealMatchesTheDisplayNameOrBundleIdIgnoringCase() {
        #expect(DebugLaunchRoute.matches("clock", name: "Clock", bundleIdentifier: "com.apple.menuextra.clock"))
        #expect(DebugLaunchRoute.matches("COM.EXAMPLE.APP", name: "Example", bundleIdentifier: "com.example.app"))
        #expect(!DebugLaunchRoute.matches("Clo", name: "Clock", bundleIdentifier: nil))
    }
}
#endif
