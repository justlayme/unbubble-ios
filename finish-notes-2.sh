#!/bin/zsh
# Puts the owner's iCloud link of "Unbubble Notes Export 2" into the app, after checking the
# shared copy is the Shortcut as built (name, 28 actions, the loopback and web addresses, the
# stop check). Make the link on this Mac: Shortcuts > Unbubble Notes Export 2 > Share > Copy
# iCloud Link (open ~/unbubble-notes-shortcut/"Unbubble Notes Export 2.shortcut" first if it
# isn't in Shortcuts yet). Then:
#   ./finish-notes-2.sh https://www.icloud.com/shortcuts/<32 hex> [--dry-run|--upload|--prepare]
# With a second argument it goes on to ./submit-1.3.sh with it. Run it in Terminal on this Mac.
set -eu
cd "$(dirname "$0")"
LINK="${1:-}"; [[ $# -gt 0 ]] && shift
ID="${LINK##*/}"
[[ "$LINK" =~ '^https://www\.icloud\.com/shortcuts/[0-9a-f]{32}$' ]] || { echo "not an iCloud Shortcut link: $LINK"; exit 1; }
TMP=$(mktemp -d)
curl -sf "https://www.icloud.com/shortcuts/api/records/$ID" -o "$TMP/rec.json"
python3 - "$TMP" <<'PY'
import json, plistlib, sys, urllib.request, os
rec = json.load(open(os.path.join(sys.argv[1], "rec.json")))
name = rec["fields"]["name"]["value"]
assert name == "Unbubble Notes Export 2", f"that link is {name!r}, not Unbubble Notes Export 2"
A = plistlib.loads(urllib.request.urlopen(rec["fields"]["shortcut"]["value"]["downloadURL"]).read())["WFWorkflowActions"]
flat = json.dumps(A, default=str)
assert len(A) == 28, f"{len(A)} actions, the build has 28"
for want in ("http://127.0.0.1:47822", "https://api.unbubble.my", "/shortcut/notes/v1/note", "/shortcut/notes/v1/done", "com.apple.mobilenotes.NoteEntity", '"x1"'):
    assert want in flat, f"{want} is not in the shared copy"
print("iCloud copy checked:", name, len(A), "actions")
PY
sed -i "" "s#https://www.icloud.com/shortcuts/UNBUBBLE_NOTES_EXPORT_2_LINK#$LINK#" Sources/Engine/NotesEngine.swift
if grep -q UNBUBBLE_NOTES_EXPORT_2_LINK Sources/Engine/NotesEngine.swift; then echo "placeholder left"; exit 1; fi
grep -n "shortcutLink =" Sources/Engine/NotesEngine.swift
[[ $# -gt 0 ]] && exec ./submit-1.3.sh "$@"
exit 0
