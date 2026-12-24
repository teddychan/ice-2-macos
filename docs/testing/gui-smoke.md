# Ice 2 v3 release verification

## Headless checks

From the checkout root on macOS, run each command separately. Use a fresh build directory
for each candidate. Xcode runs the Debug test host with normal menu management disabled.
The tests use local fixtures. Resolve package dependencies before working offline.

```sh
xcodebuild test -project Ice.xcodeproj -scheme Ice -destination 'platform=macOS' -derivedDataPath .build/qa -only-testing:IceTests
```

```sh
xcodebuild build -project Ice.xcodeproj -scheme Ice -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/qa CODE_SIGNING_ALLOWED=NO
```

```sh
bash scripts/check-qa-products.sh
```

The script checks both raw products, including all five Debug keys and zero `IceDebug`
strings in Release. Separately verify the signed, installed Debug candidate's identity,
build number and commit date against the checkout, its Debug channel and absence of
`SUFeedURL`. The install script stamps these after Xcode builds the host.

## GUI smoke · 6 steps · 10 minutes

Prepare an isolated macOS 27 session with a single Debug instance, existing Accessibility
access, two disposable apps for Add App, a separate helper-owned status item and a
status app in a scratch folder outside `/Applications`. Have a known unsupported item,
two input sources and an authorized camera client ready. Keep release Ice and other
assertion clients out of this session. Snapshot both Debug domains and their backups. Use an empty temporary
backup folder. Record skipped prerequisites as unverified. Keep evidence private.

Use [Debug routes](debug-launch-routes.md) as shortcuts. For a running process use the
matching defaults key. Record the build, pass or fail and observations per step.

1. **Settings and readiness · 1.5 min**. Use `-IceDebugOpenMenuBarItems`. Check the live
   Debug identity, log stream and Permissions pane. Open What's New for the new version
   and About. Take one screenshot of each. Check both for clipping, missing translation
   keys and the correct version. Check the build number in About against the candidate.
   Reopen Settings, select General and click Add App. One sheet should attach to
   the form with Hide selected.
   `-IceDebugOpenAddApp` helps repeat the check after the real click.
2. **Picker and focus · 2 min**. Choose a stopped test app through Choose from
   Applications. Expect “Not running. Applies when it opens.” Launch it and watch for
   a hidden icon from frame one. Quit and move the fixture. Expect “App not found.”
   with Locate and Remove. Locate it, focus the added row and press Delete. Only that
   row should disappear. Re-add it by path with `-IceDebugAddApp <path> hide` and
   launch it again. Add a second app from the running applications list. Keep both
   running for step 6.
