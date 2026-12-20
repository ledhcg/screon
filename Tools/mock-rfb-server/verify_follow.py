#!/usr/bin/env python3
"""Checks what the mock RFB server received during FollowAndDragUITests.

One connection per test, in test-name order: 1 device defaults, 2 drag lock + Hold, 3 edge auto-scroll, 4 keyboard avoidance,
5 tap-then-drag (trackpad). The log is split at each "connected" event.

Usage:  verify_follow.py events.jsonl [pad|phone]
Exits 0 if every expectation matches.
"""
import json
import sys

TOLERANCE = 6  # Mac pixels
LEFT_ARROW = 0xFF51


def load(path):
    return [json.loads(line) for line in open(path) if line.strip()]


def sessions(events):
    result = []
    for event in events:
        if event["type"] == "connected":
            result.append([])
        elif result:
            result[-1].append(event)
    return result


def near(event, x, y):
    return abs(event["x"] - x) <= TOLERANCE and abs(event["y"] - y) <= TOLERANCE


def clicks(pointers):
    """Indexes i where pointers[i:i+3] is release-press-release (left button) at one position."""
    return [i for i in range(len(pointers) - 2)
            if pointers[i]["buttons"] == 0 and pointers[i + 1]["buttons"] == 1 and pointers[i + 2]["buttons"] == 0
            and pointers[i]["x"] == pointers[i + 1]["x"] == pointers[i + 2]["x"]
            and pointers[i]["y"] == pointers[i + 1]["y"] == pointers[i + 2]["y"]]


def main():
    device = sys.argv[2] if len(sys.argv) > 2 else "pad"
    all_sessions = sessions(load(sys.argv[1]))
    failures = []

    def check(name, condition, detail=""):
        print(f"  {'PASS' if condition else 'FAIL'} {name}{(': ' + detail) if detail and not condition else ''}")
        if not condition:
            failures.append(name)

    check("five connections (one per test)", len(all_sessions) >= 5, f"got {len(all_sessions)}")
    if len(all_sessions) < 5:
        sys.exit(1)
    s1, s2, s3, s4, s5 = all_sessions[-5:]
    ptr = lambda s: [e for e in s if e["type"] == "pointer"]
    keys = lambda s: [e for e in s if e["type"] == "key"]

    # 1. Defaults: on iPad direct touch clicks where the finger lands.
    if device == "pad":
        p = ptr(s1)
        check("1 iPad default is direct touch: tap clicks at (100,100)", any(near(p[i + 1], 100, 100) for i in clicks(p)),
              f"{p[-3:]}")

    # 2. Drag lock: click at (100,100); press there; moves held; tap drops at (500,400).
    p = ptr(s2)
    first = next((i for i in clicks(p) if near(p[i + 1], 100, 100)), None)
    check("2 tap at (100,100) placed the pointer", first is not None)
    if first is not None:
        rest = p[first + 3:]
        press = next((i for i, e in enumerate(rest) if e["buttons"] == 1), None)
        check("2 drag lock presses at the pointer (100,100)", press is not None and near(rest[press], 100, 100),
              f"{rest[press] if press is not None else None}")
        if press is not None:
            release = next((i for i in range(press, len(rest)) if rest[i]["buttons"] == 0), None)
            held = rest[press:release] if release is not None else rest[press:]
            check("2 swipe moved the pointer with the button held", any(near(e, 400, 300) for e in held),
                  f"held x range {min(e['x'] for e in held)}..{max(e['x'] for e in held)}")
            check("2 tap dropped at (500,400)", release is not None and near(rest[release], 500, 400)
                  and near(rest[release - 1], 500, 400) and rest[release - 1]["buttons"] == 1,
                  f"{rest[release - 1:release + 1] if release else None}")
    k = keys(s2)
    downs = [i for i, e in enumerate(k) if e["keysym"] == LEFT_ARROW and e["down"]]
    ups = [i for i, e in enumerate(k) if e["keysym"] == LEFT_ARROW and not e["down"]]
    check("2 Hold: ← pressed once, released once, later", len(downs) == 1 and len(ups) == 1 and ups[0] > downs[0],
          f"downs {downs} ups {ups}")
    if len(downs) == 1 and len(ups) == 1:
        between = k[downs[0] + 1:ups[0]]
        check("2 Hold: nothing else in between (the key stayed down)", not between, f"{between}")

    # 3. Edge auto-scroll: the drag ends far to the right of what was visible when zoomed (≤ ~620 even at 2x).
    p = ptr(s3)
    press = next((i for i, e in enumerate(p) if e["buttons"] == 1), None)
    check("3 long press started a drag", press is not None)
    if press is not None:
        release = next((i for i in range(press, len(p)) if p[i]["buttons"] == 0), None)
        held = p[press:release] if release is not None else p[press:]
        xs = [e["x"] for e in held]
        check("3 pointer kept moving right while the finger rested at the edge", max(xs) >= 700,
              f"x {xs[0]} → max {max(xs)} over {len(xs)} events")
        check("3 the drag was released", release is not None)

    # 4. Keyboard: typing x still works.
    check("4 typing 'x' reached the Mac with the keyboard up",
          any(e["keysym"] == ord("x") and e["down"] for e in keys(s4)))

    # 5. Tap-then-drag in trackpad mode.
    p = ptr(s5)
    c = clicks(p)
    check("5 a lone tap clicked (after the window)", len(c) >= 1, f"{len(c)} clicks")
    if c:
        after = p[c[0] + 3:]
        press = next((i for i, e in enumerate(after) if e["buttons"] == 1), None)
        check("5 tap-then-drag pressed", press is not None)
        if press is not None:
            early = clicks(after[:press + 2])
            check("5 ...without a click before the press (not a double click)", not early, f"{len(early)} clicks before it")
            release = next((i for i in range(press, len(after)) if after[i]["buttons"] == 0), None)
            held = after[press:release] if release is not None else after[press:]
            check("5 the drag moved with the button held, then released",
                  release is not None and len(held) >= 3 and held[-1]["y"] > held[0]["y"],
                  f"{len(held)} held events")
            if release is not None:
                tail = after[release + 1:]
                check("5 double tap: two clicks", len(clicks(tail)) >= 2, f"{len(clicks(tail))} clicks")

    print("\nRESULT:", "ALL MATCH" if not failures else f"{len(failures)} FAILED")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
