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

## Before the screen checks

These checks turn real macOS switches and change the real order of the menu bar. Run them only on a
Mac whose owner agreed.

1. Quit every copy of Ice 2. 3.3.2 and older don't know that only one copy may hide icons.
2. Write down which switches are on under System Settings ▸ Menu Bar, and photograph the menu bar.
   Keep both private: they name the apps on that Mac.
3. Save both Debug settings domains, the Debug folder in Application Support and the Debug backups.
4. Have ready: two ordinary menu bar apps, one app that isn't notarized, one with a helper that owns
   its icon, one app in a scratch folder outside `/Applications`, an authorized camera client, Focus
   turned on, a trackpad, and an empty backup folder.

Use [Debug routes](debug-launch-routes.md) as shortcuts. Record the macOS version, the build, and
pass, fail or unverified for each step. A step whose prerequisite is missing is unverified, not passed.

**Afterwards, also after a failure:** open Ice 2 Debug, click Put Back… if the order was changed, and
quit it. Compare System Settings ▸ Menu Bar and the menu bar with step 2, and turn on by hand what is
missing. Then restore the saved settings, folder and backups.

## Folders

1. **No folder yet**. Start with settings from 3.3.2 that hide one app and one macOS item. Settings should
   open on General, once. The macOS item should be hidden, the app should show, and General should ask
   for a folder. Quit and reopen: Settings shouldn't open by itself again.
2. **Refusing**. Click Allow…, then Not Now. Click Allow… again, Continue, then cancel the window.
   Nothing should change. No window should ever open without a click in Ice 2.
3. **Both windows**. Click Allow… and Continue. The first window should open at the folder and
   have the switch folder already chosen. Click Allow. The second should open at once for
   the order folder. Cancel it: the app should now be hidden and the order still locked.
   Click Allow… for the order: only the second folder should be asked for. Allowing it shouldn't move
   any icon.
4. **After a restart**. Quit and reopen Debug, then restart the Mac. Both folders should still work
   without choosing them again, also after a switch was turned in System Settings.
5. **Losing a folder**. Quit Debug, move its two bookmarks out of its Application Support folder and
   reopen it. General and Permissions should say that access is missing and offer Allow…. Choosing the
   folders again should bring back hiding and the order.

## Hiding

1. **Hide and show**. Set each test app and each macOS item in the list to Hide, Invisible and Show.
   Only that icon should go and come back. Hidden items should be in the Ice Bar, Invisible ones in
   neither place. An item that can't be hidden should say so.
2. **Nothing else changes**. With items hidden, check that Focus stays, the icon of the app that isn't
   notarized stays while it is set to Show, and the camera indicator appears when the camera client
   starts. No hidden icon should show while the camera runs.
3. **Notification Center**. With items hidden, open and close it by clicking the clock, then with two
   fingers from the right edge of the trackpad. No hidden icon should show.
4. **Open from the Ice Bar**. Click a hidden item. Its icon should appear, its menu should open once, and
   the icon should go when the menu closes. Repeat with an app that opens a window. Escape and a click
   elsewhere should close the Ice Bar, and a second click on the Ice icon should close it and leave it
   closed.
5. **Turned off by the user**. Turn an app off in System Settings while it is set to Show. Its row should
   say “Turned off in System Settings.” Quit and reopen, then switch profiles: it should stay off. Turn
   On should show it.
6. **Turned on by the user**. Turn a hidden app on in System Settings. Ice 2 should leave it on, and the
   row should say “This icon is showing.” Hide Again should hide it.
7. **Quit**. Quit from the Ice icon's menu. Every icon Ice 2 hid should be back, and the app from step 5
   should be as the user left it. Reopen: the hidden items should hide again. Repeat by logging out.
8. **Sleep and lock**. Sleep and wake the Mac, then lock and unlock it. Hidden icons should stay hidden
   without a flash.
9. **Force quit**. Force quit Debug with items hidden. They should stay hidden. Reopen it, then quit it
   normally: every icon Ice 2 hid should be back.
10. **Damaged record**. Force quit Debug with items hidden, replace the contents of its record with a
    few letters and reopen it. General should offer Turn On and nothing should change before the click.
    Click it, then quit: the icons should be back.
11. **Two copies**. With Debug hiding items, open a second copy of the same build. It should say that
    another copy is running and turn nothing. Quit the first and check the second works.
12. **Accessibility**. Turn it off for Debug. Every hidden icon should come back and General should say
    why. Turn it on: hiding should resume.
13. **Add App**. Add a stopped app with Choose from Applications, set to Hide, and launch it. Move the
    app in the scratch folder: the row should offer Locate and Remove. Check that the app with a helper
    has one row and that its icon follows it. Set new items to Hide and launch an app Ice 2 hasn't seen:
    its icon may show for a moment before it goes.

## Strips and order

1. **Drag**. Drag an icon within Shown, from Shown to Hidden and back, and to Invisible. The icon and
   its name should follow the pointer and a gap should show where it lands. The menu bar should match
   Shown within about two seconds, and the pointer should never move by itself. Drop one outside the
   strips: nothing should change.
2. **Locked**. Without the second folder, Shown should match the menu bar, say “Order locked” and refuse a
   new order. Hidden should still take one.
