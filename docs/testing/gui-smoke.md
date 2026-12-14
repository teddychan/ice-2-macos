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
access, two disposable status apps, a known unsupported item, two input sources and a
camera client already authorized. Keep release Ice and other assertion clients out of
this session. Snapshot both Debug domains and their backups. Use an empty temporary
backup folder. Record skipped prerequisites as unverified. Keep evidence private.

Use [Debug routes](debug-launch-routes.md) as shortcuts. For a running process use the
matching defaults key. Record the build, pass or fail and observations per step.

1. **Settings and readiness · 1 min**. Use `-IceDebugOpenMenuBarItems`. Check the live
   Debug identity, log stream and Permissions pane. Reopen Settings, select General
   and click Add App. One sheet should attach to the form with Hide selected.
   `-IceDebugOpenAddApp` helps repeat the check after the real click.
2. **Picker and focus · 2 min**. Choose a stopped test app through Choose from
   Applications. Expect “Not running. Applies when it opens.” Launch it and watch for
   a hidden icon from frame one. Quit and move the fixture. Expect “App not found.”
   with Locate and Remove. Locate it, focus the added row and press Delete. Only that
   row should disappear. Use `-IceDebugAddApp <path> hide` to repeat the add.
3. **Live changes · 1 min**. With another item hidden and new items set to Show,
   launch a fresh status app. In `-IceDebugOpenMenuBarItems` drag its row, then set
   Invisible. Expect a sortable icon followed by absence from both bars, with at most
   one brief flash of hidden icons. Switch input sources and check the badge updates.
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
6. **Backup and relaunch · 3 min**. From `-IceDebugOpenMenuBarItems` select Backup &
   Restore. Choose the empty folder, back up twice and expect one file and “Nothing
   to Back Up”. Change language, confirm Restore and verify a new Debug process
   before continuing. Expect the saved language and order with no recurring flashes
   during the remaining checks. Delete the test snapshot and verify row and file
   disappear. Quit while hiding and verify icons return.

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
| Native picker, first visible frame, missing row controls and Delete focus | GUI 2 | Requires Finder, keyboard focus and a launching app. |
| New icon, flashes, dragging, input source rendering and Invisible | GUI 3 | Only the actual menu bar shows transient frames. |
| Panel position, VoiceOver labels, outside click, reopening and unsupported reveal | GUI 4 | Requires live focus and MenuBarAgent. |
| Real reveal, last close, camera indicator, prompts and paused click | GUI 5 | Requires another app's windows and system privacy UI. |
| Backup picker, dialogs, relaunch, persistence, quit and cleanup | GUI 6 | Requires the replacement process and visible restoration. |

The v2 Layout, profiles, spacers, Screen Recording checks and standalone prototype are
historical. This version has no global Ice Bar hotkey. Check reopening with step 4.
Ice appears disabled in the running list. Apple apps are omitted.
