# Frequent Issues <!-- omit in toc -->

- [Icons are missing after a crash or a force quit](#icons-are-missing-after-a-crash-or-a-force-quit)
- [Icons are missing and Ice 2 is no longer installed](#icons-are-missing-and-ice-2-is-no-longer-installed)
- [Apps aren't hidden](#apps-arent-hidden)
- [One icon stays in the menu bar](#one-icon-stays-in-the-menu-bar)
- ["The menu bar isn't following"](#the-menu-bar-isnt-following)
- [An icon says "Turned off in System Settings."](#an-icon-says-turned-off-in-system-settings)
- [Ice 2 no longer knows whether it turned items off](#ice-2-no-longer-knows-whether-it-turned-items-off)
- [The menu bar doesn't follow my order](#the-menu-bar-doesnt-follow-my-order)
- [I want the old order back](#i-want-the-old-order-back)
- [Going back to an older version](#going-back-to-an-older-version)

## Icons are missing after a crash or a force quit

Ice 2 hides an icon by turning off its switch under **System Settings ▸ Menu Bar**. It turns the switch
back on when you quit. After a crash, a force quit or a power failure it can't, so the icon stays
hidden.

Open Ice 2 again. It still knows which icons it turned off. Your choices apply as before, and the
icons come back when you quit it or set them to Show.

## Icons are missing and Ice 2 is no longer installed

1. Open **System Settings ▸ Menu Bar**.
2. Switch on each app and item you want to see.

This can happen if Ice 2 crashed and was then removed without being opened again, for example with
`brew uninstall --zap`. Installing Ice 2 again doesn't bring these icons back by itself. Next time,
open Ice 2 and quit it before you remove it.

## Apps aren't hidden

Look at the top of **Settings ▸ General**. It says what is missing:

- **Permission to control other apps.** Open **System Settings ▸ Privacy &
  Security ▸ System & App Protection Override**, click **+**, choose Ice 2 and then **Override System
  Protections**. macOS doesn't add Ice 2 to that list by itself. **Choose Apps** isn't enough.
- **A folder.** macOS keeps a switch for each app in one folder. Click **Allow…**, then **Continue**.
  A window opens with that folder already chosen; click **Allow**. Until then app icons stay in the
  menu bar. macOS items such as Wi-Fi can be hidden without it.
- **Another copy of Ice 2.** Only one copy can hide icons at a time. Quit the other one.

Ice 2 doesn't need Full Disk Access.

## One icon stays in the menu bar

Click the icon in **Settings ▸ General** and read the line under it.

- **"macOS has no switch for this app yet, so its icon stays."** Ice 2 keeps your choice and hides the
  icon if macOS adds a switch later.
- **"Ice 2 can't hide this item on this version of macOS."** This applies to Weather, Spotlight and
  the Input Menu. You can turn them off yourself under
  **System Settings ▸ Menu Bar**.
- **"This icon is showing."** The icon didn't go away, or its switch was turned on outside Ice 2.
  Click **Hide Again**.

Focus, Now Playing, AirDrop, Fast User Switching, Timer, the clock and Control Center aren't listed,
because Ice 2 can't hide them.

## "The menu bar isn't following"

macOS's menu bar sometimes stops noticing changes, for every app at once. Click **Refresh Menu Bar** in
**Settings ▸ General**. The icons vanish for a moment and come back. If you quit Ice 2 before that, icons
may stay away although their switches are on. Logging out and in again helps then.

## An icon says "Turned off in System Settings."

You or another app turned it off under **System Settings ▸ Menu Bar**. Ice 2 leaves it off, also when
you change profiles or quit. Click **Turn On** to show it.

## Ice 2 no longer knows whether it turned items off

Ice 2 keeps a note of the switches it turned off. If that note is damaged or lost, **Settings ▸
General** says so and changes nothing. Click **Turn On**. Ice 2 turns those items on, hides them again
as your choices say, and brings them back when you quit.

## The menu bar doesn't follow my order

- **"Order locked":** the order needs a second folder. Click **Allow…** in **Settings ▸ General**.
  Until then your order counts only in the Ice Bar.
- **The Ice icon is off:** turn on **Show in menu bar**.
- **The menu bar is full:** macOS keeps some icons behind its « button. Move a few to Hidden. An icon
  behind the button that macOS has no place on record for keeps its place in Ice 2.
- **An icon has a mark:** macOS didn't move it. Click the icon, then **Try Again**.
- **"The menu bar has a different order than this profile.":** macOS didn't move an icon, a backup
  brought another order, or an app came back in another place. Click **Use Profile’s Order**.
- **An icon moved in the menu bar itself** with a Command-drag changes the profile that is on. Ice 2
  waits until icons have stopped arriving, for example after a login, so it can take a few seconds.

- **An icon comes back a few places off:** this can happen if you Command-drag another icon while this
  one is hidden, and then quit Ice 2. Command-drag the icon to put it back.

The clock and Control Center always stay at the right end.

## I want the old order back

Ice 2 saves the order you had before it first changed it. Click **Put Back…** in **Settings ▸
Permissions**. Do this before you uninstall, because uninstalling deletes that copy and leaves the
menu bar as it is.

## Going back to an older version

1. Open 3.4.0 once, also if it crashed before.
2. Turn on **Default** in **Settings ▸ Profiles**. An older version uses the choices of the profile
   that was on.
3. Quit Ice 2 from the Ice icon's right-click menu. The icons it hid come back.
4. Install the older version. It hides icons in its own way.

An older version can't bring back icons that 3.4.0 left hidden after a crash. If that happened, open
and quit 3.4.0 once, or turn them on under **System Settings ▸ Menu Bar**.
