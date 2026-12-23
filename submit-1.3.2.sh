#!/bin/zsh
# Unbubble iOS 1.3.2 build 23: shorter start bar, headings that wrap, small-phone fixes, far
# fewer writes while photos are saved, and a listing that leads with open source. The listing is
# dev/listing-1.3.2.json (subtitle, keywords, promotional text, description, What's New) and the
# screenshots are the PNGs in $SHOTS (u*.png iPhone, i*.png iPad). The marketing URL stays.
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
VERSION=1.3.2
BUILD=23
OUT=build/v132-b$BUILD
export SHOTS=${SHOTS:-$HOME/aso-final/unbubble-1.3.2}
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
ls "$SHOTS"/u*.png "$SHOTS"/i*.png >/dev/null || fail "no screenshots in $SHOTS"
[[ -f dev/listing-1.3.2.json ]] || fail "dev/listing-1.3.2.json is missing"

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
xcodebuild -exportArchive -archivePath "$OUT/Unbubble.xcarchive" -exportOptionsPlist dev/export.plist \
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
LISTING = json.load(open("dev/listing-1.3.2.json"))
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
# The listing, every locale: the version's own text, then the subtitle on the app's record.
FIELDS = ('keywords', 'promotionalText', 'description', 'whatsNew')
locs = asc.get(f"appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50")['data']
assert {l['attributes']['locale'] for l in locs} == set(LISTING), 'the listing and the record differ in locales'
for loc in locs:
    want = LISTING[loc['attributes']['locale']]
    asc.send('PATCH', f"appStoreVersionLocalizations/{loc['id']}", {'data': {'type': 'appStoreVersionLocalizations', 'id': loc['id'],
             'attributes': {k: want[k] for k in FIELDS}}})
info = next(i for i in asc.get(f'apps/{APP}/appInfos')['data'] if i['attributes']['state'] == 'PREPARE_FOR_SUBMISSION')
for loc in asc.get(f"appInfos/{info['id']}/appInfoLocalizations?limit=50")['data']:
    asc.send('PATCH', f"appInfoLocalizations/{loc['id']}", {'data': {'type': 'appInfoLocalizations', 'id': loc['id'],
             'attributes': {'subtitle': LISTING[loc['attributes']['locale']]['subtitle']}}})
# Read back: what App Store Connect holds is what was meant.
for loc in asc.get(f"appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50")['data']:
    for k in FIELDS: assert (loc['attributes'][k] or '').strip() == LISTING[loc['attributes']['locale']][k].strip(), (loc['attributes']['locale'], k)
for loc in asc.get(f"appInfos/{info['id']}/appInfoLocalizations?limit=50")['data']:
    assert loc['attributes']['subtitle'] == LISTING[loc['attributes']['locale']]['subtitle'], loc['attributes']
print('  listing and subtitles set and read back in', len(LISTING), 'locales')

