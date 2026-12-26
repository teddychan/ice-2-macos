# AGENTS.md

Ice 2 is a macOS menu bar manager, a GPL-3.0 fork of Jordan Baird's Ice, built from `Ice.xcodeproj` on the shared DragonKit package. Version 3 is a rewrite for macOS 27, and since 3.4.0 it needs 27.3.1; the design is `docs/superpowers/specs/2026-11-07-ice-2-v3-design.md`.

## Project rules

### Localization

- Resolve every user-visible string through DragonKit's `L(_:)` (it returns `String`), with `.dragonLocalized()` at each window root. Never use SwiftUI `LocalizedStringKey` for app text: it resolves against the languages read at launch, so a language change would only apply after a relaunch.
- Use semantic keys (`app.general.showOnClick`), never English text as the key, so a copy edit doesn't become a rename across eight files.
- Read shared wording (OK/Cancel, Settings pane titles, Backup/Uninstall/Updates chrome) from the kit with `L("DragonKit.…")`. Never redefine a `DragonKit.*` key in `Ice/Resources/*.lproj`; conformance §R8 forbids it and the kit's table wins the lookup anyway.
- Add every key to all eight `Ice/Resources/<lang>.lproj/Localizable.strings` files with matching format specifiers; `LocalizationCoverageTests` enforces this against the built bundle. The `.lproj` folders reach the app through the file-system synchronized group, so nothing in `project.pbxproj` names them — but a new locale must still be added to `knownRegions` and to `whats_new_path` in `.github/workflows/release.yml`.
- Wrap tests that assert English copy in `withEnglish { }` (in `IceTests/LocalizedTextSupport.swift`), or they fail on a non-English Mac.

### Tests and conformance

- The app's Swift module is `Ice_2` (the product is "Ice 2"), so tests use `@testable import Ice_2`, not `import Ice`.
- `IceTests` is not a synchronized group: after adding a file under `IceTests/`, re-run `ruby scripts/add-icetests-target.rb` (idempotent; needs the `xcodeproj` gem, and the system Ruby needs `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8`).
- After changing a glob in `.dragon-conformance.json`, or adding a file a conformance rule covers, prove the rule is live: inject a fault (for example delete one locale's `.lproj`, or add a `DragonKit.*` key to `en.lproj`), confirm the conformance check fails, then revert. A glob that matches no files makes its rules pass with nothing to check.

### Dependencies and concurrency

- Sparkle is not a direct package reference; it arrives transitively through DragonKit and appears only in `Package.resolved`, so it cannot be pinned from this project. When bumping DragonKit, edit the `minimumVersion` in the package reference whose `repositoryURL` is `https://github.com/teddychan/dragon-kit` (not a bare version-string search), then diff `Package.resolved`; Sparkle moving with it is expected.
- The project builds in Swift 5 language mode with default (minimal) strict concurrency. Before committing `SWIFT_STRICT_CONCURRENCY` or `SWIFT_VERSION = 6.0`, check the build with a command-line override: `xcodebuild build -project Ice.xcodeproj -scheme Ice -destination 'platform=macOS,arch=arm64' SWIFT_STRICT_CONCURRENCY=targeted`.

### macOS 27 menu bar

- Hiding turns off macOS's own switches (System Settings ▸ Menu Bar); the rules are in [issue 286](https://github.com/teddychan/ice-2-macos/issues/286). Apps are the `isAllowed` flags in `trackedApplications` in `group.com.apple.controlcenter.plist`; macOS items have a setting each. Never bring back `MBAssessmentModeAssertion`: it also removes Focus, the camera indicator and icons of apps that aren't notarized, and stops Notification Center from opening.
- The switches outlive the process. Write the record of what Ice 2 turned off to disk before turning a switch, hand back on every ordinary end (quit, the end signal, update, restore, uninstall), and never turn on a switch that isn't in the record unless the user asked for that item.
- `trackedApplications` is one value that macOS writes too, with no lock. Work out the change first, then read, change and write with nothing in between, and never write from an older copy. Contents of an unknown shape mean write nothing.
- cfprefsd can hand Ice 2 back its own refused write, so compare a read after a write with the file's bytes. Spell the preferences path without `.plist`, as macOS does.
- The order is `TrailingItemPreferredPositions` in `com.apple.MenuBar.plist`; a higher number is further left. Change numbers of existing names only, write once per user action, check once, and never repair or retry without a click.
- A Command-drag in the menu bar changes the profile that is on. Only a change from the seen order
  (`OrderMoves`, `GLOSSARY.md`) counts, never a difference from the profile: macOS may have refused a
  move, or a backup may have brought another order. While Ice 2 runs the change must also follow a
  drag (`MenuBarDragWatch`), and an icon that was away, started again or has a new number of icons is
  left out. Taking a move over never writes macOS's file.
- It isn't proven that macOS updates its order table at a Command-drag. After one, the table places no
  folded icon until it has agreed with what is seen (`MenuBarOrder.unconfirmed(_:visible:folded:)`).
- An icon without a certain name in macOS's table (often a build signed for development, which macOS
  lists under its display name) can't be moved. It counts all the same: orders are planned around it by
  the menu bar and never by guessed numbers, and the strips are compared with the menu bar including it.
