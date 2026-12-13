# Debug launch routes (Ice 2 Debug only)

Screen tools can't click the Ice icon or drive an Open panel, so Ice 2 Debug takes routes that
run the same code as those clicks. They are compiled only in Debug (`#if DEBUG`, in
`Ice/Main/DebugLaunchRoute.swift` and the end of `Ice/Main/AppDelegate.swift`); a Release build
has none of them.

| Launch argument | Defaults key | What it does |
| --- | --- | --- |
| `-IceDebugOpenIceBar` | `IceDebugOpenIceBar -bool YES` | Opens the Ice Bar, as a click on the Ice icon does, once the menu bar has been read |
| `-IceDebugReveal <name>` | `IceDebugReveal "<name>"` | Opens the hidden item with that display name or bundle id (any case), as a click on it in the Ice Bar does, with its reveal hold |
| `-IceDebugOpenMenuBarItems` | `IceDebugOpenMenuBarItems -bool YES` | Opens Settings on General, where Menu Bar Items is |
| `-IceDebugOpenAddApp` | `IceDebugOpenAddApp -bool YES` | Opens Settings on General and the Add App sheet |
| `-IceDebugAddApp <path> [hide\|invisible]` | `IceDebugAddApp "<path>"` or `IceDebugAddApp -array "<path>" invisible` | Opens the Add App sheet and adds the app as if it were picked with Choose from Applications: the same resolving, helper lookup, refusals (Apple apps, Ice) and commit. Hide unless `invisible` is given |

Launch the built Debug app with arguments. Several can be combined, and routes from defaults
keys join them: they run one at a time, in order, each to its end (the Ice Bar open, the reveal
pressed, the picked app added or refused) before the next starts.

```sh
open -a "$HOME/Applications/Ice 2 Debug.app" --args -IceDebugOpenIceBar
open -a "$HOME/Applications/Ice 2 Debug.app" --args -IceDebugReveal "Clock"
open -a "$HOME/Applications/Ice 2 Debug.app" --args -IceDebugAddApp "/Applications/Some App.app" invisible
```

`open -a` passes the arguments only when it launches the app; when Ice 2 Debug is already
running, quit it first or use a defaults key. A defaults key is read at launch and whenever it
changes while Ice runs, then removed, so writing it again runs the route again:

```sh
defaults write com.dragonapp.ice.debug IceDebugOpenIceBar -bool YES
defaults write com.dragonapp.ice.debug IceDebugReveal "com.example.App"
```

Ice 2 Debug's own icon may be missing: macOS 27 drops a dev-signed build's status item while
anything is hidden. The Ice Bar route doesn't need it. When macOS reports no on-screen frame for
the icon, the bar opens just under the menu bar at the right end of the screen the pointer is
on (8 pt from the edge). A reveal doesn't use the bar or the icon.

A reveal waits up to 10 seconds for the item to be in the Ice Bar. When none matches, the log
says so and lists what the Ice Bar has:

```sh
log show --last 5m --predicate 'subsystem == "com.dragonapp.ice.debug" AND category == "DebugLaunchRoute"'
```

To confirm a Release build has none of this, build the Release configuration and look for the
argument strings in its executable; they are only in the Debug one:

```sh
strings "<Release build>/Ice 2.app/Contents/MacOS/Ice 2" | grep -c IceDebug        # 0
strings "<Debug build>/Ice 2 Debug.app/Contents/MacOS/Ice 2 Debug" | grep IceDebug  # the keys
```
