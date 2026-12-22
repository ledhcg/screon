# Pairing with Screon Orb

How an iPhone or iPad pairs with a Mac running **Screon for Mac**, and how two iOS devices hand saved computers to each other.
This is Screon's own protocol; nothing here describes Apple's server. What is verified, and how, is in `app-status.md`.

## The idea

A screen shows an *orb*, a rotating particle globe carrying the Halo optical code. A camera reads about 60 bytes from it. Those bytes are not the
data being shared; they are what the two devices need to find each other on the local network and to trust the first
connection. Everything else travels over that connection, encrypted.

| Step | Channel | What happens |
|---|---|---|
| 1 | light, one way | The showing device draws a halo carrying a `PairingMessage`. |
| 2 | Bonjour | The scanning device looks for the service named in the message (`_screon-link._tcp`). |
| 3 | TCP | Handshake keyed by the secret from the halo (`PairingKit`). Both sides exchange long-term identity keys. |
| 4 | TCP, encrypted | Mac: RFB to `127.0.0.1:5900` is relayed through the tunnel, or an App Mode invitation is sent. Device: saved computers are sent once. |

Later connections to a paired Mac skip steps 1 and 2: the device finds the helper by its stable Bonjour name and both sides
prove the keys they pinned.

## The halo code (`OpticalLink`)

Geometry, in units of the halo radius: four data bands at 0.50, 0.63, 0.76 and 0.89 holding 16, 24, 32 and 40 *cell pairs*, and
three warm anchors at radius 1.02, at 0°, 120° and 205°. Each cell is a swarm of 22 particles. Nothing marks the cells; the scanner
averages each cell's area.

The [orb](orb-v2-plan.md) extends to radius 1.08, so the three registration clusters
sit inside the visible shell. Its 15,700 decorative points rotate in three layers.
A feathered projection mask limits their contribution to sample windows and protects
registration clusters. The 4,928 carrier particles rotate in projection space with the mask and anchors. Legacy
Halo images use the same cell and anchor positions, with different artwork and colours.

Every cell pair carries two bits at once:

- **luminance**: which of the two cells is bright (the dim one is at 22%);
- **hue**: which of the two is cyan and which is near white (violet on legacy displays).

Both are comparisons between neighbours, so screen brightness, exposure and ambient light cancel out. A frame is 28 bytes:

```
luminance layer (14 B) = header (2) | block (12)        header = seed (6 bits) | CRC-10 over seed and block
hue layer       (14 B) = Reed-Solomon parity over the luminance layer, GF(256), polynomial 0x11D
```

The 28 bytes are XORed with a fixed pseudo-random mask before drawing, so no payload makes a large uniform patch. With colour,
one frame survives 7 wrong bytes, or 14 bytes the scanner already distrusts. Without colour the luminance layer still reads,
vouched for only by the CRC-10; the receiver then waits to see the same frame twice.

Frames change eight times a second (six in build 6) with a cross-fade. The 60-byte message is cut into five 12-byte blocks, and each frame carries
the XOR of a subset of them chosen by its seed (31 seeds, one per non-empty subset; the first five are the plain blocks). Any five
frames with independent subsets rebuild the message, so a scanner can start anywhere and lose frames.

```
PairingMessage (60 B) = version/role (1) | secret (16) | rendezvous (4) | fingerprint (16) | commitment (16) | reserved (5) | CRC-16 (2)
```

`secret` is random, single use and expires after 60 seconds. `rendezvous` is the random Bonjour instance name and also seeds how
that halo moves. `fingerprint` names the showing device's identity key; `commitment` binds the ephemeral key it will use.

**Scanning.** Registration clusters are more saturated than the champagne highlights. The detector finds compact warm blobs, tries every way of naming
three of them as the anchors, keeps the least distorted affine poses, samples the 224 cells under each, and lets the
error-correcting code decide. If no affine pose decodes, a bounded projective search
selects a candidate by optical contrast. Only one candidate per image reaches the receiver. Camera input is treated as hostile: fixed sizes, no allocation driven by content, a frame that
contradicts earlier ones resets the receiver.

