#!/bin/bash
# Start UsageBar at login and restart it if it crashes; choosing "Quit" in the panel is a clean exit and is not restarted.
set -euo pipefail
LABEL=io.github.chuan2024.usagebar
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$HOME/Applications/UsageBar.app/Contents/MacOS/UsageBar</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST
# MacBooks with a notch: new status items are placed leftmost by default and can end up hidden behind the notch.
# If no position has been saved yet, place it 150 pt from the right edge; positions you later set with ⌘-drag are kept.
defaults read "$LABEL" "NSStatusItem Preferred Position Item-0" >/dev/null 2>&1 \
  || defaults write "$LABEL" "NSStatusItem Preferred Position Item-0" -float 150
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
# bootout is asynchronous: bootstrapping before the old instance is fully unloaded fails with "5: Input/output error"
for _ in $(seq 1 20); do launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || break; sleep 0.25; done
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Loaded $LABEL"
