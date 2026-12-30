#!/bin/zsh
# Air pointer end to end: mock RFB server (127.0.0.1:5979 only) + app in an iPhone simulator with made-up motion + log check.
#
# Usage:  Tools/mock-rfb-server/run_air_test.sh [simulator UDID] [derived data directory]
set -euo pipefail
cd "$(dirname "$0")/../.."

UDID="${1:-$(xcrun simctl list devices available | grep -m1 'iPhone' | grep -oE '[0-9A-F-]{36}')}"
DERIVED="${2:-build}"
LOG="$(mktemp -d)/events.jsonl"

python3 -I Tools/mock-rfb-server/server.py --port 5979 --log "$LOG" > /dev/null 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null || true; rm -rf "$(dirname "$LOG")"' EXIT
sleep 1.5

(cd App && xcodegen generate > /dev/null && xcodebuild test \
  -project ScreonApp.xcodeproj -scheme ScreonApp \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO -only-testing:ScreonAppUITests/AirPointerUITests 2>&1 | grep -E 'error:|TEST (SUCCEEDED|FAILED)')

python3 -I Tools/mock-rfb-server/verify_air.py "$LOG"
