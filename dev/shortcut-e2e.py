#!/usr/bin/env python3
"""Plays Unbubble Export 5 against the app's receiver in the Simulator, Recent chats first.

The Simulator's Messages app has no real conversations, so Find Message returns nothing
there. This stands in for the Shortcut request by request, as Shortcut/build-export-5.py
builds it: Recent chats reads the last 2 days (up to 400) and 30 days (up to 500) of a
fixture phone and posts their conversation names and dates to /chats; the reader picks the
chat from the list the app answers; the run begins with that name only (no recipients, no
last activity); every window the app asks for is answered as Find Message would (date after
WF, before WT, at most 500, every chat's messages); a hop restarts the run by name; and
/finalize ends it. Then it reads the app's own export back out of its container and checks
it holds exactly the chosen chat.

  python3 dev/shortcut-e2e.py <simulator udid>     (the Debug build installed on it)

Scenarios: the chat picked from a list built from capped reads taken from the newest end,
the same from the oldest end (Apple does not honour the sort order), a chat named by a
phone number, and a group chat picked from the list (refused by its senders).
"""
import datetime as dt, json, os, random, subprocess, sys, time, urllib.request

SIM = sys.argv[1]
BID = 'me.justlay.unbubble'
API = 'http://127.0.0.1:47821/v1'
SEP = '␞'
CHAT, ME = 'Alex Rivera', 'Jordan Rivera'
PHONE = '+1 (555) 010-2000'
GROUP = 'Sam, Alex & Riley'
LOCAL = dt.datetime.now().astimezone().tzinfo
NOW = dt.datetime.now(LOCAL).replace(microsecond=0)


def iso(t): return t.astimezone(LOCAL).isoformat(timespec='seconds')
def wall(s): return dt.datetime.strptime(s, '%Y-%m-%d %H:%M:%S').replace(tzinfo=LOCAL)


def phone():
    """Eight months: the chosen chat (quiet for the last week), a parent, a number, a busy group."""
    random.seed(7)
    msgs = []
    start = NOW - dt.timedelta(days=240)
    for d in range(240):
        base = start + dt.timedelta(days=d)
        at = lambda: base + dt.timedelta(seconds=random.randint(0, 80000))
        if d < 233:
            for k in range(3):
                msgs.append((at(), ME if k % 2 else CHAT, f'chat {d}.{k}', CHAT))
        msgs.append((at(), 'Mom', 'call me', 'Mom'))
        if d % 4 == 0:
            t = at()
            msgs.append((t, PHONE, 'your table is ready', PHONE))
            msgs.append((t + dt.timedelta(minutes=1), ME, 'thanks', PHONE))
        for k in range(12):
            msgs.append((at(), ['Sam', 'Alex', 'Riley', ME][k % 4], f'group {d}.{k}', GROUP))
    msgs.sort(key=lambda m: m[0])
    return msgs


def find(msgs, after, before, limit, end='latest'):
    hits = [m for m in msgs if after < m[0] < before]
    return hits[-limit:] if end == 'latest' else hits[:limit]


def post(token, path, body):
    req = urllib.request.Request(f'{API}/{path}', data=json.dumps(body).encode(), method='POST',
                                 headers={'Content-Type': 'application/json', 'X-Unbubble-Token': token})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read() or b'{}')


def simctl(*args, check=False):
    return subprocess.run(['xcrun', 'simctl', *args], capture_output=True, text=True, check=check).stdout.strip()


def fresh_app(token):
    simctl('terminate', SIM, BID)
    time.sleep(1)
    data = simctl('get_app_container', SIM, BID, 'data', check=True)
    subprocess.run(['rm', '-rf', os.path.join(data, 'Library', 'Application Support', 'export')], check=True)
    simctl('launch', SIM, BID, '-ub-token', token, check=True)
    for _ in range(60):
        try:
            post('wrong-token', 'chats', {})
            return data
        except Exception:
            time.sleep(0.5)
    raise SystemExit('the receiver never answered on 47821')


