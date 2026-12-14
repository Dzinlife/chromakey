#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-focus.sh
label=local.chromakey.focus
domain="gui/$(id -u)"
target="$HOME/Applications/Chromakey Focus.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -e "$target" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$label" ]] || exit 1
fi
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
ditto 'build/Chromakey Focus.app' "$target"
codesign --verify --strict "$target"
python3 - "$agent" "$label" "$target" <<'PY'
import plistlib, sys
from pathlib import Path
agent, label, app = sys.argv[1:]
Path(agent).write_bytes(plistlib.dumps(dict(
    Label=label, ProgramArguments=[app + "/Contents/MacOS/VerificationCodeShortcut", "--background"],
    RunAtLoad=True, LimitLoadToSessionType="Aqua", ProcessType="Interactive")))
PY
plutil -lint "$agent"
launchctl bootstrap "$domain" "$agent"
sleep 1
launchctl print "$domain/$label" | grep -q 'state = running'
