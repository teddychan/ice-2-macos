#!/bin/bash
# Inspect the local products built by the commands in docs/testing/gui-smoke.md.
set -euo pipefail

expect_value() {
    if [[ "$2" != "$3" ]]; then
        echo "$1: expected $3, got $2" >&2
        exit 1
    fi
}

debug_id=$(plutil -extract CFBundleIdentifier raw -o - ".build/qa/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist")
release_id=$(plutil -extract CFBundleIdentifier raw -o - ".build/qa/Build/Products/Release/Ice 2.app/Contents/Info.plist")
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - ".build/qa/Build/Products/Release/Ice 2.app/Contents/Info.plist")
feed=$(plutil -extract SUFeedURL raw -o - ".build/qa/Build/Products/Release/Ice 2.app/Contents/Info.plist")
version=$(plutil -extract CFBundleShortVersionString raw -o - ".build/qa/Build/Products/Debug/Ice 2 Debug.app/Contents/Info.plist")
release_version=$(plutil -extract CFBundleShortVersionString raw -o - ".build/qa/Build/Products/Release/Ice 2.app/Contents/Info.plist")

expect_value "Debug identifier" "$debug_id" com.dragonapp.ice.debug
expect_value "Release identifier" "$release_id" com.dragonapp.ice
expect_value "Minimum macOS" "$minimum" 27.3.1
expect_value "Release feed" "$feed" https://raw.githubusercontent.com/teddychan/ice-2-macos/main/docs/ice-2/appcast.xml
expect_value "Release version" "$release_version" "$version"

# Xcode can put Debug code in a dylib beside the launcher.
if [[ -f ".build/qa/Build/Products/Debug/Ice 2 Debug.app/Contents/MacOS/Ice 2 Debug.debug.dylib" ]]; then
    debug_strings=$(strings ".build/qa/Build/Products/Debug/Ice 2 Debug.app/Contents/MacOS/Ice 2 Debug.debug.dylib")
else
    debug_strings=$(strings ".build/qa/Build/Products/Debug/Ice 2 Debug.app/Contents/MacOS/Ice 2 Debug")
fi
for key in IceDebugOpenIceBar IceDebugReveal IceDebugOpenMenuBarItems IceDebugOpenAddApp IceDebugAddApp; do
    if [[ "$debug_strings" != *"$key"* ]]; then
        echo "Debug is missing $key" >&2
        exit 1
    fi
done
release_strings=$(strings ".build/qa/Build/Products/Release/Ice 2.app/Contents/MacOS/Ice 2")
if [[ "$release_strings" == *IceDebug* ]]; then
    echo "Release contains IceDebug" >&2
    exit 1
fi
echo "Ice 2 $version: identities and feed verified, all five routes in Debug, no IceDebug in Release."