def fields(chat, extra=None):
    """Every field of the run's one network action, as Export 5 sends them on a Recent pick."""
    body = {'conversationName': chat, 'recipients': '', 'recipientCount': '0', 'shortcutVersion': '5', 'lastActive': '',
            'n': '0', 'bs': '', 'be': '', 't': '', 's': '', 'b': '', 'ty': '', 'c': ''}
    body.update(extra or {})
    return body


def run(name, msgs, pick, end='latest'):
    token = f'e2e-{name}-{int(time.time())}'
    data = fresh_app(token)
    read = lambda days, limit: find(msgs, NOW - dt.timedelta(days=days), NOW + dt.timedelta(seconds=1), limit, end)
    two, thirty = read(2, 400), read(30, 500)
    recent = post(token, 'chats', {'n2': SEP.join(m[3] for m in two), 'd2': SEP.join(iso(m[0]) for m in two),
                                   'n30': SEP.join(m[3] for m in thirty), 'd30': SEP.join(iso(m[0]) for m in thirty),
                                   'shortcutVersion': '5'})
    names = recent.get('list', '').split('\n')
    assert recent.get('count') == len(names), recent
    assert pick in names, f'{pick!r} is not in Recent chats: {names}'
    assert len(set(names)) == len(names), names
    reply = post(token, 'begin', fields(pick))
    windows = restarts = 0
    while True:
        nxt = reply.get('next')
        if nxt != 'batch':
            done = post(token, 'finalize', fields(pick))
            break
        if reply.get('hop') == 1:
            restarts += 1
            reply = post(token, 'begin', fields(pick))
            continue
        wf, wt = wall(reply['wf']), wall(reply['wt'])
        found = find(msgs, wf, wt, 500)
        reply = post(token, 'batch', fields(pick, {
            'n': str(len(found)), 'bs': iso(wf), 'be': iso(wt),
            't': SEP.join(iso(m[0]) for m in found), 's': SEP.join(m[1] for m in found),
            'b': SEP.join(m[2] for m in found), 'ty': SEP.join('Message' for _ in found), 'c': SEP.join(m[3] for m in found)}))
        windows += 1
        assert windows < 3000, 'runaway'
    time.sleep(1)
    folder = os.path.join(data, 'Library', 'Application Support', 'export')
    kept = [json.loads(line) for line in open(os.path.join(folder, 'messages.jsonl'))] if os.path.exists(os.path.join(folder, 'messages.jsonl')) else []
    progress = json.load(open(os.path.join(folder, 'progress.json'))) if os.path.exists(os.path.join(folder, 'progress.json')) else {}
    return names, kept, progress, windows, restarts, done


def main():
    msgs = phone()
    chosen = [m for m in msgs if m[3] == CHAT]
    print(f'fixture: {len(msgs)} messages on the phone, {len(chosen)} in "{CHAT}"')
    results = []
    for end in ('latest', 'oldest'):
        names, kept, progress, windows, restarts, done = run(f'chat-{end}', msgs, CHAT, end)
        ok = (len(kept) == len(chosen) and sorted(k['text'] for k in kept) == sorted(m[2] for m in chosen)
              and progress.get('chat') == CHAT and progress.get('recipients') == [] and progress.get('finished') is True)
        results.append(ok)
        print(f'[{"PASS" if ok else "FAIL"}] {CHAT}, capped reads from the {end} end: list {names}; '
              f'{windows} windows, {restarts} self-restarts; kept {len(kept)} of {len(chosen)}; finalize -> {done}')
    phone_chosen = [m for m in msgs if m[3] == PHONE]
    names, kept, progress, windows, restarts, done = run('number', msgs, PHONE)
    ok = len(kept) == len(phone_chosen) and progress.get('chat') == PHONE
    results.append(ok)
    print(f'[{"PASS" if ok else "FAIL"}] {PHONE}: kept {len(kept)} of {len(phone_chosen)}; {windows} windows, {restarts} self-restarts')
    names, kept, progress, windows, restarts, done = run('group', msgs, GROUP)
    ok = len(kept) == 0 and windows <= 2
    results.append(ok)
    print(f'[{"PASS" if ok else "FAIL"}] {GROUP}: refused after {windows} window(s), kept {len(kept)}; finalize -> {done}')
    sys.exit(0 if all(results) else 1)


if __name__ == '__main__':
    main()
