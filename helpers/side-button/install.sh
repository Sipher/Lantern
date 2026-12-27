#!/bin/zsh
# Builds the side button helper and starts it at login. Usage: install.sh [--remove]
set -euo pipefail
cd "${0:A:h}"
ID=local.lantern.sidebutton
DIR="$HOME/Library/Application Support/Lantern/helpers"
PLIST="$HOME/Library/LaunchAgents/$ID.plist"
LOG="$HOME/Library/Application Support/Lantern/logs/side-button.log"
stop() { launchctl bootout "gui/$UID/$ID" 2>/dev/null || true; }
if [[ "${1:-}" == --remove ]]; then stop; rm -f "$PLIST" "$DIR/side-button"; echo removed; exit 0; fi
mkdir -p "$DIR" "${LOG:h}" "${PLIST:h}"
taskpolicy -b swiftc -O main.swift -o "$DIR/side-button.new"
"$DIR/side-button.new" --check
stop
mv -f "$DIR/side-button.new" "$DIR/side-button"
cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$ID</string>
  <key>ProgramArguments</key><array><string>$DIR/side-button</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
P
plutil -lint -s "$PLIST"
for i in 1 2 3; do launchctl bootstrap "gui/$UID" "$PLIST" 2>/dev/null && break; sleep 1; done
sleep 2
launchctl print "gui/$UID/$ID" | grep -E '^\s*(state|pid|last exit code) ='
