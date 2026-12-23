"""The App Store Connect side of a release: submit-1.3.2.sh runs it.

  release.py <preflight|has-build|upload|prepare|submit> <version> <build> <notes link> <messages link> <replace 0|1>

preflight leaves 10 when this very build is already with App Review. Nothing is written before
every check that can be made has passed, and what was written is read back.
"""
import hashlib, json, os, sys, time, urllib.request
sys.path.insert(0, os.path.expanduser('~/.appstoreconnect'))
import asc

MODE, VERSION, BUILD, NOTES_LINK, MESSAGES_LINK, REPLACE = sys.argv[1:7]
APP = '6829522001'  # asc.APP_ID is Grey Mirror
EDITABLE = {'PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED', 'METADATA_REJECTED', 'INVALID_BINARY', 'READY_FOR_REVIEW'}
WITH_APPLE = {'WAITING_FOR_REVIEW', 'IN_REVIEW'}


def one(items, what):
    if len(items) != 1: raise SystemExit(f'expected one {what}, found {len(items)}: {items}')
    return items[0]


def builds():
    return asc.get(f'builds?filter[app]={APP}&filter[version]={BUILD}&filter[preReleaseVersion.version]={VERSION}'
                   '&filter[preReleaseVersion.platform]=IOS&fields[builds]=version,processingState')['data']


def find_version():
    found = [v for v in asc.get(f'apps/{APP}/appStoreVersions?limit=20')['data'] if v['attributes']['versionString'] == VERSION]
    return found[0] if found else None


def attached(version):
    data = asc.get(f"appStoreVersions/{version['id']}/build").get('data')
    return data['attributes']['version'] if data else None


def submissions():
    return asc.get(f'apps/{APP}/reviewSubmissions?filter[platform]=IOS&limit=50')['data']


def versions_in(submission):
    items = asc.get(f"reviewSubmissions/{submission['id']}/items?include=appStoreVersion&limit=50")
    ids = [(i['relationships'].get('appStoreVersion', {}).get('data') or {}).get('id') for i in items['data']]
    return ids


if MODE == 'has-build':
    raise SystemExit(0 if builds() else 1)

if MODE == 'preflight':
    version = find_version()
    state = version['attributes']['appVersionState'] if version else None
    print('  version', VERSION, 'is', state)
    if state in WITH_APPLE and attached(version) == BUILD:
        print('  build', BUILD, 'is already with App Review: nothing to do'); raise SystemExit(10)
    waiting = [s for s in submissions() if s['attributes']['state'] in ('WAITING_FOR_REVIEW', 'IN_REVIEW', 'UNRESOLVED_ISSUES', 'CANCELING')]
    if waiting and REPLACE != '1': raise SystemExit(f"a submission is open ({waiting[0]['attributes']['state']}): use --submit --replace to take it back")
    if state and state not in EDITABLE and not waiting: raise SystemExit(f'{VERSION} is {state}, which cannot be edited')
    raise SystemExit(0)

LISTING = json.load(open('dev/listing-1.3.2.json'))
for turn in range(60):
    found = builds()
    state = one(found, 'build')['attributes']['processingState'] if found else 'NOT_YET'
    print('  build', BUILD, state, flush=True)
    if state == 'VALID': break
    if state in ('FAILED', 'INVALID'): raise SystemExit('build processing failed')
    time.sleep(45)
else: raise SystemExit('the build never became VALID')
build_id = found[0]['id']
if MODE == 'upload':
    print('  UPLOADED: build', BUILD, 'is processed, the listing is untouched'); raise SystemExit(0)

# Every check before the first write.
SHOTS = os.environ['SHOTS']
manifest = json.load(open(os.path.join(SHOTS, 'manifest.json')))
KINDS = {'APP_IPHONE_67': 'iphone', 'APP_IPAD_PRO_3GEN_129': 'ipad'}
for name, md5 in (pair for kind in KINDS.values() for pair in manifest[kind]):
    assert hashlib.md5(open(os.path.join(SHOTS, name), 'rb').read()).hexdigest() == md5, f'{name} is not the one composed'
assert len(manifest['iphone']) == 8 and len(manifest['ipad']) == 4, 'screenshot count'

if REPLACE == '1' and MODE == 'submit':
    for sub in submissions():
        if sub['attributes']['state'] in ('WAITING_FOR_REVIEW', 'UNRESOLVED_ISSUES'):
            asc.send('PATCH', f"reviewSubmissions/{sub['id']}", {'data': {'type': 'reviewSubmissions', 'id': sub['id'], 'attributes': {'canceled': True}}})
            print('  taking back submission', sub['id'][:8])
    for _ in range(40):
        if not [s for s in submissions() if s['attributes']['state'] in ('CANCELING', 'WAITING_FOR_REVIEW', 'UNRESOLVED_ISSUES')]: break
        time.sleep(15)
    else: raise SystemExit('the submission is still being cancelled: run again later')

