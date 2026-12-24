<div align="center">
    <img src="Ice/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="160" height="160" alt="Ice 2 app icon">
    <h1>Ice 2</h1>
    <p><strong>Menu bar management for macOS</strong></p>
</div>

Ice 2 hides the menu bar items you don't need. Each item is either shown or hidden, and
the hidden ones wait in the Ice Bar, a small panel under the Ice icon. Click an item there to
open its menu.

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

- macOS 27 or later. Ice 2 2.17 remains the release for macOS 26, on the
  [releases page](https://github.com/teddychan/ice-2-macos/releases).
- An Apple Silicon Mac.
- Accessibility permission. Ice 2 uses it to find menu bar items and to open an item's menu
  from the Ice Bar. Until it is granted, nothing is hidden.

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

Quit Ice 2 before uninstalling.

If you installed with Homebrew:

```sh
brew uninstall --cask teddychan/tap/ice-2
```

If you installed manually, delete `Ice 2.app` from your `Applications` folder.

To also remove Ice 2 settings and cached data:

```sh
rm -rf ~/Library/Application\ Support/com.dragonapp.ice \
       ~/Library/Caches/com.dragonapp.ice \
       ~/Library/HTTPStorages/com.dragonapp.ice \
       ~/Library/Preferences/com.dragonapp.ice.plist \
       ~/Library/Saved\ Application\ State/com.dragonapp.ice.savedState
```

## Features

> [!NOTE]
> Ice 2 is an independent, open-source fork of [Ice](https://github.com/jordanbaird/Ice) — the menu bar manager originally created by [Jordan Baird](https://github.com/jordanbaird) — now actively maintained by [Teddy Chan](https://github.com/teddychan) and carried forward to support modern macOS. Download the latest release [here](https://github.com/teddychan/ice-2-macos/releases/latest) and see the roadmap below for upcoming features.

- Show, Hide or Invisible for each menu bar item. On macOS 27 this applies to a whole app: all of
  an app's icons are shown or hidden together.
- The Ice Bar: click the Ice icon to see the hidden items, and click one to open its menu.
- One current order for the Ice Bar and Settings; drag in either to change it, and save it in a
  profile.
- Profiles save a layout—Show, Hide or Invisible for each item, plus their order—and apply it by
  hand. Triggers apply a profile automatically when a location, schedule, battery level, power
  source, Wi-Fi network, or app running/focused condition matches. An optional **Allow
  reordering** switch (off by default) also moves the menu bar icons into the profile's order.
- Spacer items: manage blank spaces in Settings ▸ Spacers, and include them in profiles with
  Show, Hide or Invisible states and their own order.
- Launch at login, Settings in eight languages, and a switch to hide the Ice icon from the
  menu bar.
- Updates through [Sparkle](https://sparkle-project.org).
- Back up and restore every setting to a folder you choose.

## How it works

- **Click** the Ice icon to open the Ice Bar. Click it again, click elsewhere or press Escape
  to close it.
- **Click an item in the Ice Bar** to open its menu. Ice 2 shows the item in the menu bar for as
  long as its menu is open, so the menu opens at the item's own place in the menu bar.
- **Right-click** the Ice icon for About, Check for Updates, Settings and Quit.
- Choose Show, Hide or Invisible for each item in **Settings ▸ General**. New apps start as Show.
- **Settings ▸ Profiles** saves a layout and its item order; **Settings ▸ Triggers** applies a
  profile automatically. With **Allow reordering** on, applying a profile moves the menu bar icons
  into its order with a synthetic Command-drag (the pointer is briefly hidden); with it off,
  profiles don't apply their order. You can still Command-drag icons by hand.
- The clock and Control Center can't be hidden on macOS 27, so they aren't listed. They also stay
  where macOS puts them when a profile reorders the menu bar.
- Quitting Ice 2 shows every item again.

## Troubleshooting

If nothing hides, check that Ice 2 still has Accessibility permission in
**System Settings ▸ Privacy & Security ▸ Accessibility**. Settings ▸ General says when hiding
is off and why.

### Why does Ice 2 3.0 require macOS 27?

macOS 27 draws every menu bar item into one system window, which broke the way earlier
versions found and moved items. Ice 2 3.0 is built for the new menu bar. Ice 2 2.17 keeps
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
items are shown or hidden, their order, and your profiles and triggers. Restore any backup with
one click; Ice 2 relaunches to apply it.

To **sync across Macs** or move to a new Mac, point the backup folder at a synced location such
as Dropbox, iCloud Drive, or Google Drive, then restore the backup on the other Mac.

## Building from source

Ice 2 is a plain Xcode project — no package manager step is required.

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
settings combine into the list, the shared order, profile and trigger matching and application,
the menu bar move plan, the hiding configuration, the Ice Bar's placement, the upgrade from 2.x,
settings persistence, localization coverage, the uninstaller's configuration and the bundled
notices. Hiding, the Ice Bar and opening an item's menu need a
live macOS 27 menu bar and granted Accessibility, so they are checked by hand (see the manual
list in [the 3.0.0 spec](docs/superpowers/specs/2026-11-07-ice-2-v3-design.md#testing)). CI runs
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
| Test cases | 398 passing |
| Measured on | Unreleased, Xcode 27.2 on macOS 27.2 |

## Contributing

Issues and pull requests are welcome.

- Read the [Code of Conduct](CODE_OF_CONDUCT.md) before taking part.
- Check [FREQUENT_ISSUES.md](FREQUENT_ISSUES.md) first — several common reports are
  already answered there.
- Keep the build lint-clean; CI runs SwiftLint in strict mode.
- Release mechanics (tagging, signing, notarization, the Sparkle appcast, and the
  Homebrew cask) are documented in [docs/RELEASING.md](docs/RELEASING.md).

## Credits

Ice 2 is a fork of [Ice](https://github.com/jordanbaird/Ice), created by [Jordan Baird](https://github.com/jordanbaird). All credit for the original app goes to him and its contributors. Ice 2 is currently maintained by [Teddy Chan](https://github.com/teddychan).

## License

Ice 2 is available under the [GPL-3.0 license](LICENSE), the same license as the original Ice.
