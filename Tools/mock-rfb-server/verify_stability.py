#!/usr/bin/env python3
"""Checks the log of StabilityUITests: the server went silent, the app came back by itself, control worked again and stayed.

Usage:  verify_stability.py events.jsonl     Exits 0 on a match.
"""
import json
import sys

LIMIT = 15  # seconds from the hang to the new connection: 5 to notice, 5 for an answer, then the reconnect

events = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
silent = next((i for i, e in enumerate(events) if e["type"] == "gone_silent"), None)
failures = []
if silent is None:
    failures.append("the server never went silent")
else:
    back = [e for e in events[silent:] if e["type"] == "connected"]
    if len(back) != 1:
        failures.append(f"expected one reconnect, saw {len(back)}")
    else:
        wait = back[0]["t"] - events[silent]["t"]
        print(f"reconnected {wait:.1f} s after the hang")
        if wait > LIMIT:
            failures.append(f"took longer than {LIMIT} s")
        later = [e["t"] for e in events[events.index(back[0]):] if e["type"] == "pointer"]
        print(f"{len(later)} mouse events after that, over {(later[-1] - later[0]) if later else 0:.0f} s")
        if len(later) < 10:
            failures.append("control did not come back")
for failure in failures:
    print("FAIL:", failure)
print("STABILITY: ALL MATCH" if not failures else "STABILITY: FAILED")
sys.exit(1 if failures else 0)
