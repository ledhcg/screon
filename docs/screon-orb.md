# Screon Orb implementation plan (build 6)

> Superseded: the orb now hides its signal in the colour of its stars. See [pairing](pairing.md).

For current motion, timing and scan behavior see [Orb v2](orb-v2-plan.md).

The Mac pairing window and device transfer screen share one renderer. Keep the existing
60-byte message, six symbols per second, error correction, expiry and authentication.
Only public style data may seed the artwork. Never store camera frames or pairing secrets.

## Reference and motion

The twelve supplied 358 × 358 frames show a dark, porous globe about 270 px across,
with broken cyan and champagne ridges and small white glints. Preserve that negative
space. Use a fixed orthographic camera, constant radius and a tilted, fixed spin axis.
Start with a 12-second revolution (reference timestamps are unavailable). No pulsing,
satellites, independent comets, or time-varying tilt. Freeze motion independently of
the symbol clock for Reduce Motion. End transmission immediately on success.

## Work sequence

1. Seed 2,000 volume points, 8,000 jittered Fibonacci shell points, three cyan streams
   (3,600 points), two gold streams (1,800 points) and 300 glints. Warp spherical
   latitude with periodic harmonics, scatter around each curve and vary density along it.
2. Rotate as one object. Attenuate the back, brighten grazing angles and use a narrow
   Gaussian core with selective glow. Fit the diameter to 75% of the shorter side.
3. Keep optical sampling coordinates independent of spin. Limit decorative energy
   in the projected sampling windows. Provide a minimum signal even over empty areas.
   Embed three warm registration clusters inside the silhouette and isolate their
   chroma from decorative gold. Preserve support for the original Halo on receivers.
4. Integrate in both apps, including English and Vietnamese copy. Check idle, engaged,
   success, message rotation, accessibility and multiple scales.
5. Test the actual field through the software camera, then read Metal output back
   through the scanner. Include rotation, tilt, blur, noise and false positives.
   Build SwiftPM, iOS simulator and Mac targets. Use synthetic data only.

## Follow-up experiments and acceptance

Compare twelve evenly spaced renders against the reference for rim density, dark
centre, highlight distribution and continuity. Measure a 60 fps budget (16.67 ms),
30 fps in Low Power Mode. Profile before moving projection and cell reductions to
GPU compute. Target median read time <=1.5 s, p95 <=3 s and >=99% success under
normal conditions. Sweep 120–600 px diameters, 24/30/60 fps and tilt through 45°.
These are targets. Synthetic tests do not establish physical camera performance.

For a fully distributed orientation signal, prototype ellipse fitting plus cyclic
correlation of a non-mirror-symmetric rim pilot. Compare against embedded clusters
under perspective and glare. Bound candidate counts and reject ambiguous orientation.
Require a versioned compatibility path and measured parity before replacing the
existing detector. Never relax frame validation or handshake checks to recover reads.

## Implementation checkpoint — 2026-12-22

- The app and helper use `SphereParticleField` via `HaloRenderer`. Three buffers
  protect in-flight draws. The CPU projects the fixed cloud, and Metal draws the
  additive Gaussian sprites. A precomputed mask attenuates decoration over the
  carrier windows. This revision uses a fixed carrier floor instead of a compute
  pass. Bright carrier clusters may still be visible at some angles.
- Registration uses three embedded clusters at 1.02 inside the 1.08 shell. This
  preserves the original detector, symbol format and legacy test fixtures.
  Removing all registration clusters is a separate experiment as described above.
- SwiftPM optical tests passed, including twelve synthetic motion phases. Six
  Metal readback tests passed on iOS Simulator. Neither result measures real
  camera performance. Repeat with the ScreonApp scheme using
  `-only-testing:ScreonAppTests/RendererScanTests` on a Metal-capable simulator.
