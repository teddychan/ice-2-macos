#!/bin/bash
set -euo pipefail
[[ -f scripts/run-debug.sh && -d Ice.xcodeproj ]] || {
  echo "Run from the repository root" >&2
  exit 2
}

code=0
message=$(/bin/bash scripts/build-vm-stage.sh 12x 2026-12-14T11:10:50+08:00 2>&1) || code=$?
[[ $code == 2 ]] && [[ $message == "error: build number must be the git commit count, got '12x'." ]] || {
  echo "Unexpected count result ($code) $message" >&2
  exit 1
}
echo "PASS non-numeric count"

code=0
message=$(/bin/bash scripts/build-vm-stage.sh 42 bad 2>&1) || code=$?
[[ $code == 2 ]] && [[ $message == "error: commit date must be the commit's ISO 8601 timestamp (git log -1 --format=%cI), got 'bad'." ]] || {
  echo "Unexpected date result ($code) $message" >&2
  exit 1
}
echo "PASS bad date"

# Only clean up a staging directory created by this test.
[[ ! -L build && ! -L build/vm-stage && ! -e build/vm-stage && ! -e build/VMDerivedData && ! -L build/VMDerivedData ]] || exit 1
mkdir -p build
mkdir build/vm-stage
trap 'rm -rf build/vm-stage' EXIT
code=0
message=$(/bin/bash scripts/build-vm-stage.sh 42 2026-12-14T11:10:50+08:00 2>&1) || code=$?
[[ $code == 2 ]] && [[ $message == "error: build/vm-stage and build/VMDerivedData must both be new" ]] || {
  echo "Unexpected staging result ($code) $message" >&2
  exit 1
}
echo "PASS existing folder"
