#!/bin/bash
# Build an unsigned Release IPA for sideloading (Feather with the neostore certificate).
# Usage: Tools/build-ipa.sh [version] [build-number]
# Output: build/FloStories-unsigned-v<version>.ipa
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-0.0.0}"
BUILD="${2:-1}"
DD=build/dd-release

# Release, never Debug: Debug carries get-task-allow, and the re-signed install then
# fails with "integrity could not be verified". DEBUG-only test seams are compiled out.
xcodebuild -project flo.xcodeproj -scheme flo -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build | tail -3

APP="$DD/Build/Products/Release-iphoneos/flo.app"
test -d "$APP"
# The Watch app is not embedded (it would need its own profile); fail loudly if it comes back.
test ! -d "$APP/Watch" || { echo "Watch app is embedded; Feather cannot sign it" >&2; exit 1; }

# Ad-hoc sign with an empty entitlement set. The sideloader re-signs anyway; leaving out
# CarPlay keeps the request inside what the neostore profile grants.
ENT="$(mktemp -t flostories-ent).plist"
plutil -create xml1 "$ENT"
codesign --force --deep --sign - --entitlements "$ENT" "$APP"

# Fresh staging directory per build (nothing is deleted recursively).
STAGE="$(mktemp -d -t flostories-ipa)"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
IPA="$PWD/build/FloStories-unsigned-v$VERSION.ipa"
[ ! -f "$IPA" ] || mv "$IPA" "$IPA.old"
( cd "$STAGE" && zip -qry "$IPA" Payload )
echo "$IPA"
