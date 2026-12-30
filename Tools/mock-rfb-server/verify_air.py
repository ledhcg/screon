#!/usr/bin/env python3
"""Checks what the mock server received from AirPointerUITests: aim without a button, one click in place, one drag.

Usage:  verify_air.py events.jsonl
"""
import json
import sys

pointers = [e for e in map(json.loads, filter(str.strip, open(sys.argv[1]))) if e["type"] == "pointer"]
print(f"Received {len(pointers)} mouse events")
failures = 0


def check(name, condition):
    global failures
    print(f"  {'PASS' if condition else 'FAIL'} {name}")
    failures += not condition


# Runs of events with the same buttons: [buttons, events].
runs = []
for event in pointers:
    if not runs or runs[-1][0] != event["buttons"]:
        runs.append([event["buttons"], []])
    runs[-1][1].append(event)

check("released, pressed, released, pressed, released", [r[0] for r in runs] == [0, 1, 0, 1, 0])
if not failures:
    aim, click, _, drag, end = (r[1] for r in runs)
    xs = [e["x"] for e in aim]
    check("aiming moves right only", len(aim) > 5 and xs == sorted(xs) and xs[-1] - xs[0] > 10 and len({e["y"] for e in aim}) == 1)
    check("aiming starts near the middle", abs(aim[0]["x"] - 400) < 40 and abs(aim[0]["y"] - 300) < 5)
    check("the click is at the pointer, not under the finger", {(e["x"], e["y"]) for e in click} == {(aim[-1]["x"], aim[-1]["y"])})
    check("the drag moves right with the button held", len(drag) > 5 and drag[-1]["x"] - drag[0]["x"] > 10)
    check("the drop is where the drag ended", (end[0]["x"], end[0]["y"]) == (drag[-1]["x"], drag[-1]["y"]))
print("ALL MATCH" if not failures else "MISMATCH")
sys.exit(bool(failures))
