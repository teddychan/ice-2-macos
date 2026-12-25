#!/usr/bin/env bash
#
# run-debug.sh — build Ice, install the Debug product as ~/Applications/Ice 2 Debug.app,
# and (re)launch it from there.
#
# Why: a debug build must not share the installed app's bundle id
# (com.dragonapp.ice), which collides on TCC permissions, the menu-bar manager,
# and the UserDefaults domain. The Debug configuration handles that itself: it
# sets PRODUCT_BUNDLE_IDENTIFIER to com.dragonapp.ice.debug and the display name
# to "Ice 2 Debug", so the built product is already the isolated app and
# `xcodebuild test` gets the same isolation without going through this script.
#
# This script therefore builds, stamps, installs and launches — it deliberately does
# NOT re-id a copy of the product inside DerivedData. An earlier version did, which
# left two bundles claiming com.dragonapp.ice.debug in every DerivedData folder;
# LaunchServices then resolved that id ambiguously and could launch a stale build
# instead of the one just built. The stamped product is installed to
# ~/Applications/Ice 2 Debug.app (the old copy is deleted first, no backup) and
# launched by that exact path, so the running build is always the one just made.
#
# PRODUCT_NAME is "Ice 2 Debug" in the Debug configuration, so the bundle on disk,
# its executable, CFBundleName and CFBundleDisplayName all read "Ice 2 Debug" —
# there is nowhere left for the name "Ice 2" to appear on a debug build.
# PRODUCT_MODULE_NAME is pinned to Ice_2 so the Swift module keeps the name
# IceTests imports; TEST_HOST points at the Debug product by its own name.
#
# What the script stamps afterwards (all of them need the built bundle to exist):
#   CFBundleVersion             the git commit count, never a hardcoded number
#   DragonCommitDate            the commit's own timestamp
#   DragonBuildChannel          "Debug" (the Debug configuration sets it already), which DragonKit renders as "vX.Y.Z Debug (<build>)"
#   SUEnableAutomaticChecks     false, so a debug build never schedules a production check
# and what it deletes:
#   SUFeedURL                   so the production appcast is unreachable from this bundle
#
# CFBundleShortVersionString is asserted to be numeric X.Y.Z and is never modified. It used to
# be suffixed " (Debug)" here; MAC-APP-RELEASE-LIFECYCLE.md forbids that outright, because that
# field is the sole source of truth for the version the public `vX.Y.Z` tag is checked against,
# and a debug build is the same numeric candidate as the next release — "Debug" is a channel
# label, never part of a version number. DragonKit 3.3.0's DragonAbout.buildChannel(_:) reads
# DragonBuildChannel and renders the label beside the version instead.
#
# Usage: bash scripts/run-debug.sh <build-number> <commit-date>
#
#   git rev-list --count HEAD                                  # prints e.g. 1468
#   git log -1 --format=%cI                                    # prints e.g. 2026-12-08T16:55:11+08:00
#   bash scripts/run-debug.sh 1468 2026-12-08T16:55:11+08:00   # then, as its own command
#
# The build number and commit date come in as arguments, so the script itself never runs git.
# A sandboxed caller that refuses git on the same command line as a build and file writes can
# read both values with git in one call, then pass them to this script as literals in the next.
#
# This is the Ice-specific instance of a shared convention: every Dragon macOS
# app builds its debug product as "<App> Debug" (<release-bundle-id>.debug).
# Other repos can copy this and change the vars below. See the "dragon-mac-ops"
# skill for the general recipe + rationale.
#
set -euo pipefail

SCHEME="Ice"
CONFIG="Debug"
DEBUG_ID="com.dragonapp.ice.debug"
DEBUG_NAME="Ice 2 Debug"
# SHA-1 of the shared self-signed "ClipMenu Dev" certificate (public, not a secret). TCC grants
# are bound to it, so change it only knowingly: every Debug grant resets when it changes.
SIGN_CERT_SHA1="975b9679a2f7eb512fe55179aedc160c2008ba8d"

