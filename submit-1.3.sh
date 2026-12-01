#!/bin/zsh
# Unbubble iOS 1.3 build 21: Apple Notes export (Unbubble Notes Export 2, on 127.0.0.1:47822)
# beside the Messages export, and the listing for it (dev/listing-1.3.json, made by
# dev/make-listing-1.3.py: English name "Unbubble: Export Texts & Notes", Notes in every
# description and What's New). Built from ~/unbubble-ios-notes (branch feat/notes-export-2).
#
#   --dry-run   archive, export and validate only (allowed before the Notes iCloud link exists)
#   --upload    also upload and wait for processing, then stop
#   --prepare   also create the version, set its listing and review notes and attach the
#               build, then stop before the review submission
#   (no flag)   all of that, then submit for review: only with the owner's OK
set -u
# Xcode's IPA export expects Apple's rsync, not Homebrew's.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
cd "$(dirname "$0")"
DRY=0; [[ "${1:-}" == "--dry-run" ]] && DRY=1
PREPARE=0; [[ "${1:-}" == "--prepare" ]] && PREPARE=1
[[ "${1:-}" == "--upload" ]] && PREPARE=2
VERSION=1.3
BUILD=21
OUT=build/v13-b$BUILD
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
KEY=(--apiKey 43V66WY2W9 --apiIssuer 216cb34c-1d5e-47e5-bef9-a0bf617b1f79)
fail() { echo "FAILED: $*"; exit 1; }

OS_BUILD=$(sw_vers -buildVersion)
if [[ "$OS_BUILD" =~ [0-9][a-z]$ ]]; then
  if (( DRY )); then echo "note: macOS $OS_BUILD is a pre-release build — fine for a dry run, refused for upload"
  else fail "macOS $OS_BUILD is a pre-release build; Apple rejects binaries built on it (ITMS-90111)."; fi
fi
xcodebuild -version | grep -qi beta && fail "active Xcode is a beta: $(xcodebuild -version | tail -1)"
if grep -q 'UNBUBBLE_EXPORT_[0-9]_LINK' Sources/Engine/ExportEngine.swift; then (( DRY )) && echo "note: Shortcut link is a placeholder (dry run only)" || fail "the Shortcut link is still a placeholder"; fi
if grep -q 'UNBUBBLE_NOTES_EXPORT_2_LINK' Sources/Engine/NotesEngine.swift; then (( DRY )) && echo "note: Notes Shortcut link is a placeholder (dry run only)" || fail "the Notes Shortcut link is still a placeholder: ./finish-notes-2.sh <iCloud link>"; fi
NOTES_LINK=$(grep -o 'https://www.icloud.com/shortcuts/[0-9a-zA-Z_]*' Sources/Engine/NotesEngine.swift | head -1)
MESSAGES_LINK=$(grep -o 'https://www.icloud.com/shortcuts/[0-9a-zA-Z_]*' Sources/Engine/ExportEngine.swift | head -1)
[[ -f dev/listing-1.3.json ]] || fail "dev/listing-1.3.json is missing"

sed -i '' -E "s/CURRENT_PROJECT_VERSION: \"?[0-9]+\"?/CURRENT_PROJECT_VERSION: \"$BUILD\"/; s/MARKETING_VERSION: \"[0-9.]*\"/MARKETING_VERSION: \"$VERSION\"/" project.yml
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || fail "project.yml does not say $VERSION ($BUILD)"
"$HOME/.local/bin/xcodegen" generate >/dev/null || fail xcodegen
if [[ -f "$OUT/uploaded" ]]; then echo "  build $BUILD already built and uploaded — skipping to App Store Connect"
else
rm -rf "$OUT" && mkdir -p "$OUT"
xcodebuild -project Unbubble.xcodeproj -scheme Unbubble -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/Unbubble.xcarchive" \
  -allowProvisioningUpdates archive > "$OUT/archive.log" 2>&1 || fail "archive (see $OUT/archive.log)"
P="$OUT/Unbubble.xcarchive/Products/Applications/Unbubble.app/Info.plist"
for k in CFBundleShortVersionString CFBundleVersion DTSDKName DTXcodeBuild BuildMachineOSBuild MinimumOSVersion; do
  echo "  $k = $(/usr/libexec/PlistBuddy -c "Print :$k" "$P")"
