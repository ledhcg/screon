#!/usr/bin/env python3
"""Checks the mock server's log after ConsoleUITests.

Asserts:
  1. Space (0x20) pressed and released (button A in WASD + Mouse).
  2. 'c' (0x63) pressed and released exactly once while held (no auto-repeat).
  3. The right stick moves the pointer away from the click made by touch before, and trigger R2 clicks where the stick left it.
  4. Escape (0xFF1B) pressed and released (Menu button).
  5. 'x' (0x78) pressed and released after switching to Arrow keys preset.
  6. Every key press is matched by exactly one release (no stuck keys), and no mouse button stays held.
Usage:  verify_console.py events.jsonl     Exits 0 on a match.
"""
import json
import sys

SPACE, KEY_C, KEY_X, ESCAPE = 0x20, 0x63, 0x78, 0xFF1B


def main():
    events = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
    keys = [(e["down"], e["keysym"]) for e in events if e["type"] == "key"]
    pointers = [e for e in events if e["type"] == "pointer"]
    failures = []

    def has_pair(keysym):
        return any(keys[i] == (True, keysym) and keys[i + 1] == (False, keysym) for i in range(len(keys) - 1))

    if not has_pair(SPACE):
        failures.append("Space↓ Space↑ (button A) not seen")

    c_events = [d for d, k in keys if k == KEY_C]
    if c_events != [True, False]:
        failures.append(f"'c' (held B) expected [True, False] with no auto-repeat, saw {c_events}")

    if not has_pair(ESCAPE):
        failures.append("Escape↓ Escape↑ (Menu) not seen")

    if not has_pair(KEY_X):
        failures.append("'x'↓ 'x'↑ (button B in Arrow keys preset) not seen")

    # Presses of the left button: the touch before Console Mode, then R2.
    presses = [i for i, e in enumerate(pointers) if e["buttons"] & 1 and (i == 0 or not pointers[i - 1]["buttons"] & 1)]
    if len(presses) != 2:
        failures.append(f"expected two left clicks (touch, trigger R2), saw {len(presses)}")
    else:
        def spot(event):
            return event["x"], event["y"]
        touch, trigger = (pointers[i] for i in presses)
        if spot(touch) == spot(trigger):
            failures.append(f"the right stick did not move the pointer: both clicks at {spot(touch)}")
        if spot(trigger) != spot(pointers[presses[1] - 1]):
            failures.append(f"R2 clicked at {spot(trigger)}, the pointer was at {spot(pointers[presses[1] - 1])}")
    if pointers and pointers[-1]["buttons"] != 0:
        failures.append(f"Stuck mouse buttons at end of log: {pointers[-1]['buttons']}")

    # Every key press must have exactly one matching release.
    held = {}
    for down, keysym in keys:
        held[keysym] = held.get(keysym, 0) + (1 if down else -1)
        if held[keysym] < 0:
            failures.append(f"Key {hex(keysym)} released without press")
        if held[keysym] > 1:
            failures.append(f"Key {hex(keysym)} pressed twice without release (auto-repeat or double press)")
    stuck = [hex(k) for k, n in held.items() if n != 0]
    if stuck:
        failures.append(f"Stuck keys (unbalanced press/release): {stuck}")

    print(f"key events: {len(keys)}, pointer events: {len(pointers)}")
    for failure in failures:
        print("FAIL:", failure)
    if not failures:
        print("CONSOLE: ALL MATCH")
    sys.exit(1 if failures else 0)


main()
