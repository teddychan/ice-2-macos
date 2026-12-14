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
   Drag a row and set it to Invisible. Expect it to move and its icon to disappear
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

The v2 Layout, profiles, spacers, Screen Recording checks and standalone prototype are
historical. This version has no global Ice Bar hotkey. Check reopening with step 4.
Ice appears disabled in the running list. Apple apps are omitted.
