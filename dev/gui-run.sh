#!/bin/zsh
# Runs ./submit-1.3.sh (or finish-notes-2.sh) in this Mac's logged-in session, where the
# keychain signs (over SSH codesign fails with errSecInternalComponent). Usage:
#   dev/gui-run.sh submit-1.3.sh --dry-run
# Prints the run's output when it ends.
set -eu
cd "$(dirname "$0")/.."
W=/tmp/ub-notes-gui; mkdir -p $W; rm -f $W/exit $W/out.log
L=me.justlay.ubnotes
cat > $W/job.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$L</string>
<key>ProgramArguments</key><array><string>/bin/zsh</string><string>-lc</string>
<string>cd $PWD &amp;&amp; ./$* > $W/out.log 2>&amp;1; echo \$? > $W/exit</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PL
launchctl bootout gui/$(id -u)/$L 2>/dev/null || true
launchctl bootstrap gui/$(id -u) $W/job.plist
while [[ ! -f $W/exit ]]; do sleep 5; done
launchctl bootout gui/$(id -u)/$L 2>/dev/null || true
cat $W/out.log
echo "exit $(cat $W/exit)"
