#!/bin/zsh
# Unbubble iOS 1.3.2 build 23: shorter start bar, headings that wrap, small-phone fixes, far
# fewer writes while photos are saved, and a listing that leads with open source. The listing is
# dev/listing-1.3.2.json (subtitle, keywords, promotional text, description, What's New) and the
# screenshots are the ones in $SHOTS/manifest.json (dev/compose-shots.py). The App Store Connect
# side is dev/release.py.
#
#   --dry-run   archive, export and validate only
#   --upload    also upload, and wait until App Store Connect has processed the build
#   --prepare   also set the listing, screenshots and review notes and attach the build
#   --submit    all of that, then submit for review: only with the owner's OK
#   --replace   with --submit: take back a submission that is waiting or was rejected first
#
# Each step can be run again: what is already done is found and left alone.
set -u -o pipefail
# Xcode's IPA export expects Apple's rsync, not Homebrew's.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
SELF=${0:t}; cd "$(dirname "$0")"
usage() { sed -n 7,14p "$SELF"; exit 2; }
MODE=${1:-}; REPLACE=0
case "$MODE" in --dry-run|--upload|--prepare|--submit) ;; *) usage ;; esac
if (( $# == 2 )) && [[ "$MODE" == --submit && "$2" == --replace ]]; then REPLACE=1; elif (( $# != 1 )); then usage; fi
VERSION=1.3.2
BUILD=23
OUT=build/v132-b$BUILD
export SHOTS=${SHOTS:-$HOME/aso-final/unbubble-1.3.2}
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
KEY=(--apiKey 43V66WY2W9 --apiIssuer 216cb34c-1d5e-47e5-bef9-a0bf617b1f79)
fail() { echo "FAILED: $*"; exit 1; }
release() { python3 dev/release.py "$1" "$VERSION" "$BUILD" "$NOTES_LINK" "$MESSAGES_LINK" "$REPLACE"; }

[[ "$(sw_vers -buildVersion)" =~ [0-9][a-z]$ ]] && fail "macOS $(sw_vers -buildVersion) is a pre-release build; Apple rejects binaries built on it (ITMS-90111)."
XB=$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' /Applications/Xcode.app/Contents/version.plist)
[[ "$XB" =~ [a-z]$ ]] && fail "active Xcode $XB is a beta"
NOTES_LINK=$(grep -o 'https://www.icloud.com/shortcuts/[0-9a-zA-Z_]*' Sources/Engine/NotesEngine.swift | head -1)
MESSAGES_LINK=$(grep -o 'https://www.icloud.com/shortcuts/[0-9a-zA-Z_]*' Sources/Engine/ExportEngine.swift | head -1)
[[ "$NOTES_LINK$MESSAGES_LINK" == *_LINK* || -z "$NOTES_LINK" || -z "$MESSAGES_LINK" ]] && fail "a Shortcut link is missing or still a placeholder"
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || fail "project.yml does not say $VERSION ($BUILD)"
[[ -z "$(git status --porcelain)" ]] || fail "uncommitted changes: what is sent has to be a commit"
if [[ "$MODE" == --prepare || "$MODE" == --submit ]]; then
  [[ -f "$SHOTS/manifest.json" ]] || fail "no screenshots in $SHOTS"
fi
if [[ "$MODE" != --dry-run ]]; then release preflight; case $? in 0) ;; 10) exit 0 ;; *) fail "preflight" ;; esac; fi

mkdir -p "$OUT"
if [[ "$MODE" != --dry-run ]] && release has-build; then
  echo "  App Store Connect already has $VERSION ($BUILD), built from $(cat "$OUT/commit" 2>/dev/null || echo 'an unknown commit')"
  git diff --quiet "$(cat "$OUT/commit")" -- Sources Resources project.yml || fail "the app has changed since that build: raise BUILD"
else
  "$HOME/.local/bin/xcodegen" generate >/dev/null || fail xcodegen
  rm -rf "$OUT"; mkdir -p "$OUT"
  xcodebuild -project Unbubble.xcodeproj -scheme Unbubble -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$OUT/Unbubble.xcarchive" \
    -allowProvisioningUpdates archive > "$OUT/archive.log" 2>&1 || fail "archive (see $OUT/archive.log)"
  P="$OUT/Unbubble.xcarchive/Products/Applications/Unbubble.app/Info.plist"
  for k in CFBundleShortVersionString CFBundleVersion DTSDKName DTXcodeBuild BuildMachineOSBuild MinimumOSVersion; do
    echo "  $k = $(/usr/libexec/PlistBuddy -c "Print :$k" "$P")"
  done
  xcodebuild -exportArchive -archivePath "$OUT/Unbubble.xcarchive" -exportOptionsPlist dev/export.plist \
    -exportPath "$OUT/export" -allowProvisioningUpdates > "$OUT/export.log" 2>&1 || fail "export (see $OUT/export.log)"
  IPA="$OUT/export/Unbubble.ipa"
  xcrun altool --validate-app -f "$IPA" -t ios "${KEY[@]}" > "$OUT/validate.log" 2>&1 || { tail -5 "$OUT/validate.log"; fail "validation (see $OUT/validate.log)"; }
  grep -qE "ERROR|VERIFY FAILED" "$OUT/validate.log" && { tail -5 "$OUT/validate.log"; fail "validation (see $OUT/validate.log)"; }
  echo "  archived, exported and validated"
  git rev-parse HEAD > "$OUT/commit"
  [[ "$MODE" == --dry-run ]] && exit 0
  xcrun altool --upload-app -f "$IPA" -t ios "${KEY[@]}" > "$OUT/upload.log" 2>&1 || { tail -5 "$OUT/upload.log"; fail "upload (see $OUT/upload.log)"; }
  # By altool's own verdict: it logs an ERROR about a resume file even when the upload succeeds.
  { grep -q "UPLOAD SUCCEEDED" "$OUT/upload.log" && ! grep -q "UPLOAD FAILED" "$OUT/upload.log"; } || { tail -5 "$OUT/upload.log"; fail "upload (see $OUT/upload.log)"; }
  echo "  uploaded"
fi
release "${MODE#--}" || fail "App Store Connect"