done
xcodebuild -exportArchive -archivePath "$OUT/Unbubble.xcarchive" -exportOptionsPlist build/export.plist \
  -exportPath "$OUT/export" -allowProvisioningUpdates > "$OUT/export.log" 2>&1 || fail "export (see $OUT/export.log)"
IPA="$OUT/export/Unbubble.ipa"
xcrun altool --validate-app -f "$IPA" -t ios "${KEY[@]}" 2>&1 | tail -3
fi
IPA="$OUT/export/Unbubble.ipa"
(( DRY )) && { echo "DRY RUN COMPLETE — archive, export and validation passed"; exit 0; }

if [[ -f "$OUT/uploaded" ]]; then echo "  build $BUILD already uploaded"
else xcrun altool --upload-app -f "$IPA" -t ios "${KEY[@]}" 2>&1 | tail -3 || fail upload; touch "$OUT/uploaded"; fi
python3 - "$BUILD" "$PREPARE" "$VERSION" "$NOTES_LINK" "$MESSAGES_LINK" <<'PY'
import sys, time
sys.path.insert(0, __import__('os').path.expanduser('~/.appstoreconnect'))
import asc
build_no, mode, VERSION, NOTES_LINK, MESSAGES_LINK = sys.argv[1:6]
import json
LISTING = json.load(open("dev/listing-1.3.json"))
APP = '6829522001'  # Unbubble: iMessage Exporter (asc.APP_ID is Grey Mirror)
for _ in range(60):
    b = asc.get(f'builds?filter[app]={APP}&filter[version]={build_no}&fields[builds]=version,processingState')['data']
    state = b[0]['attributes']['processingState'] if b else 'NOT_YET'
    print('  build', build_no, state)
    if state == 'VALID': break
    if state in ('FAILED', 'INVALID'): raise SystemExit('build processing failed')
    time.sleep(60)
else:
    raise SystemExit('build never became VALID')
build_id = b[0]['id']
if mode == '2':
    print('  UPLOADED — build', build_no, 'is processed; App Store Connect is otherwise untouched')
    raise SystemExit(0)
