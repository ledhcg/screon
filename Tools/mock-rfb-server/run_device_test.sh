#!/bin/zsh
# Runs UI tests on a real iPhone or iPad against the mock RFB server, then checks the events the server received.
# Never touches a real Mac: the mock server is the only RFB server involved. Because the device cannot reach the Mac's loopback,
# the mock server listens on this Mac's local-network address for the duration of each pass (fake picture, no authentication).
#
# Needs signing for the device (App/Signing.local.xcconfig) and the device unlocked, on the same Wi-Fi as this Mac.
#
# Usage:  Tools/mock-rfb-server/run_device_test.sh <device UDID> [this Mac's LAN address] [attachments directory]
set -euo pipefail
cd "$(dirname "$0")/../.."

UDID="${1:?device UDID (xcrun devicectl list devices)}"
HOST="${2:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1)}"
ATTACHMENTS="${3:-}"
DERIVED="$(mktemp -d)"
FAILED=0

(cd App && xcodegen generate > /dev/null)

# run_pass <verifier and args...> -- <UI test class>...: mock server on $HOST, run the classes on the device, verify the log.
run_pass() {
  local verify=()
  while [[ "$1" != "--" ]]; do verify+=("$1"); shift; done
  shift
  local log="$(mktemp -d)/events.jsonl"
  local result="$(mktemp -d)/result.xcresult"
  python3 -I Tools/mock-rfb-server/server.py --host "$HOST" --port 5959 --log "$log" > /dev/null 2>&1 &
  local server=$!
  sleep 1.5
  local only=()
  for name in "$@"; do only+=("-only-testing:ScreonAppUITests/$name"); done
  echo "== $* on $UDID (mock server $HOST:5959)"
  local output="$(mktemp -d)/xcodebuild.log"
  local tests=0
  # A failing XCTAssert must fail the run even when the server log alone looks right, so keep xcodebuild's exit status.
  TEST_RUNNER_RFB_TEST_HOST="$HOST" xcodebuild test \
    -project App/ScreonApp.xcodeproj -scheme ScreonApp -destination "platform=iOS,id=$UDID" \
    -derivedDataPath "$DERIVED" -allowProvisioningUpdates -resultBundlePath "$result" "${only[@]}" > "$output" 2>&1 || tests=$?
  grep -E 'error:|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)|RS_' "$output" || true
  kill $server 2>/dev/null || true
  wait $server 2>/dev/null || true
  if (( tests != 0 )); then
    echo "xcodebuild test failed (exit $tests); full log: $output"
    FAILED=1
  fi
  python3 -I "${verify[@]/__LOG__/$log}" || FAILED=1
  if [[ -n "$ATTACHMENTS" ]]; then
    mkdir -p "$ATTACHMENTS"
    xcrun xcresulttool export attachments --path "$result" --output-path "$ATTACHMENTS" > /dev/null 2>&1 || true
  fi
}

IDIOM=pad
[[ "$(xcrun devicectl device info details --device "$UDID" 2>/dev/null | grep -m1 -i 'deviceType\|productType')" == *iPhone* ]] && IDIOM=phone

run_pass Tools/mock-rfb-server/verify_input.py __LOG__ -- InputUITests
run_pass Tools/mock-rfb-server/verify_follow.py __LOG__ "$IDIOM" -- FollowAndDragUITests
run_pass Tools/mock-rfb-server/verify_sidebar.py __LOG__ -- SidebarUITests

rm -rf "$DERIVED"
exit $FAILED
