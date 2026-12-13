#!/bin/bash
# Build, install and launch flo-stories in the simulator, optionally screenshot.
# Usage: Tools/sim.sh [--no-build] [--shot NAME] [--wait SECONDS] [-- launch args...]
#   e.g. Tools/sim.sh --shot story -- -FLOStoryAutoOpen YES -FLOStoryScrollTo bitknot
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${SIM:-E7A57514-C253-458C-9E3A-CA1FD206C3C7}"
DD="${DD:-$ROOT/build/dd}"
SHOTS="$ROOT/docs/screens"
BUNDLE=dev.miniapps.flostories
BUILD=1; SHOT=""; WAIT=8; ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --no-build) BUILD=0 ;;
    --shot) SHOT="$2"; shift ;;
    --wait) WAIT="$2"; shift ;;
    --) shift; ARGS=("$@"); break ;;
  esac; shift
done
if [ $BUILD = 1 ]; then
  xcodebuild -project "$ROOT/flo.xcodeproj" -scheme flo -configuration Debug \
    -destination "id=$SIM" -derivedDataPath "$DD" \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=- PROVISIONING_PROFILE_SPECIFIER= \
    build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
  xcrun simctl install "$SIM" "$DD/Build/Products/Debug-iphonesimulator/flo.app"
fi
xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
xcrun simctl launch "$SIM" "$BUNDLE" ${ARGS[@]+"${ARGS[@]}"} >/dev/null
if [ -n "$SHOT" ]; then
  sleep "$WAIT"; mkdir -p "$SHOTS"
  xcrun simctl io "$SIM" screenshot "$SHOTS/$SHOT.png" >/dev/null 2>&1
  echo "$SHOTS/$SHOT.png"
fi
