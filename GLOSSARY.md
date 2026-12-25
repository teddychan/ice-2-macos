# Ice 2

Ice 2 hides menu bar items on macOS. These are the words it uses for hiding, the order and
saved sets of choices.

## Language

**Profile**:
A named set of Show, Hide and Invisible choices, with an order for the items. Exactly one profile is
on at a time.
_Avoid_: Layout, preset

**Default**:
The profile everyone has from the start, holding the choices they made before any other profile
existed. It can be edited, but not renamed or deleted. People see it as Default, in their own
language. The code and stored data call it `normal`.
_Avoid_: Normal in any text people see

**Book**:
The saved record of every profile, Default included, together with the apps added in Settings and
which profile is on. It is the source the live set is copied from.
_Avoid_: Profile list, profile database

**Live set**:
A copy of the choices and order of the profile that is on. Hiding, the Ice Bar and older versions of
Ice 2 read this copy.
_Avoid_: Current settings, active set

**Switch**:
The on and off setting macOS has for one app or one macOS item under System Settings ▸ Menu Bar. Ice 2
hides an icon by turning its switch off.
_Avoid_: Restriction, assertion

**Record**:
Ice 2's own file with every switch it turned off and the value each one had. It is written before a
switch is turned, so it survives a crash. It isn't in backups.
_Avoid_: Log, history

**Hand back**:
To put a switch in the record back to the value it had, and then drop it from the record. Switches the
user turned off aren't in the record, so they are never handed back.
_Avoid_: Reset, show all

**Switch file** and **order file**:
The two macOS files the user chooses once: `group.com.apple.controlcenter.plist` for hiding apps and
`com.apple.MenuBar.plist` for the order. The user picks the folder each file is in, because
macOS refuses writes when only the file was picked. Text people see says "folder".
_Avoid_: Database, permission file

**Strip**:
One of the three rows of icons in Settings: Shown, Hidden and Invisible.
_Avoid_: Section, always-hidden section

**Real order**:
The order the menu bar has now, as macOS shows it. It can differ from the order in the profile that is
on, for example when macOS didn't move an icon.
_Avoid_: Current order

**Seen order**:
The real order as Ice 2 last saw it, or left it after writing. Only a change from it is a real move.
_Avoid_: Baseline, last order

**Real move**:
An icon the user moved in the menu bar itself, with a Command-drag. The profile that is on takes it over.
An icon that macOS put elsewhere is no real move.
_Avoid_: Moved elsewhere, external change
