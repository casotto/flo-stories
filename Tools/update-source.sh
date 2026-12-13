#!/bin/bash
# Add a release to altstore-source.json, the file Feather reads.
# Usage: Tools/update-source.sh <owner/repo> <tag> <path-to-ipa>
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="$1"; TAG="$2"; IPA="$3"
SRC=altstore-source.json
RAW="https://raw.githubusercontent.com/$REPO/main"

TMP="$(mktemp -d)"
unzip -q "$IPA" 'Payload/*.app/Info.plist' -d "$TMP"
PLIST="$(find "$TMP/Payload" -name Info.plist | head -1)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$PLIST")"
SIZE="$(stat -f%z "$IPA")"

[ -f "$SRC" ] || echo '{"apps":[{"versions":[]}]}' > "$SRC"

# iconURL is required on the source and on every app entry, or Feather rejects the source.
jq --arg repo "$REPO" --arg raw "$RAW" --arg tag "$TAG" --arg ipa "$(basename "$IPA")" \
   --arg version "$VERSION" --arg build "$BUILD" --arg bundle "$BUNDLE_ID" --arg minos "$MIN_OS" \
   --arg date "$(date -u +%Y-%m-%d)" --argjson size "$SIZE" '
  {
    version: $version, buildVersion: $build, date: $date,
    localizedDescription: ("Flo Stories " + $version),
    downloadURL: ("https://github.com/" + $repo + "/releases/download/" + $tag + "/" + $ipa),
    size: $size, minOSVersion: $minos
  } as $entry
  | ((.apps[0].versions // []) | map(select(.version != $version))) as $older
  | {
      name: "Flo Stories",
      identifier: ($bundle + ".source"),
      sourceURL: ($raw + "/altstore-source.json"),
      subtitle: "Stories you can listen to",
      iconURL: ($raw + "/icon.png"),
      description: "A Navidrome player (fork of flo) with long-form stories that play your own library, offline.",
      website: ("https://github.com/" + $repo),
      tintColor: "2B2A5C",
      apps: [{
        name: "Flo Stories",
        bundleIdentifier: $bundle,
        developerName: "Mini Apps",
        subtitle: "Read and listen, offline",
        localizedDescription: "A Navidrome player (fork of flo) with stories: text with album cards that play from your library.",
        iconURL: ($raw + "/icon.png"),
        tintColor: "2B2A5C",
        category: "entertainment",
        screenshotURLs: [],
        versions: ([$entry] + $older),
        appPermissions: { entitlements: [], privacy: {} },
        version: $entry.version, buildVersion: $entry.buildVersion, versionDate: $entry.date,
        versionDescription: $entry.localizedDescription, downloadURL: $entry.downloadURL,
        size: $entry.size, minOSVersion: $entry.minOSVersion
      }],
      news: []
    }' "$SRC" > "$SRC.tmp"
mv "$SRC.tmp" "$SRC"
echo "Updated $SRC: $VERSION ($BUILD), $SIZE bytes"
