//
//  MinimumSystemVersionTests.swift
//  IceTests
//

import Foundation
import Testing
@testable import Ice_2

/// 3.4.0 and later must only be offered to macOS 27.3.1 and later, the oldest version its hiding was
/// tried on. The shipped app's `LSMinimumSystemVersion` comes
/// from `ICE_MINIMUM_SYSTEM_VERSION`, and Sparkle copies it into the appcast. Debug says 26.0 only
/// so these tests can host on CI's macOS 26 runners, so the Release value is checked in the
/// project file itself rather than in the (Debug) test host.
struct MinimumSystemVersionTests {
    private func projectFile() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: "Ice.xcodeproj/project.pbxproj"), encoding: .utf8)
    }

    @Test func theReleaseRequiresTheOldestTriedMacOS() throws {
        let project = try projectFile()
        let release = project.components(separatedBy: "/* Release */ = {").dropFirst()
            .filter { $0.contains("PRODUCT_BUNDLE_IDENTIFIER = com.dragonapp.ice;") }
        #expect(release.count == 1, "exactly one Release configuration builds the shipped app")
        #expect(release.first?.contains("ICE_MINIMUM_SYSTEM_VERSION = 27.3.1;") == true)
        #expect(release.first?.contains("PRODUCT_NAME = \"Ice 2\";") == true)
    }

    @Test func theInfoPlistTakesTheMinimumFromTheBuildSetting() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let plist = try String(contentsOf: root.appending(path: "App/Info.plist"), encoding: .utf8)
        #expect(plist.contains("<string>$(ICE_MINIMUM_SYSTEM_VERSION)</string>"))
    }
}

struct ReleaseMetadataTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private let feed = "https://raw.githubusercontent.com/teddychan/ice-2-macos/main/docs/ice-2/appcast.xml"

    private func changelog() throws -> String {
        try String(contentsOf: root.appending(path: "CHANGELOG.md"), encoding: .utf8)
    }

    @Test func theUnitTestHostHasTheDebugNameAndNumericVersions() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["CFBundleExecutable"] as? String == "Ice 2 Debug")
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil)
        let build = try #require(info["CFBundleVersion"] as? String)
        #expect((Int(build) ?? 0) > 0)
        #expect(info["LSUIElement"] as? Bool == true)
        #expect(info["NSCameraUsageDescription"] == nil)
    }

    @Test func theShippingPlistUsesTheProjectFeedAndAnEd25519Key() throws {
        let data = try Data(contentsOf: root.appending(path: "App/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let info = try #require(plist as? [String: Any])
        #expect(info["SUFeedURL"] as? String == feed)
        #expect(info["SUEnableAutomaticChecks"] as? Bool == false)
        let key = try #require(info["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: key)?.count == 32)
    }

    @Test @MainActor func whatsNewMatchesTheLatestDatedChangelogEntry() throws {
        let releases = try changelog().components(separatedBy: "\n## ").dropFirst()
        let latest = try #require(releases.first { !$0.hasPrefix("Unreleased") })
        let notes = WhatsNewConfig.content
        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        #expect(latest.hasPrefix("\(version) - \(notes.date)\n"))
        #expect(notes.displayVersion == "v\(version)")
        #expect(!notes.summary.isEmpty && !notes.summary.hasPrefix("app.whatsNew."))
        #expect(!notes.sections.isEmpty)
        let lines = latest.components(separatedBy: "\n")
        for section in notes.sections {
            let heading = "### " + section.kind.rawValue.capitalized
            // DragonKit-only releases use Internal in the changelog and Changed in the app.
            let internalChange = section.kind == .changed && lines.contains("### Internal")
            #expect(lines.contains(heading) || internalChange)
            #expect(!section.entries.isEmpty)
            for entry in section.entries {
                #expect(!entry.isEmpty && !entry.hasPrefix("app.whatsNew."))
            }
        }
    }

    // The appcast lands in a separate PR after the release.
    private func allowedFeedVersions(in log: String) -> [String] {
        let heading = #/## ([0-9]+\.[0-9]+\.[0-9]+) - [0-9]{4}-[0-9]{2}-[0-9]{2}/#
        let versions = log.split(separator: "\n").lazy.compactMap { line in
            line.wholeMatch(of: heading).map { String($0.1) }
        }
        return Array(versions.prefix(2))
    }

    @Test func theFeedCanLagByOnlyOneDatedRelease() {
        let log = """
        ## Unreleased
        ## 3.1.2 - 2026-12-05
        ### Fixed
        ## 3.1.1 - 2026-12-05
        ## 3.1.0 - 2026-11-08
        """
        #expect(allowedFeedVersions(in: log) == ["3.1.2", "3.1.1"])
    }

    @Test func thePublishedSparkleItemNamesAReleasedVersionAndSignedArchive() throws {
        let data = try Data(contentsOf: root.appending(path: "docs/ice-2/appcast.xml"))
        let xml = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        let item = try #require(try xml.nodes(forXPath: "/rss/channel/item").first as? XMLElement)
        func field(_ name: String) throws -> String {
            let namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
            return try #require(item.elements(forLocalName: name, uri: namespace).first?.stringValue)
        }
        let version = try field("shortVersionString")
        #expect(version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil)
        let allowed = try allowedFeedVersions(in: changelog())
        #expect(allowed.contains(version))
        // The feed still names 3.3.2 or older until the release of 3.4.0 replaces it.
        let isBefore340 = version.compare("3.4.0", options: .numeric) == .orderedAscending
        #expect(try field("minimumSystemVersion") == (isBefore340 ? "27.0" : "27.3.1"))
        let build = try field("version")
        #expect((Int(build) ?? 0) > 0)
        let enclosure = try #require(item.elements(forName: "enclosure").first)
        let base = "https://github.com/teddychan/ice-2-macos/releases/download"
        #expect(enclosure.attribute(forName: "url")?.stringValue == "\(base)/v\(version)/Ice-2-v\(version).zip")
        let signature = try #require(enclosure.attribute(forName: "sparkle:edSignature")?.stringValue)
        #expect(Data(base64Encoded: signature)?.count == 64)
    }
}
