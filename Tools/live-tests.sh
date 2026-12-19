#!/bin/bash
# UI tests against the real tower (Navidrome + stories server), on a simulator kept
# logged in: `flo-live`. Nothing else runs there. floTests run inside the app and
# overwrite its server URL, and the offline UI tests (-FLOUITest) delete the login.
#
#   Tools/live-tests.sh --login   once: create/boot flo-live, install the app, open the
#                                 login form. The user logs in by hand (LAN
#                                 http://192.168.1.10:4533). Never script the password.
#   Tools/live-tests.sh           run FloLiveServerUITests on flo-live
#   Tools/live-tests.sh -only-testing:floUITests/FloLiveServerUITests/testStoriesSyncFromTheTower
#   LABELGRAPH_URL=http://127.0.0.1:5225 Tools/live-tests.sh   also the label tests, through
#                                 ssh -f -N -L 5225:127.0.0.1:5225 root@192.168.1.10 (Mac is off the tailnet)
#   FLO_SHOTS=<dir>               also write each test screenshot there as a PNG
#
# The Mac must reach 192.168.1.10 (home LAN). Login and tests share one build
# directory and the same signing, so the Keychain item the login wrote stays readable.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME=flo-live
DD="$ROOT/build/dd-live"
BUNDLE=dev.miniapps.flostories
LOG="$ROOT/build/live-tests.log"

udid() { xcrun simctl list devices | sed -nE "s/^ +$NAME \(([0-9A-F-]+)\).*/\1/p" | head -1; }
U="$(udid)"
if [ -z "$U" ]; then
  RUNTIME="$(xcrun simctl list runtimes | sed -nE 's/^iOS .* - (com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]+)$/\1/p' | tail -1)"
  U="$(xcrun simctl create "$NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro "$RUNTIME")"
  echo "Created simulator $NAME ($U)"
fi
xcrun simctl bootstatus "$U" -b >/dev/null
mkdir -p "$ROOT/build"

if ! curl -s -o /dev/null --max-time 5 http://192.168.1.10:4533/ping; then
  echo "Navidrome at http://192.168.1.10:4533 is not reachable from this Mac." >&2
  exit 2
fi

if [ "${1:-}" = "--login" ]; then
  xcodebuild build-for-testing -project "$ROOT/flo.xcodeproj" -scheme flo \
    -destination "id=$U" -derivedDataPath "$DD" 2>&1 | grep -E "error:|\*\* (TEST BUILD|BUILD) (SUCCEEDED|FAILED)"
  xcrun simctl install "$U" "$DD/Build/Products/Debug-iphonesimulator/flo.app"
  xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$U" "$BUNDLE" -FLOOpenLogin YES >/dev/null
  open -a "$(xcode-select -p)/Applications/DeviceHub.app" 2>/dev/null || true
  echo "flo-live ($U): log in in the simulator window (server http://192.168.1.10:4533)."
  echo "Then run: Tools/live-tests.sh"
  exit 0
fi

ONLY=("-only-testing:floUITests/FloLiveServerUITests")
[ $# -gt 0 ] && ONLY=("$@")
set +e
TEST_RUNNER_FLO_LIVE=1 TEST_RUNNER_LABELGRAPH_URL="${LABELGRAPH_URL:-}" TEST_RUNNER_FLO_SHOTS="${FLO_SHOTS:-}" TEST_RUNNER_LABEL_ABOUT_FIXTURE="${LABEL_ABOUT_FIXTURE:-}" \
  xcodebuild test -project "$ROOT/flo.xcodeproj" -scheme flo \
  -destination "id=$U" -derivedDataPath "$DD" "${ONLY[@]}" >"$LOG" 2>&1
STATUS=$?
set -e
grep -E "Test Case .*(passed|failed|skipped)|error:|\*\* TEST (SUCCEEDED|FAILED)" "$LOG" | tail -40
echo "Full log: $LOG"
exit $STATUS