3. **Live changes · 2 min**. Once Ice is hiding an item, set new items to Show.
   Launch the app whose helper owns its status item and the app from the scratch
   folder outside `/Applications`. In `-IceDebugOpenMenuBarItems`, verify both appear.
   Switch each from Show to Hide and back. Each icon should follow its setting while
   its row stays in the list. This is the only proof for [issue 195](https://github.com/teddychan/ice-2-macos/issues/195)
   because unit tests cannot see which process macOS assigns each real item to.
   Drag a row onto another: the row under the pointer should be tinted, and the dragged row should
   take its place. Set that row to Invisible. Expect its icon to disappear
   from both bars. Watch for at most one brief flash of hidden icons per launch.
   Switch input sources and check the badge updates. Keep both apps running.
4. **Ice Bar · 1 min**. Use `-IceDebugOpenIceBar`, click the desktop and reopen via
   the icon or route. Expect one panel below the menu bar, an Ice Bar accessibility
   title and named buttons. A known unsupported hidden app should have an explanatory
   caption and hint and fail to reveal. Escape dismisses the reopened panel.
5. **Reveal and pause · 2 min**. Use `-IceDebugReveal <name>` on a hidden test app.
   Keep its menu, popover or helper window open. Expect the icon until about one
   second after the last closes, or about two seconds if nothing opens. Start camera
   use in the client. Expect the indicator, visible items and pause notice without
   an Ice camera prompt. Click an Ice Bar item once and expect one action. Stop the
   camera and check hiding resumes.
6. **Backup and relaunch · 1.5 min**. In `-IceDebugOpenMenuBarItems` record the order
   and visibility of all four rows. Back up to the empty folder in Backup & Restore,
   change one visibility setting and restore the backup. Let Restore relaunch Debug
   once. Verify the new process and check all four rows together in General. The app
   added by path, the app added from the applications list and both issue 195 items
   should retain their backed-up order and visibility.

Always clean up on failure too. Quit only the owned Debug process, restore both domains
and the original backups, and compare decoded settings and file bytes to the snapshots.

## Profiles on screen

Run these after the six steps for a release that changes Profiles, in the same isolated session and
with the same snapshots and cleanup. They aren't part of the ten minutes. Record pass, fail or
unverified for each step. Use at least four test items: one that Default and Work both hide, one
only Default hides, one only Work hides and one that both show.

1. **Default alone**. Start from settings that never had a profile. Settings ▸ Profiles should list
   only Default, with “Your usual choices”, “On now” and Edit…, and New Profile… below it. The text
   under the list should say what a profile is. General should have no notice, and the Ice icon's
   right-click menu should have no profile items. Hiding, the Ice Bar, the order and Add App should
   work as in 3.3.2.
2. **New, Edit and Delete**. Click New Profile…. The sheet should start as a copy of the choices
   that are on now. Name it Work, change two choices and the order, then save. Work should be
   listed with a “Use this” button but not turned on, and the menu bar shouldn't change. Edit Work,
   cancel once and save once. Edit Default: the sheet should have no name field and no delete
   button. Make a second profile, turn it on and delete it. The delete sheet should say that Ice 2
   will switch to Default. Default and Work should still be listed, with their choices as they were.
3. **Appearance**. Set the Settings window to 800 by 560. Check the pane with Default alone, the
   pane with enough profiles to scroll and one with a 50-character name, the profile sheet and the
   delete sheet, in light and in dark. Repeat with Increase Contrast and with Reduce Transparency.
   Text, checkmarks and selected rows should stay readable, and every control should be reachable by
   scrolling.
4. **Languages**. Choose each of the eight languages in General. Look at the pane with Default alone
   and with more profiles, both sheets, the General notice and the Ice icon's menu. No text should
   be clipped, in the wrong language or shown as a key.
5. **Switching**. While items are hidden, switch between Default and Work with “Use this” in
   Settings, then from the Ice icon's right-click menu. Record the screen. An icon that both
   profiles hide should never appear, not even for one frame. The other icons should follow the
   profile that is on. Its row should say “On now”, the menu should check it, and an open Ice Bar
   should close. Quit and reopen Ice 2 Debug: the same profile should be on. macOS can drop the
   Debug icon while something is hidden (see [Debug routes](debug-launch-routes.md)). If it does,
   record the menu switch as unverified.
6. **The General notice**. Turn Work on. General should name Work above the item rows. Change one
   choice and drag one row there, then drag one item in the Ice Bar. Open Work's sheet: all three
   changes should be in it. Open Default's sheet: none should be. Turn Default on: the notice should
   go away.
7. **Moving rows**. In General and in the profile sheet, drag a row up and another down. The row
   under the pointer should be tinted, and the dragged row should take the place of the row it is
   dropped on. Then move a row with Move Up and Move Down in its right-click menu. Turn on Keyboard
   navigation in System Settings ▸ Keyboard, move the focus to a row with Tab and press
   Option-Command-Up and Option-Command-Down. The first row shouldn't move up, and the last
   shouldn't move down. Turn on VoiceOver and use Move Up and Move Down on a row. VoiceOver should
   say the new position. Put Keyboard navigation back as it was.
8. **Camera**. Turn Work on and start the camera client during the switch. Every item should
   show, with the camera indicator and the pause notice in General. Stop the camera. Hiding should
   resume with Work's choices.
9. **Taking turns with 3.3.2**. Use a Debug build of the `v3.3.2` tag, never the release app, and
   run one build at a time on the same Debug settings. With Work on, quit the new build and open
   3.3.2. It should use Work's choices. Change one choice there and quit. In the new build Work
   should have that change, and Default and the other profiles should be as they were. Repeat with
   Default on.
10. **Backup, restore and relaunch**. Step 2 deleted the second profile, so make another. With Work
    on, back up to the empty folder. Change a choice in Work, delete the second profile and turn
    Default on. Restore the backup and let it relaunch Debug once. Work should be on again, and
    every profile should have its backed-up name, choices and order. Then restore a backup made by
    the 3.3.2 Debug build. The pane should list only Default, and General should show the choices
    from that backup.

## Coverage

| Check | Run | Why |
| --- | --- | --- |
| Hold menus, popovers and helper windows indefinitely, grace after last close, idle timeout | Headless | RevealHold uses synthetic windows and time. |
| Press once when paused or showing all, cancel at sleep or quit | Headless | Controller tests inject presses and count them. |
| Camera active, unknown or unplugged, overlapping pauses, fail open, wake and retry | Headless | Fake devices and assertion callbacks control each transition. |
| New launch, baseline, cooldown, no repeated checks | Headless | Synthetic process histories cover restarts and delayed discovery. |
| Show, Hide, Invisible, new-item default, ordering, login, language and persistence | Headless | Settings and migration tests use scratch suites. |
| Add App order, duplicates, disabled Ice, filtered Apple, default Hide and picker refusals | Headless | Candidate fixtures and sheet decisions need no picker. |
| Stopped, missing, relocated or removed apps, helper ownership and stale picks | Headless | Temporary bundles and model calls exercise disk and visibility changes. |
| Unsupported reveal caption decision, input source icons and placement | Headless | Owner, source and geometry fixtures supply the inputs. |
| Delete, Escape, next toggle after outside click, Debug arguments and queue | Headless | Direct handlers and synthetic click sequences avoid global events. |
| Backup contents, unchanged detection, restore, suite isolation and retention | Headless | DragonBackup reads temporary files and scratch domains. |
| What's New version, date, categories and localization, Sparkle metadata and archive URL | Headless | The test host, changelog and local XML supply the data. |
| Bundle IDs, versions, minimum OS, plist keys and Debug route isolation | Headless | IceTests and the product script read build artifacts. |
| Installed identity, signing, provenance, Debug channel and absent feed | Headless | Inspect the stamped bundle before interactive use. |
| Live readiness, permission state, Settings focus and sheet presentation | GUI 1 | Requires the installed process and real windows. |
| What's New and About screenshots, version and build | GUI 1 | Only rendered panes show clipping and visible missing keys. |
| Native picker, first visible frame, missing row controls and Delete focus | GUI 2 | Requires Finder, keyboard focus and a launching app. |
| New icon, flashes, dragging, input source rendering and Invisible | GUI 3 | Only the actual menu bar shows transient frames. |
| Issue 195, helper-owned and scratch-folder apps stay listed through Show and Hide | GUI 3 | Only a live launch during hiding proves how macOS assigns item ownership. |
| Panel position, VoiceOver labels, outside click, reopening and unsupported reveal | GUI 4 | Requires live focus and MenuBarAgent. |
| Real reveal, last close, camera indicator, prompts and paused click | GUI 5 | Requires another app's windows and system privacy UI. |
| Restore all four rows in one relaunch | GUI 6 | The replacement process must reconnect saved settings to live items. |
| Profile storage, edits, moves, delete text and menu items | Headless | Plain values and scratch suites cover them. |
| Profiles pane, sheets, notice and menu in both appearances and eight languages | Profiles 1 to 4 and 6 | Only rendered windows show clipping and contrast. |
| Switching with no flash, and a camera starting during a switch | Profiles 5 and 8 | Only the actual menu bar shows transient frames. |
| Row moves from the keyboard and with VoiceOver | Profiles 7 | Requires real focus and speech. |
| 3.3.2 and the new build on the same settings, and a real restore | Profiles 9 and 10 | Requires two real builds and a relaunch. |

The v2 Layout, v2 profiles, spacers, Screen Recording checks and standalone prototype are
historical. This version has no global Ice Bar hotkey. Check reopening with step 4.
Ice appears disabled in the running list. Apple apps are omitted.
