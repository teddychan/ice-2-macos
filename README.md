<div align="center">
    <img src="Ice/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="160" height="160" alt="Ice 2 app icon">
    <h1>Ice 2</h1>
    <p><strong>Menu bar management for macOS</strong></p>
</div>

Ice 2 hides the menu bar items you don't need. Hidden items wait in the Ice Bar, a small panel
under the Ice icon. Click an item there to open its menu.

[![Download](https://img.shields.io/badge/download-latest-brightgreen?style=flat-square)](https://github.com/teddychan/ice-2-macos/releases/latest)
![Platform](https://img.shields.io/badge/platform-macOS-blue?style=flat-square)
![Requirements](https://img.shields.io/badge/requirements-macOS%2027%2B-fa4e49?style=flat-square)
[![Website](https://img.shields.io/badge/Website-dragonapp.com-015FBA?style=flat-square)](https://www.dragonapp.com/ice-2/)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square)](LICENSE)

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Features](#features)
- [How it works](#how-it-works)
- [Troubleshooting](#troubleshooting)
- [Building from source](#building-from-source)
- [Tests](#tests)
- [Contributing](#contributing)
- [Credits](#credits)
- [License](#license)

## Requirements

- macOS 27.3.1 or later. On macOS 27.0 to 27.3, use
  [Ice 2 3.3.2](https://github.com/teddychan/ice-2-macos/releases/tag/v3.3.2). Ice 2 2.17 remains the
  release for macOS 26, on the [releases page](https://github.com/teddychan/ice-2-macos/releases).
- An Apple Silicon Mac.
- Permission to control other apps, which System Settings calls **System & App Protection Override**.
  Ice 2 uses it to find menu bar items and to open an item's menu from the Ice Bar. Until it is granted, nothing is hidden.
- To hide apps, one folder that you choose once. To change the order of the menu bar, a second
  folder. See [The two folders](#the-two-folders). Ice 2 doesn't need Full Disk Access.

## Install

### Homebrew

```sh
brew install --cask teddychan/tap/ice-2
```

### Manual

Download the `Ice-2-vX.Y.Z.zip` file from the
[latest release](https://github.com/teddychan/ice-2-macos/releases/latest) and move the
unzipped app into your `Applications` folder.

### Uninstall

The easiest way is **Settings ▸ Uninstall**. It turns every icon Ice 2 hid back on before it deletes
anything.

To uninstall another way, open Ice 2 and quit it first, so that it turns your icons back on. This
matters most after a crash. If icons are still missing afterwards, see
[Icons are missing after a crash](#icons-are-missing-after-a-crash).

The order of the menu bar stays as it is. If you want the order from before Ice 2 changed it, click
**Put Back…** in **Settings ▸ Permissions** before you uninstall.

If you installed with Homebrew:

```sh
brew uninstall --cask teddychan/tap/ice-2
```

If you installed manually, delete `Ice 2.app` from your `Applications` folder.

To also remove Ice 2 settings and cached data, once your icons are back:

```sh
rm -rf ~/Library/Application\ Support/com.dragonapp.ice \
       ~/Library/Caches/com.dragonapp.ice \
       ~/Library/HTTPStorages/com.dragonapp.ice \
       ~/Library/Preferences/com.dragonapp.ice.plist \
       ~/Library/Saved\ Application\ State/com.dragonapp.ice.savedState
```

## Features

> [!NOTE]
> Ice 2 is an independent, open-source fork of [Ice](https://github.com/jordanbaird/Ice), the menu bar manager originally created by [Jordan Baird](https://github.com/jordanbaird). It is now actively maintained by [Teddy Chan](https://github.com/teddychan) and carried forward to support modern macOS. Download the latest release [here](https://github.com/teddychan/ice-2-macos/releases/latest).

- Show, Hide or Invisible for each menu bar item. Hidden items wait in the Ice Bar. Invisible ones
  are in neither place. All icons of an app go together.
- Hiding uses the switches macOS has under **System Settings ▸ Menu Bar**, so only the icons you
  choose go away.
- The Ice Bar: click the Ice icon to see the hidden items, and click one to open its menu.
- Your order in the menu bar: drag icons in Settings and the menu bar follows. It never takes the
  mouse.
- Profiles: named sets of Show, Hide and Invisible choices, each with its own order. Switch between
  them in Settings or from the Ice icon's right-click menu.
- Launch at login, Settings in eight languages, and a switch to hide the Ice icon from the
  menu bar.
- Updates through [Sparkle](https://sparkle-project.org).
- Back up and restore every setting to a folder you choose.

## How it works

- **Click** the Ice icon to open the Ice Bar. Click it again, click elsewhere or press Escape
  to close it.
- **Click an item in the Ice Bar** to open its menu. Ice 2 shows the item in the menu bar for as
  long as its menu is open, so the menu opens at the item's own place in the menu bar.
- **Right-click** the Ice icon for About, Check for Updates, Settings and Quit, and to switch
  profiles once you have made one.
- **Settings ▸ General** shows your menu bar as three strips: Shown, Hidden and Invisible. Drag an
  icon to another strip to hide or show it, or within a strip to change its place. Click an icon to
  see its name and its choices.
- **From the keyboard:** Tab goes to a strip and the arrow keys go to an icon. Option-Command-Left and
  Option-Command-Right move it. The right-click menu and VoiceOver can move and hide items too.
- New apps start as Show. You can change that with **Default for new items**.
- Make a profile in **Settings ▸ Profiles**. It starts as a copy of the choices you have now. The
  choices you already had are called Default. Click **Use this** next to a profile to turn it on.
  While a profile other than Default is on, changes in General are saved in that profile.
- Ice 2 changes the order in the menu bar only when you change it in Settings or turn on a profile.
  You can also hold Command and drag an icon in the menu bar itself. Once the order is allowed, that
  changes the profile that is on, and the strips show it within a few seconds. If the menu bar has
  another order for any other reason, General says so and offers **Use Profile’s Order**.
- The clock and Control Center always stay at the right end and can't be hidden.
- Some items can't be hidden, because macOS has no switch for them. They stay in the menu bar, and
  Settings says so.
- An icon you turned off yourself in System Settings stays off until you turn it on.
- Quitting Ice 2 turns the icons it hid back on. The order stays.

### The two folders

macOS protects these folders, so you choose each one yourself in a window. Ice 2 opens the window
only when you click **Allow…** and then **Continue**, and it accepts only the folder it asks for. In each folder it
reads and changes one file.

| File | What Ice 2 changes | Without it |
|---|---|---|
| `group.com.apple.controlcenter.plist` | The on and off switch of each app you hide | Apps can't be hidden. macOS items such as Wi-Fi still can. |
| `com.apple.MenuBar.plist` | The places of your icons | The menu bar keeps its order. Hiding and the order in the Ice Bar still work. |

The first file also lists apps that had a menu bar icon in the past. Ice 2 reads both files on your
Mac and sends nothing anywhere.

Before it first changes the order, Ice 2 saves the order you had. **Put Back…** in
**Settings ▸ Permissions** restores it.

## Troubleshooting

If nothing hides, check that **Settings ▸ Permissions** says Granted. If not, click
**Open System Settings** there, then **+**, choose Ice 2 and **Override System Protections**. The page
is **System Settings ▸ Privacy & Security ▸ System & App Protection Override**. **Choose Apps** isn't
enough, because Ice 2 reads the icon of every app. Settings ▸ General says when hiding is off and why. If it asks for a folder, click **Allow…**, **Continue** and **Allow**.

### Icons are missing after a crash

If Ice 2 crashes, is force quit or the power fails, the icons it hid stay hidden. Open Ice 2 again. It
knows which icons it turned off, and turns them back on when you quit it.

If you no longer have Ice 2, turn the icons on yourself: open **System Settings ▸ Menu Bar** and
switch on each app and item you want to see.

### How do I go back to an older version?

1. Open 3.4.0, also if it crashed before.
2. In **Settings ▸ Profiles**, turn on **Default**. An older version uses the choices of the profile
   that was on.
3. If you want the old order of the menu bar, click **Put Back…** in **Settings ▸ Permissions**.
4. Quit Ice 2 from the Ice icon's right-click menu. Your icons come back.
5. Install the older version.

### Why does Ice 2 require macOS 27.3.1?

Since 3.4.0, Ice 2 hides icons with the switches macOS has for its menu bar. macOS 27.3.1 is the
oldest version this was tried on. On an older macOS 27, Ice 2 3.3.2 stays installed and isn't offered
the update.

macOS 27 draws every menu bar item into one system window, which broke the way earlier
versions found and moved items. Ice 2 3.0 and later are built for the new menu bar. Ice 2 2.17 keeps
working on macOS 26 and is on the
[releases page](https://github.com/teddychan/ice-2-macos/releases).

### Why does Ice 2 need network access?

Only to check for and download updates, using [Sparkle](https://sparkle-project.org).
Ice 2 has no telemetry, analytics, or crash reporting, and it sends nothing about
you, your Mac, or your menu bar anywhere. Automatic update checks are off by default,
so Ice 2 only goes online when you choose **Check for Updates…** or turn on automatic
checks in **Settings ▸ Updates**.

If you'd rather Ice 2 never goes online, block its network access on your Mac with
an outbound firewall or your organization's device management. Everything except
updating keeps working.

### Can I back up, restore, or sync my settings?

Yes. Open **Settings ▸ Backup & Restore** and choose a backup folder. **Back Up Now** saves
every setting: launch at login, the language, whether the Ice icon shows in the menu bar, which
items are shown or hidden, their order, and your profiles. Restore any backup with one click;
Ice 2 relaunches to apply it. A restore doesn't move icons in the menu bar.

To **sync across Macs** or move to a new Mac, point the backup folder at a synced location such
as Dropbox, iCloud Drive, or Google Drive, then restore the backup on the other Mac.
Permission to open the two folders isn't in a backup, so choose them again there.

## Building from source

Ice 2 is a plain Xcode project. No package manager step is required.

1. Clone the repo and open `Ice.xcodeproj` in Xcode 26 or later (the project targets
   the macOS 26 SDK and builds for arm64).
2. Select the **Ice** scheme and run. The product is named `Ice 2.app`.

From the command line:

```sh
xcodebuild -scheme Ice -configuration Debug -destination 'generic/platform=macOS' build
xcodebuild -scheme Ice -destination 'platform=macOS' test
```

The **Ice** scheme's test action runs the `IceTests` unit-test target.

The Debug configuration builds the app as `com.dragonapp.ice.debug`, displayed as
**Ice 2 Debug**, never the release id — so neither a local build nor the test host
(which runs *inside* the app) can read or write the settings of an installed Ice 2.
The product itself is the isolated app; nothing re-ids it afterwards, so only one
bundle ever claims that id.

To try a local build alongside an installed copy of Ice 2, use the debug runner. It
builds the **Ice** scheme, installs the product as `~/Applications/Ice 2 Debug.app`
(replacing the previous copy) and launches it from there. It already has its own
name, permissions, and settings, so it runs alongside the release app. It takes the
build number and commit date as arguments, so the script itself never runs git.
Read both with git first:

```sh
git rev-list --count HEAD
git log -1 --format=%cI
```

then pass the two printed values to the script as its own command, for example:

```sh
bash scripts/run-debug.sh 1468 2026-12-08T16:55:11+08:00
```

The script signs with the shared self-signed "ClipMenu Dev" certificate, pinned by its SHA-1
fingerprint, so Accessibility and Screen Recording granted to Ice 2 Debug survive every rebuild.
The certificate and its private key must be in your login keychain. Without them, or if the
certificate has changed, the script stops before installing anything rather than sign ad hoc
and lose the grants. Grants persist only for the copy this script installs, but every local Debug
build signs with the same certificate, so no ad hoc copy of Ice 2 Debug is left in DerivedData
to claim its privacy switches. A Mac without the certificate can't build Debug: Xcode stops at
code signing. Running the build or tests with `CI=true` in the environment signs ad hoc instead,
as GitHub Actions does. `bash scripts/check-debug-signing.sh` checks both settings and the
signature of the last local Debug build.

Swift sources are linted with [SwiftLint](https://github.com/realm/SwiftLint)
(`.swiftlint.yml`); CI runs `swiftlint lint --strict` on every pull request that
touches Swift files.

## Tests

The unit tests live in `IceTests/` and are written with Swift Testing. They cover the parts
of Ice 2 that need no permissions: which entries count as items, how discovered items and saved
settings combine into the list, which switches to turn and which to hand back, the order, profiles,
the Ice Bar's placement, the upgrade from 2.x, settings persistence, localization coverage, the uninstaller's
configuration and the bundled notices. The tests use made-up files and never touch the menu bar
settings of your Mac. Hiding, the order and opening an item's menu need a live macOS 27 menu bar, so
they are checked by hand with [the screen checklist](docs/testing/gui-smoke.md). CI runs
the suite on every pull request. GitHub Actions sets `CI=true`, which makes the Debug
configuration sign ad hoc, so CI needs no certificate; a local run signs with "ClipMenu Dev"
(see above) and needs no Apple Development certificate.

[![Tests](https://github.com/teddychan/ice-2-macos/actions/workflows/tests.yml/badge.svg)](https://github.com/teddychan/ice-2-macos/actions/workflows/tests.yml)

```bash
xcodebuild test -project Ice.xcodeproj -scheme Ice \
  -destination 'platform=macOS,arch=arm64'
```

| Metric | Value |
|---|---|
| Test cases | 66 passing |
| Measured on | 3.0.0, Xcode 27.2 on macOS 27.2 |

## Contributing

Issues and pull requests are welcome.

- Read the [Code of Conduct](CODE_OF_CONDUCT.md) before taking part.
- Check [FREQUENT_ISSUES.md](FREQUENT_ISSUES.md) first. Several common reports are
  already answered there.
- Keep the build lint-clean; CI runs SwiftLint in strict mode.
- Release mechanics (tagging, signing, notarization, the Sparkle appcast, and the
  Homebrew cask) are documented in [docs/RELEASING.md](docs/RELEASING.md).

## Credits

Ice 2 is a fork of [Ice](https://github.com/jordanbaird/Ice), created by [Jordan Baird](https://github.com/jordanbaird). All credit for the original app goes to him and its contributors. Ice 2 is currently maintained by [Teddy Chan](https://github.com/teddychan).

## License

Ice 2 is available under the [GPL-3.0 license](LICENSE), the same license as the original Ice.