3. **Fixed icons**. The clock and Control Center shouldn't move. The Ice icon should move within Shown
   and not leave it. With “Show in menu bar” off, the strip should say why the order is locked.
4. **Real move**. Command-drag an icon in the menu bar, then the Ice icon. Within a few seconds the
   strips in General should show the new order, and so should an open profile sheet nothing was
   rearranged in. Repeat with a full menu bar, and once while Ice 2 isn't running. The icons
   shouldn't move again by themselves, and other profiles should keep their order. Quit and reopen an
   app whose icon comes back elsewhere, without a drag: the profile should keep its order, and General
   should say that the menu bar has a different order and offer Use Profile’s Order.
5. **Not checked or not moved**. Fill the menu bar until macOS shows its « button, then move an icon.
   Ice 2 should say it can't check, never that it worked. If an icon has a mark, its line should say
   where it is and offer Try Again.
6. **Put Back**. In Permissions click Put Back…. The menu bar should have the order from the photograph,
   for every icon still there, and the order should be locked again.
7. **After quitting**. Set an order, quit Debug and restart the Mac. The order should stay.
8. **Two displays**. Repeat step 1 with a second display. Nothing that failed should be reported as done.
9. **Keyboard**. Turn on Keyboard navigation in System Settings. Reach each strip with Tab and each icon
   with the arrow keys. Move icons with Option-Command-Left and Option-Command-Right. Nothing should
   move past an end.
10. **VoiceOver**. It should read each icon's name, place and strip, offer the moves and the three
    choices as actions, and say the new place.

## Profiles

Use four items: one that Default and Work both hide, one only Default hides, one only Work hides and
one that both show.

1. **Default alone**. The pane should list only Default. General should have no notice, and the Ice
   icon's right-click menu should have no profiles.
2. **New, Edit and Delete**. Make Work. It should start as a copy, and saving shouldn't turn it on or
   change the menu bar. Edit it, cancel once and save once. Default should have no name field and no
   delete button. Make another profile, turn it on and delete it: Default should turn on.
3. **Switching**. Record the screen while switching in Settings and from the Ice icon's menu. The icon
   that both profiles hide should never appear, not for one frame. With both files allowed, the menu bar
   should take the profile's order. Switch once while an item from the Ice Bar is open.
4. **The General notice**. With Work on, change a choice and the order in General. Both should be saved
   in Work and not in Default.
5. **Quit and crash**. With Work on, quit: every icon should come back. Reopen, force quit and reopen:
   Work should still be on.

## Appearance and languages

1. Set the Settings window to 800 by 560. Check General, the file sheet,
   Permissions, Profiles, the profile sheet and the uninstall sheet, in light and in dark. Repeat with
   Increase Contrast and Reduce Transparency. Everything should be readable and reachable.
2. Check the same places, the Ice icon's menu and What's New in all eight languages. No text should be
   clipped, in the wrong language or shown as a key.
3. Check the version in What's New, and the version and build number in About.

## Backup, updating and uninstalling

Do these last. Restore the saved settings between them.

1. **Backup and restore**. Back up with Work on and items hidden. Change a choice, delete a profile and
   restore. Ice 2 should relaunch once with the backed-up profiles and choices. The restore shouldn't
   move an icon, and quitting should bring every hidden icon back.
2. **Going back**. Use a Debug build of the `v3.3.2` tag, never the release app. In the new build choose
   Default and quit. Open 3.3.2: every choice should be there. Quit it and open the new build again.
3. **Uninstall with the file**. With items hidden, uninstall Debug in Settings. Every icon Ice 2 hid
   should be back before anything is deleted.
4. **Uninstall without the file**. With an app hidden, force quit Debug, move its bookmarks away, reopen
   it and uninstall. It should stop, name the app and delete nothing. Allow… should let it go on. Do it
   again and choose Uninstall Anyway: everything should be deleted and the app should stay off. Turn it
   on in System Settings.

## Coverage

| Check | Run | Why |
| --- | --- | --- |
| Matching, the record, interrupted writes, handing back, unknown contents | Headless | Made-up files cover each step. |
| Order changes, unknown icons, one write per action, no repair | Headless | The order table is a plain value. |
| Profile storage, edits, moves and menu items | Headless | Scratch settings cover them. |
| Backup contents, restore and settings from 3.3.2 | Headless | Temporary files and scratch domains cover them. |
| What's New, translations, Sparkle details, bundle ids and minimum macOS | Headless | Tests and the product script read the build. |
| File windows, refusing, access after a restart, losing a file | Folders 1 to 5 | Only macOS can grant access. |
| Icons go and return, with no effect on Focus, the camera or Notification Center | Hiding 1 to 4 | Only the real menu bar shows it. |
| Changes made in System Settings | Hiding 5 and 6 | macOS writes the same file. |
| Quit, log out, sleep, force quit, damaged record, two copies | Hiding 7 to 11 | The switches outlive the process. |
| Dragging, the real order, Put Back, two displays | Strips and order 1 to 8 | Only macOS can apply an order. |
| Keyboard and VoiceOver | Strips and order 9 and 10 | Needs real focus and speech. |
| Switching without a flash | Profiles 3 | Only a recording shows one frame. |
| Light, dark, contrast and eight languages | Appearance 1 and 2 | Only drawn windows show clipping. |
| Two real builds, a relaunch and an uninstall | Backup 1 to 4 | Needs the installed app. |