# Run from the repository root. The script doesn't cd there itself: a sandboxed caller has to
# see which checkout xcodebuild builds, and a directory computed at run time hides that.
if [[ ! -d Ice.xcodeproj || ! -f scripts/run-debug.sh ]]; then
  echo "error: run this from the repository root: bash scripts/run-debug.sh …" >&2
  exit 2
fi

# The codesign line below signs with a literal fingerprint (a computed value can't be read by the
# bot guard that vets codesign calls). Fail here if that literal and SIGN_CERT_SHA1 ever differ.
sign_literal=$(awk '
  /^codesign --force --deep --sign / { count++; if (NF == 6) fingerprint = $5 }
  END { if (count == 1) print fingerprint }
' scripts/run-debug.sh)
if [[ ! "$sign_literal" =~ ^[0-9A-Fa-f]{40}$ ]] \
  || [[ "$(echo "$sign_literal" | tr '[:lower:]' '[:upper:]')" != "$(echo "$SIGN_CERT_SHA1" | tr '[:lower:]' '[:upper:]')" ]]; then
  echo "error: the codesign line in scripts/run-debug.sh must sign with the literal SIGN_CERT_SHA1" >&2
  echo "       ($SIGN_CERT_SHA1), found: ${sign_literal:-none}. Update both together." >&2
  exit 2
fi

if [[ $# -ne 2 ]]; then
  echo "usage: bash scripts/run-debug.sh <build-number> <commit-date>" >&2
  echo "       the commit count and the commit's ISO 8601 date; see the Usage note at the top." >&2
  exit 2
fi
build_number="$1"
commit_date="$2"
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
  echo "error: build number must be the git commit count, got '$build_number'." >&2
  exit 2
fi
# The whole of git's %cI form: 2026-12-08T16:55:11+08:00, or Z for UTC.
commit_date_form='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$'
if [[ ! "$commit_date" =~ $commit_date_form ]]; then
  echo "error: commit date must be the commit's ISO 8601 timestamp (git log -1 --format=%cI), got '$commit_date'." >&2
  exit 2
fi

# The install goes under $HOME, so an empty or relative HOME must not turn it into
# /Applications or a path under the checkout, a . or .. component (/Users/..) could climb out
# of it, and a symlinked ~/Applications could point anywhere. The install step also refuses a
# folder that is /Applications under another name.
absolute_path_form='^[/][^/]'
if [[ ! "$HOME" =~ $absolute_path_form ]]; then
  echo "error: HOME must be set to an absolute path." >&2
  exit 2
fi
dot_component_form='(^|[/])[.][.]?([/]|$)'
if [[ "$HOME" =~ $dot_component_form ]]; then
  echo "error: HOME must not hold a . or .. path component." >&2
  exit 2
fi
if [[ -L "$HOME/Applications" ]]; then
  echo "error: refusing to install through a symlinked Applications folder." >&2
  exit 2
fi

echo "==> Building $SCHEME ($CONFIG)…"
xcodebuild -scheme "$SCHEME" -configuration "$CONFIG" \
  -destination 'generic/platform=macOS' \
  build -quiet

build_settings=$(xcodebuild -scheme "$SCHEME" -configuration "$CONFIG" \
  -destination 'generic/platform=macOS' -showBuildSettings)
products_dir=$(echo "$build_settings" | awk -F' = ' '/ BUILT_PRODUCTS_DIR = / && !found {print $2; found = 1}')

app="$products_dir/$DEBUG_NAME.app"

if [[ ! -d "$app" ]]; then
  echo "error: built app not found at: $app" >&2
  exit 1
fi

plist="$app/Contents/Info.plist"

built_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
if [[ "$built_id" != "$DEBUG_ID" ]]; then
  echo "error: built app has bundle id '$built_id', expected '$DEBUG_ID'." >&2
  echo "       The Debug configuration must never build with the release id." >&2
  exit 1
fi

# Build number is the git commit count, never the hardcoded CURRENT_PROJECT_VERSION
# in the project — that value goes stale the moment anyone commits without bumping
# it, and a debug build reporting a stale number is worse than useless when you are
# trying to tell two builds apart. Same rule the release scripts follow.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$plist"

# The commit's own timestamp, which DragonKit renders after the build number. The
# release workflow passes it as the DRAGON_COMMIT_DATE build setting; a plain local
# build defines no such setting, so stamp it here or a debug About pane shows the
# build number with no date beside it.
/usr/libexec/PlistBuddy -c "Set :DragonCommitDate $commit_date" "$plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :DragonCommitDate string $commit_date" "$plist"

# The version field is read, never written. It carries the numeric candidate this debug build
# is testing towards — the very number a later `vX.Y.Z` tag is asserted against — so anything
# appended to it (this script used to append " (Debug)") makes the release gate compare a tag
# against a non-numeric string. Fail loudly instead: a candidate that isn't X.Y.Z means the
# project's MARKETING_VERSION is wrong, and every downstream stamp would inherit that.
short_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
if [[ ! "$short_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: non-numeric candidate version: '$short_version'." >&2
  echo "       CFBundleShortVersionString must stay X.Y.Z — 'Debug' is a build channel," >&2
  echo "       stamped below as DragonBuildChannel, never part of a version number." >&2
  exit 1
fi

# The channel label the version field must not carry. DragonKit 3.3.0's
# DragonAbout.versionString reads this key and renders "v2.14.1 Debug (1346) · …", so About,
# logs and screenshots still say Debug outright while the number stays the release candidate.
/usr/libexec/PlistBuddy -c "Set :DragonBuildChannel Debug" "$plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :DragonBuildChannel string Debug" "$plist"

# Production updating off, two ways. The plist default only sets what Sparkle does when the
# user has expressed no preference — and user defaults win, so someone who once enabled
# scheduled checks in this debug build's own domain would still get them. Deleting SUFeedURL
# is what actually makes the production appcast unreachable: DragonUpdater's lazy SPUUpdater
# fails to start without a feed, so DragonKit's Updates pane (kit-owned UI this app cannot
# make channel-aware) renders inert instead of checking the real feed. The runtime guards in
# UpdatesManager remain the primary defence; this is belt and braces, per the
# `macos-debug-build` skill.
if /usr/libexec/PlistBuddy -c "Print :SUEnableAutomaticChecks" "$plist" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Set :SUEnableAutomaticChecks false" "$plist"
fi
/usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$plist" 2>/dev/null || true

# Editing Info.plist invalidates the code signature, so re-sign, deep: the bundle carries
# Sparkle.framework and the MenuBarItemService XPC, and a broken signature on either makes
# the app fail to launch rather than fail visibly. xcodebuild already signed the build with the
# same certificate (the Debug configuration's ICE_DEBUG_SIGN_IDENTITY_, ad-hoc only when CI=true),
# so this re-sign only repairs the seal after the stamping and drops Xcode's injected debug
# entitlements; scripts/check-debug-signing.sh checks the build Xcode made.
#
# TCC binds a grant to the designated requirement. Ad-hoc, that is the cdhash, so every
# rebuild is a new app and Accessibility / Screen Recording must be granted again. Signed
# with a stable self-signed certificate it is "this identifier + this certificate", which
# survives rebuilds. "ClipMenu Dev" is the one clipmenu-2's scripts already sign with; the
# bundle id still keeps each app's grant separate.
#
# There is no ad-hoc fallback: an ad-hoc install replaces the stable one and silently costs
# every grant on its next launch. It signs by the pinned fingerprint, not the name, so a
# different certificate that happens to be called "ClipMenu Dev" can't sign it either. A
# missing or changed certificate, or a keychain this caller can't read, stops the script
# before anything is installed.
SIGN_IDENTITY="ClipMenu Dev"
sign_sha1_upper=$(echo "$SIGN_CERT_SHA1" | tr '[:lower:]' '[:upper:]')
if ! identities=$(security find-identity -p codesigning 2>&1) \
  || [[ ! "$identities" =~ [[:space:]]$sign_sha1_upper[[:space:]]+\"$SIGN_IDENTITY\" ]]; then
  echo "error: the \"$SIGN_IDENTITY\" certificate with SHA-1 $SIGN_CERT_SHA1 is missing from this" >&2
  echo "       user's keychain, or has changed. Signed any other way, the debug build loses its" >&2
  echo "       Accessibility and Screen Recording grants, so nothing was installed. Import the" >&2
  echo "       shared certificate and its private key into the login keychain (dragon-mac-ops" >&2
  echo "       skill). If the certificate was replaced on purpose, update SIGN_CERT_SHA1 at the" >&2
  echo "       top of this script knowingly: every Debug grant resets when it changes." >&2
  exit 1
fi
echo "==> Re-signing after stamping Debug channel, v$short_version ($build_number), as: $SIGN_IDENTITY ($SIGN_CERT_SHA1)"
codesign --force --deep --sign 975B9679A2F7EB512FE55179AEDC160C2008BA8D "$app"

# Check the signature is exactly the stable one before it replaces the installed copy.
expected_requirement="designated => identifier \"$DEBUG_ID\" and certificate leaf = H\"$SIGN_CERT_SHA1\""
requirement=$(codesign -d -r - "$app" 2>/dev/null)
if [[ "$requirement" != "$expected_requirement" ]]; then
  echo "error: signed app has an unexpected designated requirement:" >&2
  echo "       got:      $requirement" >&2
  echo "       expected: $expected_requirement" >&2
  exit 1
fi

# Every running copy, wherever it was started from (an older install, a DerivedData folder),
# found by its exact process name "Ice 2 Debug", so the installed release "Ice 2" is never
# touched. The guard keeps the pkill and rm -rf below from ever naming a non-Debug bundle.
if [[ "$DEBUG_NAME" != "Ice 2 Debug" ]]; then
  echo "error: refusing to stop or replace a non-Debug name: $DEBUG_NAME" >&2
  exit 1
fi
if [[ "$DEBUG_ID" != "com.dragonapp.ice.debug" ]]; then
  echo "error: refusing to stop or replace a non-Debug bundle id: $DEBUG_ID" >&2
  exit 1
fi
echo "==> Quitting any running ${DEBUG_NAME}…"
if pgrep -x "$DEBUG_NAME" >/dev/null; then
  pkill -x "$DEBUG_NAME" || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x "$DEBUG_NAME" >/dev/null || break
    sleep 0.5
  done
  pkill -9 -x "$DEBUG_NAME" 2>/dev/null || true
fi

# Installed like any other app: the previous copy is deleted outright (no backup), then the
# freshly stamped bundle is copied in. ditto keeps the signature intact. It goes in the user's
# own ~/Applications, which needs no admin rights, apart from the release copy in /Applications.
install_path="$HOME/Applications/$DEBUG_NAME.app"
echo "==> Installing $install_path"
mkdir -p "$HOME/Applications"
if [[ "$HOME/Applications" -ef /Applications ]]; then
  echo "error: HOME/Applications resolves to the system Applications folder; refusing to install there." >&2
  exit 2
fi
rm -rf "$install_path"
ditto "$app" "$install_path"

# `open -n` on this exact path, never `open -b <id>`: the DerivedData product and stray
# "Ice 2 Debug.app" copies in other DerivedData folders claim the same id, and LaunchServices
# would pick one it likes. Not an exec from this shell either: a process started from a
# terminal has the terminal as its responsible process, so TCC checks the terminal's grants
# and the app reports Accessibility as missing however often it is granted. `open` also
# parents the app to launchd, so it outlives this shell.
echo "==> Launching $install_path"
open -n "$install_path"

echo
echo "Launched \"$DEBUG_NAME\" v$short_version Debug, build $build_number, id $DEBUG_ID, from:"
echo "  $install_path"
echo
echo "- v$short_version is the numeric candidate for the next public release; \"Debug\" is the"
echo "  build channel, not part of the version."
echo "- Grant Accessibility and Screen Recording to \"$DEBUG_NAME\" in its Permissions"
echo "  window for full functionality; its grants are separate from the release Ice 2."
echo "- Signed with \"$SIGN_IDENTITY\", so grants survive rebuilds."
echo "- Updating is disabled in this build: no scheduled checks, no production feed in the"
echo "  bundle, and Check for Updates… only opens the Updates page."
