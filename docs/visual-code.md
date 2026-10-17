# Screon visual code (pairing)

The animated code the Mac shows in "Pair New iPad", and how the iPad reads it. It carries the same pairing link as the standard QR
code (`screon-pair:v1;…`, see `PairingQRPayload`); only the carrier is new. The standard QR code stays available as a fallback and the
iPad's camera reads both at once. Source: `Sources/VisualCode` (pure, no UI), drawn by `Helper/ScreonHelper/Views/VisualCodeView.swift`,
read by `VisualCodeCameraReader` in `App/ScreonApp/AppMode/PairingViews.swift`.

This is Screon's own format. It is **not** Apple's: the Apple Watch pairing pattern is read by a private framework whose format is not
published, and nothing of it is used or copied here.

## Frame

- A grid of 31 × 31 cells. Bright = 1, dark = 0. The Mac draws bright dots on a dark plate.
- Three finder patterns (top left, top right, bottom left): 7 × 7 cells, a bright ring, a dark ring, a bright 3 × 3 centre, so a row
  through the middle shows stripes 1 : 1 : 3 : 1 : 1. One separator cell of dark all round.
- An alignment pattern near the bottom right: 5 × 5 cells, stripes 1 : 1 : 1 : 1 : 1, also with a separator.
- 720 data cells in reading order, most significant bit first = 90 bytes:

  | bytes | content |
  |---|---|
  | 1 | version (high nibble, 1) and frame count − 1 (low nibble) |
  | 1 | frame index (high nibble), low nibble 0 |
  | 1 | session tag (random per code) |
  | 1 | length of the payload in this frame |
  | 84 | payload, zero padded |
  | 2 | CRC-16/CCITT-FALSE of the 88 bytes before it |

  The 90 bytes are XORed with a fixed xorshift keystream (no secrecy: it only avoids flat areas).

## Time

A message is cut into at most 16 frames of 84 bytes (1344 bytes; a pairing link is about 200, so 3 frames). The frames are shown in turn,
350 ms each, forever. There is no error-correcting code: a frame read badly fails its checksum and is read again on the next round.

## Reading

`VisualCodeDecoder` works on the luma plane: local-threshold black and white, finder patterns by their stripe ratios, which corner is
which from the geometry (any rotation), the alignment pattern near its predicted place, a perspective transform from the four
centres (each centred on the centre of mass of its bright pixels), then every cell against a threshold taken from the finders' own
bright and dark stripes. `VisualCodeAssembler` takes a frame only after the same bytes were read from two different camera pictures,
drops what it has when it sees another tag, and returns the message when every frame is in. The result must still pass
`PairingQRPayload.parse` (scheme, sizes, expiry) before anything is paired.

## Security

The code carries the same one-time secret as the QR code and is exposed in the same way: it must be seen by the camera. Everything the
camera produces is hostile input: pictures are bounded (4 MP), every index is checked, frame counts and lengths are bounded, and a
decode that fails at any step gives `nil`. The Mac shows a new code every 60 seconds; older codes work until they expire (the server
keeps at most four).

## Tested

`swift test --filter VisualCodeTests`: layout, round trips for 1 to 1344 bytes, refusal of malformed frames, assembling in any order,
synthetic pictures (cell size 6 to 14 px, every quarter turn, a tilt, blur, noise, uneven light), 40 random views (any angle, tilt up
to 10 %, blur and noise: at least 95 % read), and hostile pictures (noise, blank, tiny, cut through the code, finders without data).
**Not tested**: a real camera pointed at a real screen (moiré, auto exposure, screen brightness, hand shake). Needs a person with an iPad.
