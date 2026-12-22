# Screon Orb v2 implementation plan

> Superseded: the orb now hides its signal in the colour of its stars. See [pairing](pairing.md).

Baseline: iOS 1.0.0 (6). See [motion and decoding study](orb-motion-and-decoding.md)
for the prototype, assumptions and failure cases. This change targets both emitters
and the iPhone/iPad receiver. See the distribution status below.

1. Replace the rigid animation with three depth-aware 3D transforms. Keep the
   orthographic centre, radius and tilt fixed. Rotate signal, pilots and attenuation
   together every 24 seconds, swirl symmetric offsets every six seconds and keep
   all animation on one pausable clock. Use a 120-second common loop.
2. Send eight symbols per second with 2.15 times the previous carrier gain.
   Preserve framing, message lifetime, independent symbol clock, error correction
   and handshake. Idle and completed views must not transmit.
3. Use the existing affine detector first. On unreadable samples, rectify using
   a bounded set of projective maps and local background correction. Prioritize
   a previously successful slope. Only one decoded candidate per camera frame
   may reach the fountain receiver. Preserve repeat checks across distinct frames.
4. Tune capture using the reticle and camera capabilities. Give non-blocking
   distance guidance when the detected projection is persistently too small.
   Keep images on the camera queue and never retain or log pixels or secrets.
5. Compare the integrated code against the same synthetic scenes, including
   extreme and negative cases. Verify the old emitter, both clocks, orientation,
   idle/completed states, camera-buffer bounds, and Metal readback in Simulator.
6. Before release, measure real iPhone/iPad recognition, screen refresh aliasing,
   exposure, performance and photosensitivity. Keep these separate from synthetic
   results. Require the device gates in the study before claiming production readiness.

## Implementation and measurements

Steps 1–4 are in the shared emitter, scanner and iOS preview. The carrier plane
turns in screen space so it remains readable while the decorative layers turn
in depth. The affine path runs first. The fallback tests up to 37 slopes per
pose for at most four poses, without changing the message validation rules.
On supported cameras, start at -1.5 EV and adjust by 0.25 EV after 18 misses
within [-2, -0.5] EV and hardware limits. The hint appears after ten small
detections (short axis radius below 85 camera pixels).

Step 5 uses the software camera in Tools/orb-benchmark. At 24 and 30 fps the
integrated emitter and scanner recovered 48/48 messages within three seconds
(build 6 baseline 34/48). Median was 542 ms and p95 was 708 ms from the
start of simulated capture, excluding setup, networking and authentication.
The stress suite recovered 13/18 including only 1/6 extreme cases. None of six
negative scenes locked. These small samples cannot establish a false-positive rate.

In the distance sweep the larger, brighter gold pilots improved radius 70
from 1/8 to 5/8. Radii 95 and 125 each reached 8/8. Keep the distance hint.
Step 6 is open. Test physical cameras, rolling shutter, low light, refresh
rates, reduced motion, thermal load and flicker before shipping. Revert the
emitter and scanner changes together if the device gates fail.

## Verification

- Swift package build and 49 OpticalLink tests passed. The macOS helper compiled
  and linked locally. This is not a signed distribution build.
- All seven RendererScanTests passed on iPhone 17e Simulator with Metal readback,
  including 280, 512 and 1100 px, frozen motion, engaged, completed and idle states.
- The full package suite was blocked by loopback networking in the sandbox.
  Repeat the full suite in an environment with local listeners before release.

Run each benchmark separately from the repository root.

```sh
Tools/orb-benchmark/run.sh 6 | python3 Tools/orb-benchmark/summary.py
ORB_STRESS=1 Tools/orb-benchmark/run.sh 6 | python3 Tools/orb-benchmark/summary.py
ORB_DISTANCE=1 Tools/orb-benchmark/run.sh 8 | python3 Tools/orb-benchmark/summary.py
```


## Distribution (2026-12-22)

- iOS 1.0.0 (7): Xcode archive and upload succeeded; App Store Connect
  showed build 7 in Processing. Export-compliance answers remain with the
  account holder, as previously requested.
- macOS Screon Link 1.0.0 (2): Release archive succeeded for Intel and Apple
  silicon. Installed in /Applications, confirmed the executable matches
  the archive, and observed the updated process running.
- Distribution is for testing. The physical screen-to-camera validation and
  full networking suite remain open; this does not establish production readiness.