version = find_version() or asc.send('POST', 'appStoreVersions', {'data': {'type': 'appStoreVersions',
    'attributes': {'platform': 'IOS', 'versionString': VERSION, 'releaseType': 'MANUAL'},
    'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}}}})['data']
assert version['attributes']['appVersionState'] in EDITABLE, version['attributes']
info = one([i for i in asc.get(f'apps/{APP}/appInfos')['data'] if i['attributes']['state'] in EDITABLE], 'editable app info')
locs = asc.get(f"appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50")['data']
names = asc.get(f"appInfos/{info['id']}/appInfoLocalizations?limit=50")['data']
for held in (locs, names): assert {l['attributes']['locale'] for l in held} == set(LISTING), 'the listing and the record differ in locales'
english = one([l['id'] for l in locs if l['attributes']['locale'] == 'en-US'], 'en-US listing')
for loc in locs:
    if loc['id'] != english and asc.get(f"appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")['data']:
        raise SystemExit(f"{loc['attributes']['locale']} has screenshots of its own, which would stay the old ones")

# The listing, every locale: the version's own text, then the subtitle on the app's record.
FIELDS = ('keywords', 'promotionalText', 'description', 'whatsNew')
for loc in locs:
    want = LISTING[loc['attributes']['locale']]
    asc.send('PATCH', f"appStoreVersionLocalizations/{loc['id']}", {'data': {'type': 'appStoreVersionLocalizations', 'id': loc['id'],
             'attributes': {k: want[k] for k in FIELDS}}})
for loc in names:
    asc.send('PATCH', f"appInfoLocalizations/{loc['id']}", {'data': {'type': 'appInfoLocalizations', 'id': loc['id'],
             'attributes': {'subtitle': LISTING[loc['attributes']['locale']]['subtitle']}}})
for loc in asc.get(f"appStoreVersions/{version['id']}/appStoreVersionLocalizations?limit=50")['data']:
    for k in FIELDS: assert (loc['attributes'][k] or '').strip() == LISTING[loc['attributes']['locale']][k].strip(), (loc['attributes']['locale'], k)
for loc in asc.get(f"appInfos/{info['id']}/appInfoLocalizations?limit=50")['data']:
    assert loc['attributes']['subtitle'] == LISTING[loc['attributes']['locale']]['subtitle'], loc['attributes']
print('  listing and subtitles set and read back in', len(LISTING), 'locales')

# Screenshots, en-US: every other locale falls back to them. A set that already holds these, whole, is left alone.
sets = {s['attributes']['screenshotDisplayType']: s['id'] for s in asc.get(f'appStoreVersionLocalizations/{english}/appScreenshotSets')['data']}
if set(sets) - set(KINDS): raise SystemExit(f'screenshot sets nobody asked for: {set(sets) - set(KINDS)}')
for kind, key in KINDS.items():
    want = manifest[key]
    if kind not in sets:
        sets[kind] = asc.send('POST', 'appScreenshotSets', {'data': {'type': 'appScreenshotSets', 'attributes': {'screenshotDisplayType': kind},
            'relationships': {'appStoreVersionLocalization': {'data': {'type': 'appStoreVersionLocalizations', 'id': english}}}}})['data']['id']
    path = f'appScreenshotSets/{sets[kind]}/appScreenshots?limit=20'
    def held(): return [(s['attributes']['fileName'], s['attributes']['sourceFileChecksum'], (s['attributes']['assetDeliveryState'] or {}).get('state')) for s in asc.get(path)['data']]
    whole = [(name, md5, 'COMPLETE') for name, md5 in want]
    if held() != whole:
        for old in asc.get(path)['data']: asc.send('DELETE', f"appScreenshots/{old['id']}")
        ids = []
        for name, md5 in want:
            data = open(os.path.join(SHOTS, name), 'rb').read()
            res = asc.send('POST', 'appScreenshots', {'data': {'type': 'appScreenshots', 'attributes': {'fileName': name, 'fileSize': len(data)},
                'relationships': {'appScreenshotSet': {'data': {'type': 'appScreenshotSets', 'id': sets[kind]}}}}})['data']
            for op in res['attributes']['uploadOperations']:
                urllib.request.urlopen(urllib.request.Request(op['url'], data=data[op['offset']:op['offset'] + op['length']], method=op['method'],
                                                              headers={h['name']: h['value'] for h in op['requestHeaders']})).read()
            asc.send('PATCH', f"appScreenshots/{res['id']}", {'data': {'type': 'appScreenshots', 'id': res['id'], 'attributes': {'uploaded': True, 'sourceFileChecksum': md5}}})
            ids.append(res['id'])
        asc.send('PATCH', f'appScreenshotSets/{sets[kind]}/relationships/appScreenshots', {'data': [{'type': 'appScreenshots', 'id': i} for i in ids]})
    for _ in range(50):
        now = held()
        if now == whole: break
        if any(state == 'FAILED' for *_, state in now): raise SystemExit(f'{kind}: a screenshot failed, run again: {now}')
        time.sleep(6)
    else: raise SystemExit(f'{kind}: not in place: {now}')
    print('  ', kind, len(now), 'screenshots in place, in order')

NOTES = f"""Unbubble exports a one-to-one conversation from Messages into a PDF or CSV, or the user's notes from Notes into Markdown, PDF or CSV, on the device. There is no account, no server and no login.

Apple only lets Shortcuts read Messages and Notes, so the app uses two Shortcuts:
- Messages: Unbubble Export 5, {MESSAGES_LINK}
- Notes: Unbubble Notes Export 2, {NOTES_LINK}

To test Messages:
1. Use a device with Messages conversations on it, on iOS 26 or later. The Simulator's Messages has no real data.
2. With Messages chosen at the top, tap Start export. The first time, iOS opens the Shortcut, Unbubble Export 5: tap Add Shortcut and return to Unbubble.
3. Tap Always Allow when iOS asks, pick a conversation, and stay in Unbubble. Shortcuts may appear briefly when it restarts itself.
4. Tap Finish with these (and the number so far) at any point, or let it finish, then choose PDF or CSV.

To test Notes:
1. Use a device with a few notes in the Notes app, and turn on Settings > Apps > Shortcuts > Advanced > Allow Sharing Large Amounts of Data: iOS stops a Shortcut that reads more than a few notes without it.
2. Choose Notes at the top, then tap Start notes export. The first time, iOS opens Unbubble Notes Export 2: tap Add Shortcut and return to Unbubble.
3. Tap Start notes export again if needed, and tap Always Allow when iOS asks. Shortcuts sends the notes newest first and returns to Unbubble when it is done. Stop and use the (number) that arrived ends it early.
4. Choose Markdown (a zip of .md files in folders), PDF or CSV.

Both Shortcuts talk only to the app, over the device's loopback address 127.0.0.1 (ports 47821 and 47822), and no message or note leaves the device. (The Notes Shortcut can also be started from the developer's Notes web page, where the user sends notes to that web service by their own choice; the app never starts it that way.) The app uses a continued processing background task so it can answer the Shortcut while Shortcuts is on screen. The user starts it by tapping Start export or Start notes export, and iOS shows its progress.

The cards on the last Messages screen link to our other apps: The Grey Mirror, Textimony and Lect."""
assert len(NOTES) <= 4000, len(NOTES)
detail = asc.get(f"appStoreVersions/{version['id']}/appStoreReviewDetail")['data']
asc.send('PATCH', f"appStoreReviewDetails/{detail['id']}", {'data': {'type': 'appStoreReviewDetails', 'id': detail['id'], 'attributes': {'notes': NOTES}}})
assert asc.get(f"appStoreReviewDetails/{detail['id']}")['data']['attributes']['notes'].strip() == NOTES.strip(), 'review notes'
asc.send('PATCH', f"appStoreVersions/{version['id']}/relationships/build", {'data': {'type': 'builds', 'id': build_id}})
assert attached(version) == BUILD, 'the build is not attached'
print('  review notes set, build', BUILD, 'attached to', VERSION)
if MODE == 'prepare':
    print('  PREPARED: run again with --submit to send it to review'); raise SystemExit(0)

drafts = [s for s in submissions() if s['attributes']['state'] == 'READY_FOR_REVIEW' and not s['attributes']['submittedDate']]
holding = {s['id']: versions_in(s) for s in drafts}
sub = next((i for i, held_ in holding.items() if version['id'] in held_), None) or next((i for i, held_ in holding.items() if not held_), None)
if not sub:
    sub = asc.send('POST', 'reviewSubmissions', {'data': {'type': 'reviewSubmissions', 'attributes': {'platform': 'IOS'},
                   'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}}}})['data']['id']
if version['id'] not in holding.get(sub, []):
    asc.send('POST', 'reviewSubmissionItems', {'data': {'type': 'reviewSubmissionItems',
        'relationships': {'reviewSubmission': {'data': {'type': 'reviewSubmissions', 'id': sub}}, 'appStoreVersion': {'data': {'type': 'appStoreVersions', 'id': version['id']}}}}})
inside = versions_in({'id': sub})
assert inside == [version['id']], f'the submission holds something else: {inside}'
asc.send('PATCH', f'reviewSubmissions/{sub}', {'data': {'type': 'reviewSubmissions', 'id': sub, 'attributes': {'submitted': True}}})
for _ in range(20):
    state = find_version()['attributes']['appVersionState']
    if state in WITH_APPLE: break
    time.sleep(6)
else: raise SystemExit(f'submitted, but the version still says {state}')
print('  SUBMITTED', sub, '-', VERSION, f'({BUILD}) is', state)