- What the strips show and what `MenuBarOrder.observe` compares must be the same order
  (`shownOrder(of:)`), or a difference goes unsaid. That includes the Ice icon.
- Taking an order over leaves a hidden icon behind its left neighbour in the list
  (`OrderCheck.following(_:in:moved:)`), because Show puts it there. Hidden icons keep their order among
  themselves, except once per user, at the first takeover: then macOS's numbers place them.
- macOS seems to renumber only the icons in sight at a Command-drag. A hidden icon keeps its old number,
  so quitting can bring it back a few places off. Ice 2 doesn't correct that: it would be a write without a click.
- So a hidden icon's old number says nothing about its new neighbours. Show gives all icons of that app new
  numbers unless each lies between its neighbours' (`MenuBarOrder.outOfPlace`), and moves no other icon.
- An icon can belong to a helper that shares another app's switch, such as Orca Menu Bar. Its row has the
  app's id, but the number to write is the helper's (`names(ofRow:in:)`): the app can have an old entry too.
  A profile can have a place for both. Only `ItemGroups.rows(in:)` says which one counts.
- An icon that was hidden when Ice 2 last looked has a guessed place in `seenMenuBarOrder`. Where it stands
  after a relaunch is no move (`unseenInMenuBarOrder`), or a restored backup would lose its order.
- An icon behind the overflow button has a known place only when macOS's numbers tell it for certain
  (`MenuBarOrder.places(of:leftOf:)`). Otherwise leave it where the profile has it.
- On macOS 27.3 `AXIsProcessTrusted()` is also true when the user allowed only some apps. Ask
  `DragonPermission.accessibility().isGranted`, which means all apps.
- Only one copy of Ice 2 turns switches at a time. 3.3.2 and older don't know this rule: quit them before testing by hand.
- Tests and tools never open the real files or the real `com.apple.*` settings. Use made-up stores in a temporary folder. Real switches are tested only with the installed Debug app, following `docs/testing/gui-smoke.md`.
- The user picks the folder each protected file is in, not the file: with only the file picked, macOS lets Ice 2 read it but refuses the write (27.3.1).
- MenuBarAgent can stop following both files for every app until it is restarted. `MenuBarSwitches.menuBarIsStuck` finds that; only the user's click on Refresh Menu Bar restarts it.
- Weather, Input Menu and Spotlight ignore their settings when another process writes them (27.3.1), so they count as `cannotHide`.
- A full bar has an `AXButton` `menu-bar-overflow-indicator`; the icons behind it are stacked at its right edge, so their places can't be seen.
- Never ask for Full Disk Access, and open a file window only from a click in Ice 2.
- A status item's window frame reads as zero on macOS 27, so anything positioned relative to the Ice icon uses the click location (`IceBarPlacement`).
- `AXPress` on an item in MenuBarAgent's tree opens that app's real menu, but the call blocks until the menu closes and then returns `kAXErrorCannotComplete`; set a short messaging timeout on the element first.

### Releases and platform

- Adopting a new DragonKit version gets a minor version bump, even when nothing user-visible changes. Record it under `### Internal` in `CHANGELOG.md`, never as `### Fixed`, and don't invent user-visible benefits.
- Don't add an iCloud ubiquity container, CloudKit or `NSUbiquitousKeyValueStore`. Ice 2 ships Developer ID only and cannot be sandboxed (it drives the menu bar through Accessibility), so those containers are unavailable to real users. Cross-Mac settings sync works by pointing the Backup & Restore folder at a synced folder such as iCloud Drive.
- The support link in `Ice/Settings/AboutConfig.swift` names the pre-rename repo `teddychan/ice-2` on purpose. DragonKit CONFORMANCE §R15 requires the support repo to equal the page slug, so leave it until DragonKit accepts the `-macos` suffix. `SUFeedURL` in `App/Info.plist` uses the current repo name.