existing = [v for v in asc.get(f'apps/{APP}/appStoreVersions?limit=10')['data'] if v['attributes']['versionString'] == VERSION]
version = existing[0] if existing else asc.send('POST', 'appStoreVersions', {'data': {'type': 'appStoreVersions',
    'attributes': {'platform': 'IOS', 'versionString': VERSION},
    'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}}}})['data']
stale = [s for s in asc.get(f'apps/{APP}/reviewSubmissions?limit=10')['data']
         if s['attributes']['state'] in ('UNRESOLVED_ISSUES', 'WAITING_FOR_REVIEW') and s['attributes']['submittedDate']]
for sub in stale:
    asc.send('PATCH', f"reviewSubmissions/{sub['id']}", {'data': {'type': 'reviewSubmissions', 'id': sub['id'], 'attributes': {'canceled': True}}})
    print('  cancelling submission', sub['id'][:8])
for sub in stale:
    for _ in range(40):
        if asc.get(f"reviewSubmissions/{sub['id']}")['data']['attributes']['state'] == 'COMPLETE': break
        time.sleep(15)
# The listing: what each locale's description, keywords, promotional text and What's New say,
# and the English name and subtitle (owner, 2026-11-30).
for loc in asc.get(f"appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50")['data']:
    want = LISTING.get(loc['attributes']['locale'])
    if not want: continue
    attrs = {k: want[k] for k in ('description', 'keywords', 'promotionalText', 'whatsNew')}
    asc.send('PATCH', f"appStoreVersionLocalizations/{loc['id']}", {'data': {'type': 'appStoreVersionLocalizations', 'id': loc['id'], 'attributes': attrs}})
print('  listing text set in', len(LISTING), 'locales')
infos = [i for i in asc.get(f'apps/{APP}/appInfos')['data'] if (i['attributes'].get('appStoreState') or i['attributes'].get('state')) != 'READY_FOR_SALE']
assert infos, 'no editable app info: the new version should have made one'
for loc in asc.get(f"appInfos/{infos[0]['id']}/appInfoLocalizations")['data']:
    want = LISTING.get(loc['attributes']['locale'], {})
    attrs = {k: want[k] for k in ('name', 'subtitle') if k in want}
    if attrs:
        asc.send('PATCH', f"appInfoLocalizations/{loc['id']}", {'data': {'type': 'appInfoLocalizations', 'id': loc['id'], 'attributes': attrs}})
        print('  name and subtitle set', loc['attributes']['locale'])
NOTES = f"""Unbubble exports a one-to-one conversation from Messages into a PDF or CSV, or the user's notes from Notes into Markdown, PDF or CSV, on the device. There is no account, no server and no login.

Apple only lets Shortcuts read Messages and Notes, so the app uses two Shortcuts:
- Messages: Unbubble Export 5, {MESSAGES_LINK}
- Notes (new in 1.3): Unbubble Notes Export 2, {NOTES_LINK}

To test Messages:
1. Use a device with Messages conversations on it, on iOS 26 or later. The Simulator's Messages has no real data.
2. With Messages chosen at the top, tap Start export. The first time, iOS opens the Shortcut, Unbubble Export 5: tap Add Shortcut and return to Unbubble.
3. Tap Always Allow when iOS asks, pick a conversation, and stay in Unbubble. Shortcuts may appear briefly when it restarts itself.
4. Tap Finish with these messages at any point, or let it finish, then choose PDF or CSV.

To test Notes:
1. Use a device with a few notes in the Notes app.
2. Choose Notes at the top, then tap Start notes export. The first time, iOS opens Unbubble Notes Export 2: tap Add Shortcut and return to Unbubble.
3. Tap Start notes export again if needed, and tap Always Allow when iOS asks. Shortcuts sends the notes newest first and returns to Unbubble when it is done. Stop and use the notes that arrived ends it early.
4. Choose Markdown (a zip of .md files in folders), PDF or CSV.

Both Shortcuts talk only to the app, over the device's loopback address 127.0.0.1 (ports 47821 and 47822), and no message or note leaves the device. (The Notes Shortcut can also be started from the developer's Notes web page, where the user sends notes to that web service by their own choice; the app never starts it that way.) The app uses a continued processing background task so it can answer the Shortcut while Shortcuts is on screen. The user starts it by tapping Start export, and iOS shows its progress.

The card on the last Messages screen links to The Grey Mirror on the App Store, our other app."""
detail = asc.get(f"appStoreVersions/{version['id']}/appStoreReviewDetail")['data']
asc.send('PATCH', f"appStoreReviewDetails/{detail['id']}", {'data': {'type': 'appStoreReviewDetails', 'id': detail['id'], 'attributes': {'notes': NOTES[:3990]}}})
assert NOTES_LINK in asc.get(f"appStoreReviewDetails/{detail['id']}")['data']['attributes']['notes'], 'review notes lack the Notes Shortcut link'
print('  review notes set')
print('  version', VERSION, version['id'][:8], 'ready')
asc.send('PATCH', f"appStoreVersions/{version['id']}/relationships/build", {'data': {'type': 'builds', 'id': build_id}})
print('  attached build', build_no, 'to', VERSION)
if mode == '1':
    print('  PREPARED — version', VERSION, 'has build', build_no, 'attached; run again without a flag to submit')
    raise SystemExit(0)
drafts = [s for s in asc.get(f'apps/{APP}/reviewSubmissions?limit=10')['data']
          if s['attributes']['state'] == 'READY_FOR_REVIEW' and not s['attributes']['submittedDate']]
sub = drafts[0] if drafts else asc.send('POST', 'reviewSubmissions', {'data': {'type': 'reviewSubmissions', 'attributes': {'platform': 'IOS'},
      'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}}}})['data']
try:
    asc.send('POST', 'reviewSubmissionItems', {'data': {'type': 'reviewSubmissionItems',
        'relationships': {'reviewSubmission': {'data': {'type': 'reviewSubmissions', 'id': sub['id']}},
                          'appStoreVersion': {'data': {'type': 'appStoreVersions', 'id': version['id']}}}}})
except RuntimeError as error:
    if 'ALREADY' not in str(error).upper() and 'ANOTHER_SUBMISSION' not in str(error).upper(): raise
print('  items in submission:', len(asc.get(f"reviewSubmissions/{sub['id']}/items")['data']))
asc.send('PATCH', f"reviewSubmissions/{sub['id']}", {'data': {'type': 'reviewSubmissions', 'id': sub['id'], 'attributes': {'submitted': True}}})
print('  SUBMITTED', sub['id'])
PY
