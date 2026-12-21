# Screon Orb motion and optical decoding study

2026-12-22 · Baseline f48a813 (1.0.0 build 6) · Research only

## What is stationary and why

The sphere has 15,700 rotating 3D points. The transmitter adds 224 × 22 carrier
sprites and 3 × 14 pilot sprites with fixed positions. Their brightness can change
while their locations stay fixed. These 4,970 sprites are 24.0% of the 20,670
positions, not necessarily 24% of the light. A fixed 512 × 512 attenuation mask also
leaves persistent windows in the moving material. All 3D points currently share
one angular velocity. Increasing that speed alone preserves the stationary pattern.

The detector looks for compact warm clusters among gold highlights. Three centres
specify an affine map. A tilted display with perspective can move the other sample
locations even if those three centres are perfect. The decoder compares neighbouring
cells and requires five independent fountain blocks. Variable scene brightness
dilutes the measured differences. At 6 symbols/s, 40% fades leave 100 ms of steady
signal. At 8 symbols/s, only 75 ms remain (1.8 camera periods at 24 fps). A shorter
symbol can cost more retries. The software camera in DetectorTests also widens a
Gaussian without reducing its peak, which can make tiny emitters unrealistically
bright. This study conserves integrated energy during blur.

## Reproduce

From the repository root, with Swift and Python 3:

```sh
ORB_REFERENCE=1 Tools/orb-benchmark/run.sh 6 | python3 Tools/orb-benchmark/summary.py
ORB_REFERENCE=1 ORB_STRESS=1 Tools/orb-benchmark/run.sh 6 v1 projective flow | python3 Tools/orb-benchmark/summary.py
ORB_REFERENCE=1 ORB_DISTANCE=1 Tools/orb-benchmark/run.sh 8 flow | python3 Tools/orb-benchmark/summary.py
```

By default the tool compiles the integrated OpticalLink sources. ORB_REFERENCE=1 selects build 6 from Git history. For cross-version comparisons
pin the baseline revision. It emits only scenario, variant, synthetic seed index,
fps, lock/completion frame (-1 for timeout), maximum rank and CPU processing time.
No camera, network, user data or stored frames. A decoded mismatch aborts the run.
The test window is three seconds, starting at camera frame zero. Median and nearest-rank
p95 use successful decodes only. Count failures separately. Timings exclude launch,
camera setup, focus, Bonjour, authentication and remote session setup.

## Algorithm and experiment

1. Rotate projected pilot clusters, mask and payload together by 15°/s. This outer
   rotation is only the registration transform. Depth motion comes from actual 3D
   transforms prior to projection. Keep fixed screen centre, radius and inclination.
2. For flow, rotate shell, interior and warped ridges with periods 12, 15 and
   120/11 seconds respectively. Locally rotate symmetric carrier pairs and pilot
   offsets every six seconds, preserving centroid and total energy. The geometric
   loop is 120 seconds. Keep the independent symbol clock running for Reduce Motion,
   freezing every geometric transform in the eventual app integration.
3. Test a 2.15× carrier gain (0.19 to 0.4085 for a bright point) without changing
   the pilots, error correction or authentication. This is a sweep candidate. Check
   clipping, flicker and visible bands before shipping. A production version should
   cap total light and compare balanced, equal-luminance colour alternatives.
4. For each of up to four affine poses, test 37 projective denominators
   `1 + g*x + h*y`, including zero slope and three radii × twelve angles. With a
   denominator fixed, multiply the three observed pilot positions by their
   denominators, interpolate with barycentric weights and divide at each cell.
   This preserves all three correspondences. Estimate black level at 32 points
   outside the rim, use smaller central patches and rank by aggregate pair contrast.
   Feed only the best hypothesis once per image to the existing receiver. This
   avoids treating two interpretations of the same image as independent evidence.
   The projective variant changes sampling and black level as well as geometry.
   The experiment cannot attribute the gain to any of those three alone.

## Results

Six style seeds and starting phases per scene, 24 or 30 fps. Eight scenes cover
nominal light, small scale, blur, ambient light plus attenuation, affine tilt,
perspective, reduced saturation and deterministic loss of every third image.
These are repeated synthetic conditions, not independent device trials.

| Variant | Decoded within 3 s | Median (s) | p95 (s) |
|---|---:|---:|---:|
| Build 6 geometry and clock | 34/48 | 0.667 | 2.542 |
| 8 Hz only | 32/48 | 0.567 | 1.233 |
| Projection rotation only | 36/48 | 0.667 | 2.667 |
| Rotation + 8 Hz | 36/48 | 0.567 | 2.800 |
| Above + increased carrier gain | 47/48 | 0.542 | 1.375 |
| Above + projective sampler | 48/48 | 0.542 | 1.000 |
| Above + differential 3D motion and local swirl | 48/48 | 0.542 | 0.708 |

