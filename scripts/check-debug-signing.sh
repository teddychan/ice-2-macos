#!/usr/bin/env bash
#
# check-debug-signing.sh — check that a local Debug build is signed with the shared
# "ClipMenu Dev" certificate and that CI still resolves to ad-hoc.
#
# Why: the Debug configuration picks its signing identity from the CI environment variable
# (CODE_SIGN_IDENTITY = $(ICE_DEBUG_SIGN_IDENTITY_$(CI)) in Ice.xcodeproj). GitHub Actions sets
# CI=true, which selects "-" (ad-hoc), so the Tests job builds with no certificate. Anywhere else
# CI is unset and the build is signed with ClipMenu Dev, pinned by its SHA-1. An ad-hoc
# "Ice 2 Debug.app" with the Debug bundle id can own the app's privacy switch row, so a local
# build must never be ad-hoc.
#
# Usage, from the repository root, after a local Debug build or `xcodebuild test`:
#   bash scripts/check-debug-signing.sh [path/to/Ice 2 Debug.app]
# With no path it checks the Debug product in this checkout's DerivedData folder.
# Prints one PASS or FAIL line per check and exits 1 if any fails.

set -uo pipefail

DEBUG_ID="com.dragonapp.ice.debug"
DEBUG_NAME="Ice 2 Debug"
# SHA-1 of the shared self-signed "ClipMenu Dev" certificate (public, not a secret); the same
# value as ICE_DEBUG_SIGN_IDENTITY_ in the project and SIGN_CERT_SHA1 in run-debug.sh.
SIGN_CERT_SHA1="975b9679a2f7eb512fe55179aedc160c2008ba8d"
REQUIREMENT="identifier \"$DEBUG_ID\" and certificate leaf = H\"$SIGN_CERT_SHA1\""

if [[ ! -d Ice.xcodeproj ]]; then
  echo "error: run this from the repository root: bash scripts/check-debug-signing.sh" >&2
  exit 2
fi

failures=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failures=$((failures + 1)); }

# The identity each target resolves to in Debug, with CI unset and with CI=true.
identity_of() { awk -F' = ' '/^ *CODE_SIGN_IDENTITY = / {print $2; exit}'; }
ice_local=$(env -u CI xcodebuild -project Ice.xcodeproj -target Ice -configuration Debug -showBuildSettings 2>/dev/null | identity_of)
ice_ci=$(env CI=true xcodebuild -project Ice.xcodeproj -target Ice -configuration Debug -showBuildSettings 2>/dev/null | identity_of)
tests_local=$(env -u CI xcodebuild -project Ice.xcodeproj -target IceTests -configuration Debug -showBuildSettings 2>/dev/null | identity_of)
tests_ci=$(env CI=true xcodebuild -project Ice.xcodeproj -target IceTests -configuration Debug -showBuildSettings 2>/dev/null | identity_of)

sha1_upper=$(echo "$SIGN_CERT_SHA1" | tr '[:lower:]' '[:upper:]')
check_identity() { # <label> <resolved identity> <expected identity> <meaning>
  if [[ "$2" == "$3" ]]; then
    pass "$1: CODE_SIGN_IDENTITY = $2 ($4)"
  else
    fail "$1: CODE_SIGN_IDENTITY = '$2', expected $3 ($4)"
  fi
}
check_identity "Ice Debug, CI unset" "$ice_local" "$sha1_upper" "ClipMenu Dev"
check_identity "Ice Debug, CI=true" "$ice_ci" "-" "ad-hoc"
check_identity "IceTests Debug, CI unset" "$tests_local" "$sha1_upper" "ClipMenu Dev"
check_identity "IceTests Debug, CI=true" "$tests_ci" "-" "ad-hoc"

if [[ $# -ge 1 ]]; then
  app="$1"
else
  products_dir=$(env -u CI xcodebuild -project Ice.xcodeproj -scheme Ice -configuration Debug -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/^ *BUILT_PRODUCTS_DIR = / {print $2; exit}')
  app="$products_dir/$DEBUG_NAME.app"
fi

if [[ ! -d "$app" ]]; then
  fail "no built app at: $app (build or test Debug first)"
  echo "$failures check(s) failed."
  exit 1
fi
echo "      app: $app"

details=$(codesign -dvv "$app" 2>&1)
if grep -q '^Signature=adhoc' <<<"$details"; then
  fail "app is signed ad-hoc"
elif grep -qx 'Authority=ClipMenu Dev' <<<"$details"; then
  pass "app is signed by Authority=ClipMenu Dev"
else
  fail "app is not signed by ClipMenu Dev: $(grep -E '^(Authority|Signature)=' <<<"$details" | tr '\n' ' ')"
fi

identifier=$(awk -F= '/^Identifier=/ {print $2; exit}' <<<"$details")
if [[ "$identifier" == "$DEBUG_ID" ]]; then
  pass "app identifier is $DEBUG_ID"
else
  fail "app identifier is '$identifier', expected $DEBUG_ID"
fi

# Every nested bundle and binary (Sparkle, its XPC services and Updater, the test bundle) too.
if verify_output=$(codesign --verify --strict --deep -R="$REQUIREMENT" "$app" 2>&1); then
  pass "codesign --verify --strict --deep passes against: $REQUIREMENT"
else
  fail "codesign --verify --strict --deep against the pinned requirement: $verify_output"
fi

while IFS= read -r -d '' nested; do
  nested_details=$(codesign -dvv "$nested" 2>&1)
  grep -q '^Signature=adhoc' <<<"$nested_details" || continue
  nested_id=$(awk -F= '/^Identifier=/ {print $2; exit}' <<<"$nested_details")
  # Sparkle ships Updater.app and its XPC services ad-hoc under its own org.sparkle-project ids,
  # and Xcode signs the framework around them without re-signing them. They can't claim the
  # Debug app's privacy row; only code carrying one of this app's own ids must not be ad-hoc.
  if [[ "$nested_id" == com.dragonapp.* ]]; then
    fail "nested code is ad-hoc: $nested ($nested_id)"
  else
    echo "NOTE  third-party nested code is ad-hoc as shipped: $nested_id"
  fi
done < <(find "$app/Contents" \( -name '*.app' -o -name '*.xpc' -o -name '*.framework' -o -name '*.xctest' -o -name '*.dylib' \) -print0)

if [[ $failures -eq 0 ]]; then
  echo "All checks passed."
  exit 0
fi
echo "$failures check(s) failed."
exit 1
