#!/bin/zsh
# Runs ConsoleUITests against the mock RFB server on 127.0.0.1:5959 and verifies the event log with verify_console.py.
# Usage:  Tools/mock-rfb-server/run_console_test.sh [simulator UDID]
set -euo pipefail
cd "$(dirname "$0")/../.."

UDID="${1:-$(xcrun simctl list devices available | grep -m1 'iPad' | grep -oE '[0-9A-F-]{36}')}"
LOG="$(mktemp -d)/events.jsonl"
DERIVED="${DERIVED_DATA:-/tmp/screon-ios-dd}"

python3 -I Tools/mock-rfb-server/server.py --port 5959 --log "$LOG" > /dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true; wait $SERVER 2>/dev/null || true' EXIT
sleep 1.5

(cd App && xcodegen generate > /dev/null && xcodebuild test \
  -project ScreonApp.xcodeproj -scheme ScreonApp \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO -only-testing:ScreonAppUITests/ConsoleUITests \
  2>&1 | grep -E 'error:|failed|passed|TEST (SUCCEEDED|FAILED)|Button,|Other,') || true

python3 -I Tools/mock-rfb-server/verify_console.py "$LOG"