# Screenshots, en-US (every other locale falls back to it). A set already holding these files is left alone.
import glob, hashlib, os, urllib.request
english = next(l['id'] for l in locs if l['attributes']['locale'] == 'en-US')
sets = {s['attributes']['screenshotDisplayType']: s['id'] for s in asc.get(f'appStoreVersionLocalizations/{english}/appScreenshotSets')['data']}
for kind, pattern in (('APP_IPHONE_67', 'u*.png'), ('APP_IPAD_PRO_3GEN_129', 'i*.png')):
    files = sorted(glob.glob(os.path.join(os.environ['SHOTS'], pattern)))
    sums = [hashlib.md5(open(f, 'rb').read()).hexdigest() for f in files]
    assert 1 <= len(files) <= 10, files
    if kind not in sets:
        sets[kind] = asc.send('POST', 'appScreenshotSets', {'data': {'type': 'appScreenshotSets', 'attributes': {'screenshotDisplayType': kind},
            'relationships': {'appStoreVersionLocalization': {'data': {'type': 'appStoreVersionLocalizations', 'id': english}}}}})['data']['id']
    path = f'appScreenshotSets/{sets[kind]}/appScreenshots?limit=20'
    if [s['attributes']['sourceFileChecksum'] for s in asc.get(path)['data']] != sums:
        for old in asc.get(path)['data']: asc.send('DELETE', f"appScreenshots/{old['id']}")
        for name, md5 in zip(files, sums):
            data = open(name, 'rb').read()
            res = asc.send('POST', 'appScreenshots', {'data': {'type': 'appScreenshots', 'attributes': {'fileName': os.path.basename(name), 'fileSize': len(data)},
                'relationships': {'appScreenshotSet': {'data': {'type': 'appScreenshotSets', 'id': sets[kind]}}}}})['data']
            for op in res['attributes']['uploadOperations']:
                urllib.request.urlopen(urllib.request.Request(op['url'], data=data[op['offset']:op['offset'] + op['length']], method=op['method'],
                                                              headers={h['name']: h['value'] for h in op['requestHeaders']})).read()
            asc.send('PATCH', f"appScreenshots/{res['id']}", {'data': {'type': 'appScreenshots', 'id': res['id'], 'attributes': {'uploaded': True, 'sourceFileChecksum': md5}}})
    for _ in range(40):
        shots = asc.get(path)['data']
        states = [s['attributes']['assetDeliveryState']['state'] for s in shots]
        if set(states) == {'COMPLETE'}: break
        assert 'FAILED' not in states, [s['attributes'] for s in shots]
        time.sleep(6)
    else: raise SystemExit(f'{kind}: screenshots never finished: {states}')
    assert [s['attributes']['fileName'] for s in shots] == [os.path.basename(f) for f in files], 'screenshot order'
    print('  ', kind, len(shots), 'screenshots in place')
NOTES = f"""Unbubble exports a one-to-one conversation from Messages into a PDF or CSV, or the user's notes from Notes into Markdown, PDF or CSV, on the device. There is no account, no server and no login.

Apple only lets Shortcuts read Messages and Notes, so the app uses two Shortcuts:
- Messages: Unbubble Export 5, {MESSAGES_LINK}
- Notes: Unbubble Notes Export 2, {NOTES_LINK}

To test Messages:
1. Use a device with Messages conversations on it, on iOS 26 or later. The Simulator's Messages has no real data.
2. With Messages chosen at the top, tap Start export. The first time, iOS opens the Shortcut, Unbubble Export 5: tap Add Shortcut and return to Unbubble.
3. Tap Always Allow when iOS asks, pick a conversation, and stay in Unbubble. Shortcuts may appear briefly when it restarts itself.
4. Tap Finish with these messages at any point, or let it finish, then choose PDF or CSV.

To test Notes:
1. Use a device with a few notes in the Notes app, and turn on Settings > Apps > Shortcuts > Advanced > Allow Sharing Large Amounts of Data: iOS stops a Shortcut that reads more than a few notes without it.
2. Choose Notes at the top, then tap Start notes export. The first time, iOS opens Unbubble Notes Export 2: tap Add Shortcut and return to Unbubble.
3. Tap Start notes export again if needed, and tap Always Allow when iOS asks. Shortcuts sends the notes newest first and returns to Unbubble when it is done. Stop and use the notes that arrived ends it early.
4. Choose Markdown (a zip of .md files in folders), PDF or CSV.

Both Shortcuts talk only to the app, over the device's loopback address 127.0.0.1 (ports 47821 and 47822), and no message or note leaves the device. (The Notes Shortcut can also be started from the developer's Notes web page, where the user sends notes to that web service by their own choice; the app never starts it that way.) The app uses a continued processing background task so it can answer the Shortcut while Shortcuts is on screen. The user starts it by tapping Start export, and iOS shows its progress.

The cards on the last Messages screen link to our other apps: The Grey Mirror, Textimony and Lect."""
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
