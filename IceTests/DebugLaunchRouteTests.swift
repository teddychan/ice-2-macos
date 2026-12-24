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

    // MARK: - Running routes

    /// Two Add App picks and two other routes run one at a time, in order: the second pick is
    /// handed over only after the sheet took and finished the first, and the slow Ice Bar route
    /// ends before the reveal starts.
    @MainActor
    @Test func routesRunOneAtATimeAndAPickIsNeverReplaced() async {
        let requests = DebugAddAppRequests()
        let recorder = Recorder()
        let sheet = Task { @MainActor in
            // Stands in for the Add App sheet: takes a pick a moment later, finishes it later still.
            while recorder.taken < 2, !Task.isCancelled {
                if let pick = requests.pick {
                    try? await Task.sleep(for: .milliseconds(30))
                    #expect(requests.pick == pick, "a pick is replaced before the sheet took it")
                    requests.pick = nil
                    recorder.log.append("take \(pick.url.lastPathComponent)")
                    try? await Task.sleep(for: .milliseconds(30))
                    recorder.taken += 1
                    requests.end(pick)
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        defer { sheet.cancel() }
        let queue = DebugRouteQueue { route in
            let name = Self.name(route)
            recorder.log.append("start \(name)")
            switch route {
            case let .addApp(path, visibility):
                let pick = DebugAddAppRequests.Pick(url: URL(fileURLWithPath: path), visibility: visibility)
                let finished = await requests.submit(pick, timeout: testTimeLimit)
                #expect(finished)
            case .openIceBar:
                try? await Task.sleep(for: .milliseconds(60))
            default:
                break
            }
            recorder.log.append("end \(name)")
        }

        queue.enqueue(.addApp(path: "/Applications/A.app", visibility: .hide))
        queue.enqueue(.addApp(path: "/Applications/B.app", visibility: .invisible))
        queue.enqueue(.openIceBar)
        queue.enqueue(.reveal("Clock"))

        let ended = await DebugLaunchRoute.wait(timeout: testTimeLimit) { !queue.isRunning }
        #expect(ended)
        #expect(recorder.log == [
            "start add A.app", "take A.app", "end add A.app",
            "start add B.app", "take B.app", "end add B.app",
            "start bar", "end bar",
            "start reveal Clock", "end reveal Clock",
        ])
    }

    /// A pick the sheet never takes is dropped, so it can't fire later in place of a newer one.
    @MainActor
    @Test func aPickNobodyTakesIsDropped() async {
        let requests = DebugAddAppRequests()
        let pick = DebugAddAppRequests.Pick(url: URL(fileURLWithPath: "/Applications/A.app"), visibility: .hide)
        let finished = await requests.submit(pick, timeout: .milliseconds(100))
        #expect(!finished)
        #expect(requests.pick == nil)
        #expect(requests.opensAddApp)
    }

    /// A taken pick whose app takes longer to resolve than the take deadline holds the queue
    /// until its Add request ends, so it can't commit after the next route started.
    @MainActor
    @Test func aTakenPickHoldsTheQueueUntilItsAddEnds() async {
        let requests = DebugAddAppRequests()
        let recorder = Recorder()
        let pick = DebugAddAppRequests.Pick(url: URL(fileURLWithPath: "/Applications/Slow.app"), visibility: .hide)
        let sheet = Task { @MainActor in
            // Takes the pick at once; resolving it then outlasts the 100 ms take deadline.
            let taken = await DebugLaunchRoute.wait(timeout: testTimeLimit) { requests.pick != nil }
            #expect(taken)
            requests.pick = nil
            try? await Task.sleep(for: .milliseconds(400))
            recorder.log.append("add ended")
            requests.end(pick)
        }
        defer { sheet.cancel() }
        let wasTaken = await requests.submit(pick, timeout: .milliseconds(100))
        recorder.log.append("submit returned")
        #expect(wasTaken)
        #expect(recorder.log == ["add ended", "submit returned"])
    }

    /// Two picks of the same app are different picks, so ending one doesn't end the other.
    @MainActor
    @Test func picksOfTheSameAppAreDistinct() {
        let url = URL(fileURLWithPath: "/Applications/A.app")
        #expect(DebugAddAppRequests.Pick(url: url, visibility: .hide) != DebugAddAppRequests.Pick(url: url, visibility: .hide))
    }

    @MainActor
    private final class Recorder {
        var log = [String]()
        var taken = 0
    }

    private static func name(_ route: DebugLaunchRoute) -> String {
        switch route {
        case let .addApp(path, _): "add \(URL(fileURLWithPath: path).lastPathComponent)"
        case .openIceBar: "bar"
        case let .reveal(query): "reveal \(query)"
        case .openMenuBarItems: "menu bar items"
        case .openAddApp: "add app"
        }
    }
}
#endif
