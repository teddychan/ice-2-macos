#!/bin/bash
# Build a signed Debug disk payload without changing the local app.
set -euo pipefail
unset CDPATH

DEBUG_ID="com.dragonapp.ice.debug"
SIGN_CERT_SHA1="975b9679a2f7eb512fe55179aedc160c2008ba8d"
if [[ ! -f scripts/run-debug.sh || ! -d Ice.xcodeproj ]]; then
  echo "Run from the repository root" >&2
  exit 2
fi
if [[ $# -ne 2 ]]; then
  echo "usage: bash scripts/build-vm-stage.sh <count> <commit-date>" >&2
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

if [[ -L build || -L build/vm-stage || -e build/vm-stage ||
      -L build/VMDerivedData || -e build/VMDerivedData ]]; then
  echo "error: build/vm-stage and build/VMDerivedData must both be new" >&2
  exit 2
fi

# The quoted app name spans several awk fields. The fingerprint is field five.
sign_literal=$(awk '
  /^codesign --force --deep --sign / { count++; fingerprint = $5 }
  END { if (count == 1) print fingerprint }
' scripts/build-vm-stage.sh)
if [[ ! "$sign_literal" =~ ^[0-9A-Fa-f]{40}$ ]] \
  || [[ "$(echo "$sign_literal" | tr '[:lower:]' '[:upper:]')" != "$(echo "$SIGN_CERT_SHA1" | tr '[:lower:]' '[:upper:]')" ]]; then
  echo "error: the codesign line in scripts/build-vm-stage.sh must sign with the literal SIGN_CERT_SHA1" >&2
  echo "       ($SIGN_CERT_SHA1), found: ${sign_literal:-none}. Update both together." >&2
  exit 2
fi
SIGN_IDENTITY="ClipMenu Dev"
sign_sha1_upper=$(echo "$SIGN_CERT_SHA1" | tr '[:lower:]' '[:upper:]')
if ! identities=$(security find-identity -p codesigning 2>&1) \
  || [[ ! "$identities" =~ [[:space:]]$sign_sha1_upper[[:space:]]+\"$SIGN_IDENTITY\" ]]; then
  echo "error: required ClipMenu Dev signing certificate unavailable" >&2
  exit 1
fi

mkdir -p build
mkdir -m 700 build/vm-stage
xcodebuild -scheme Ice -configuration Debug -destination generic/platform=macOS \
  -derivedDataPath build/VMDerivedData build -quiet

built_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist")
if [[ "$built_id" != "$DEBUG_ID" ]]; then
  echo "error: built app has bundle id '$built_id', expected '$DEBUG_ID'." >&2
  echo "       The Debug configuration must never build with the release id." >&2
  exit 1
fi
short_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist")
if [[ ! "$short_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: non-numeric candidate version: $short_version" >&2
  exit 1
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :DragonCommitDate $commit_date" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :DragonCommitDate string $commit_date" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :DragonBuildChannel Debug" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :DragonBuildChannel string Debug" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist"
if /usr/libexec/PlistBuddy -c "Print :SUEnableAutomaticChecks" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Set :SUEnableAutomaticChecks false" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist"
fi
/usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist" 2>/dev/null || true

codesign --force --deep --sign 975B9679A2F7EB512FE55179AEDC160C2008BA8D "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app"
expected_requirement="designated => identifier \"$DEBUG_ID\" and certificate leaf = H\"$SIGN_CERT_SHA1\""
requirement=$(codesign -d -r - "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app" 2>/dev/null)
if [[ "$requirement" != "$expected_requirement" ]]; then
  echo "error: signed app has an unexpected designated requirement:" >&2
  echo "       got:      $requirement" >&2
  echo "       expected: $expected_requirement" >&2
  exit 1
fi
binary_sha=$(cd "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app/Contents/MacOS" && shasum -a 256 'Ice 2 Debug' | awk '{print $1}')
cdhash=$(codesign -dvvv "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app" 2>&1 | awk -F= '$1 == "CDHash" {print $2}')
[[ $binary_sha =~ ^[a-f0-9]{64}$ ]] || exit 1
[[ $cdhash =~ ^[a-f0-9]{40}$ ]] || exit 1

ditto -c -k --keepParent "build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app" build/vm-stage/payload.zip
cp scripts/guest-install.sh build/vm-stage/run.sh
echo "App: $(pwd -P)/build/VMDerivedData/Build/Products/Debug/Ice 2 Debug.app"
# Bind the signed build identity into the runner before computing the manifest.
cd build/vm-stage
{
  echo 'input=/Volumes/QAINPUT'
  echo 'output=/Volumes/QAOUTPUT'
  printf 'expected_version=%s\nexpected_build=%s\nexpected_sha=%s\nexpected_cdhash=%s\n' \
    "$short_version" "$build_number" "$binary_sha" "$cdhash"
  cat run.sh
} > pinned.sh
mv pinned.sh run.sh
shasum -a 256 payload.zip run.sh > SHA256SUMS
bytes=$(stat -f %z payload.zip run.sh SHA256SUMS | awk '{n+=$1} END {printf "%.0f", n}')
if [[ $bytes -gt 2147483648 ]]; then
  echo "error: input exceeds 2 GiB" >&2
  exit 1
fi
echo "Stage: $(pwd -P)"
echo "Zip: $(pwd -P)/payload.zip"
echo "Binary SHA256: $binary_sha"
echo "CDHash: $cdhash"
cat SHA256SUMS
shasum -a 256 SHA256SUMS