Median of per-trial median scanner costs on this Mac at 336 × 336 was 0.451 ms for
build 6, 0.407 ms for the signal variant and 2.293 ms for flow. These numbers exclude
rendering. The probe recomputes the full grid and reprojects the field three times
in the reference implementation. Never copy that work directly into the UI loop.

| New synthetic seeds, 3 s limit | Build 6 | Projective | Flow |
|---|---:|---:|---:|
| Tilt + perspective + blur + low contrast + frame loss | 0/6 | 6/6 | 6/6 |
| Row-dependent mix of two camera frames plus perspective | 0/6 | 6/6 | 6/6 |
| Small, dim, desaturated, strongly tilted and blurred | 0/6 | 1/6 | 1/6 |
| Idle, no payload (false completions) | 0/6 | 0/6 | 0/6 |

The last positive scene lost pilot lock entirely in three flow runs. Two more
reached ranks 4 and 2. The remaining run completed in 2.833 s. The negative scenes
are rotating idle artwork, not a test of malicious inputs or a measured false
acceptance rate. A two-frame blend is only a proxy for rolling shutter. This model
omits screen refresh phase, pixel layout, sensor processing, autofocus and actual
Metal compositing. The synthetic camera does not represent a specific Apple device.

A separate sweep used eight further seeds with the same extreme conditions. At
nominal optical scale 70, 95 and 125 px per unit, success was 1/8, 8/8 and 8/8.
The corresponding untilted globe diameters are approximately 151, 205 and 270 px
(2 × 1.08 × scale). The actual short axis shrinks with viewing angle. Successful
p95 was 1.667 s at 95 and 0.583 s at 125. These are apparent size changes before
blur, not interpolation of a captured image. Use estimated projected cell width
and sharpness for guidance, not a hard-coded device distance.

## Integration order and gates

1. Instrument monotonic timestamps for camera ready, candidate, first valid frame,
   rank changes, payload complete, discovery, handshake and connected. Count
   dropped and rejected frames. Retain only aggregate timings and failure reasons.
   Never record images, payloads, peer IDs, hostnames or keys.
2. Start with a cheap affine pass. When its contrast is poor, fit the projective
   terms on a bounded ROI and cache the best geometry. Search neighbours on the
   next frame and reacquire globally on misses. Choose a single sample set before
   ingest. Do not accumulate confirmations from a single camera buffer. Reset
   stale state on target changes and interruption. Test legacy Halo and mixed
   build-6/new senders and receivers in both directions.
3. Map the on-screen reticle to camera coordinates using the preview layer after
   orientation, crop and iPad multitasking changes. Keep late-frame discard.
   Replace unconditional -1.5 EV with a bounded experiment based on pilot clipping
   and shadow level, with hysteresis. Never assume identical focus limits. For
   small or blurred candidates prompt for closer alignment, then ask for a more
   frontal view if skew remains high. Avoid moving closer than the focus limit.
4. Implement one transform per point by layer in Metal, with interpolated mask
   lookup to reduce shimmer. Keep fixed offsets balanced, cap glow near pilots and
   preserve the scalar reference for tests. A/B compare 6 and 8 Hz with the same
   gain and receiver. Confirm frame pacing on 60/120 Hz displays and Low Power Mode.
5. Preserve CRC, Reed-Solomon, repeat checks, full payload validation, expiry,
   one-time redemption and the authenticated handshake. Reject ambiguous targets
   and implausible geometry. Test mirrored and partial images, mixed simultaneous
   codes, stale frames, interrupted scans, non-codes, replay and hostile inputs.
   A successful optical decode is never proof of identity.
6. Before rollout, test real iPhone and iPad camera families on Mac and iOS
   displays. Stratify by orientation, ambient light, screen brightness, distance,
   angle and motion. Report per-stratum failures, confidence intervals and p50/p95
   from camera ready, including timeouts. Proposed gate: at least 99% within 3 s
   under declared normal conditions and p95 at most 1.5 s. A trial with zero misses
   needs at least 299 independent attempts for a one-sided 95% exact lower bound of
   99%. Repeated frames of one session are not independent attempts. Require no
   wrong pairings in negative tests, a separate security review and explicit
   accessibility and thermal checks. Keep the current renderer available for rollback.

## References

- [Jo, Gupta and Nayar, DisCo, 2016](https://cave.cs.columbia.edu/old/publications/pdfs/Jo_TOG16.pdf)
- [Capacity of screen–camera communications under perspective distortions](https://www.sciencedirect.com/science/article/pii/S1574119214001849)
- [Apple TN2445, handling dropped capture frames](https://developer.apple.com/library/archive/technotes/tn2445/_index.html)
- [Apple, preview-to-device coordinate conversion](https://developer.apple.com/documentation/avfoundation/avcapturevideopreviewlayer/capturedevicepointconverted%28fromlayerpoint%3A%29)