## The handshake (`PairingKit`)

Sans-IO state machines over CryptoKit: X25519, HKDF-SHA256, HMAC-SHA256, ChaCha20-Poly1305, ECDSA P-256 identities (in the
Secure Enclave where there is one). Three flows:

- **Optical pairing.** `shared = X25519(e_i, e_r)`; all keys come from `HKDF(shared, salt: HKDF(secret), info: label || transcript)`.
  The scanner checks the responder's ephemeral key against the halo's commitment before using it, both sides confirm the key,
  then exchange signed identities under encryption. The scanner checks the identity against the halo's fingerprint.
- **Resume.** Fresh ephemerals, then each side signs the transcript with its identity key. The initiator accepts only the pinned
  key; the responder only keys in its trust store.
- **Short code.** Commit-reveal key exchange ending in a six-digit code both people compare. Implemented and tested in
  `PairingKit`; not yet wired into `LinkKit` or the apps.

After any flow, data moves in records of at most 16 KiB with per-direction keys and a counter nonce (`SecureChannel`).

## The link (`LinkKit`)

`LinkHost` listens, advertises, owns the current single-use code and rotates it every 60 seconds. A pairing counts only once
the scanner's encrypted acknowledgement arrives; then the peer's public key is stored (`FileTrustStore`, public keys only).
`SecureByteStream` is a `ByteStream`, so `RFBKit` runs through the tunnel unchanged. Limits before authentication: four
connections at a time, a deadline on every read, handshake messages of at most 512 bytes.

## What this does and does not protect

- A passive listener or a man in the middle on the network learns nothing and cannot join: they never saw the halo.
- Someone who photographs the halo from across the room still cannot impersonate the Mac (commitment and fingerprint are in
  the halo), and the secret works once. They could race the real device to pair; the helper shows which device paired and
  offers Undo.
- Sessions through a paired helper are encrypted and the Mac is authenticated, which plain RFB with type 30 is not.
- **Not changed:** Screen Sharing still asks for the Mac account password. Port 5900 stays open to other clients on the network.
- **Local listener on 5900:** the helper relays to whatever listens on `127.0.0.1:5900`. It refuses a server that does not announce
  `RFB 003.889` like Apple's, but a local process that copies that line passes, and a sandboxed app cannot see who owns the socket.
  Such a process could receive the Mac account login, because type 30 does not authenticate the server.
- **Known gaps:** anyone on the network can make a code expire early by connecting to it (pairing is delayed, never hijacked).
  The pose is affine, so a strongly tilted or very close screen may not read. There is no fallback UI yet when scanning fails.

## Aiming

The scanner reads an orb only inside the circle on screen (`HaloAim`). The preview layer converts the circle to camera coordinates, the
scanner crops the image to 1.5 radii around it, and an orb whose outline leaves the circle, or that is smaller than 45 % of it, is
seen (`Status.misplaced` says which way to move) but contributes no frame. Once an orb is being read the limit is a little wider, so a
trembling hand does not interrupt it. A message left half read for about 1.5 s is dropped.

## App Mode by orb

App Mode has a transport and keys of its own (`LinkTransport`). Its pairing link used to be shown as a QR code. Now the device scans the
same orb and asks for `LinkRequest.appModeInvitation`; the Mac sends the link through the encrypted channel. The Mac answers only a
device that has just scanned the orb on its screen, the link is single use, and the person at the Mac still approves with Touch ID or
the account password. If they refuse, the tunnel pairing made a moment before is removed too, unless the device was already known.

## Success

Both screens draw the same particles (same `styleSeed`) and start the same animation when the handshake ends. Progress above 0 stops the
data at once. The scanning device draws the orb without its data (`HaloView(transmitting: false)`), so it never shows the secret.
