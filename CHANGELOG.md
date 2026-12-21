# Changelog

## Unreleased

## 1.0.0 (TestFlight build 7, Screon Link build 2) - 2026-12-22

- Screon Orb now rotates its signal and registration points along with three particle layers.
  It sends eight symbols per second. The scanner compensates for perspective, meters at the
  reticle and suggests moving closer when the image stays too small.

## 1.0.0 (TestFlight build 6) - 2026-12-22

- **Pair with a Mac by scanning an orb.** The new Mac helper, **Screon Link** (`Mac/`), shows a rotating cyan and gold particle globe; Screon
  scans it with the camera ("Scan an Orb") and the two set up a pairing. Sessions to a paired Mac then run through an encrypted,
  authenticated tunnel instead of plain RFB. The Mac account password is still required. See `docs/pairing.md`.
- **Send saved computers to another iPhone or iPad** ("Send to Another Device"): one device shows an orb, the other scans it.
  Passwords are sent only if chosen, after device authentication. Computers paired through Screon Link are not transferred.
- New packages: `OpticalLink` (halo code, scanner), `PairingKit` (handshakes, encrypted channel), `LinkKit` (Bonjour, tunnel,
  trust store), `HaloDisplay` (Metal renderer, camera). The app now asks for camera access when scanning.
- security: Screon Link refuses to relay to a local server that does not announce itself like Apple's Screen Sharing.
- security: removing a paired device in Screon Link now also ends the sessions it has open, not only future ones.
- security: saved-computer files gain a `helper` target; received transfers and camera frames are bounded and validated.

## 1.0.0 - 2026-12-20

- **The Mac screen follows the pointer.** When zoomed in (or with the keyboard up), the viewport slides along as the pointer nears an
  edge of what is visible (trackpad mode), and scrolls by itself while a finger, Apple Pencil or mouse drags against an edge (direct
  touch). Option "Follow the pointer at screen edges", on by default.
- **The on-screen keyboard no longer hides the Mac screen.** The Mac screen keeps its size; the covered part (keyboard plus the extra-keys
  bar above it) counts as off screen, so the pointer is pushed above the keyboard when it opens and the rest can be dragged into view.
- **iPhone, iPad, Mac and Vision Pro are told apart** (`DeviceProfile`): iPhone starts in trackpad mode with the toolbar collapsed; iPad in
  direct touch with the sidebar; the iPad app on a Mac is no longer treated as an iPad (no sidebar, no Apple Pencil menu). An iPad window in
  Slide Over or a narrow Split View gets the phone layout. The touch style is now remembered between launches.
- **Drag lock ("click to drag")**: a toolbar button holds the left mouse button down across several swipes; a tap drops.
- **Tap, then drag** in trackpad mode, like a Mac trackpad: tap, touch again and move to drag (taps click about 0.3 s later so the drag
  is not read as a double click). Can be turned off.
- **Hold** on the extra-keys bar: tap Hold, then any key, and it stays down on the Mac until Hold is tapped again (Space-drag on a
  canvas, a game key, Option while dragging a file).

- English is now the source language of the whole project (UI strings, code comments, docs, tools). Vietnamese is a translation
  in `vi.lproj` tables and `README.vi.md`. New `Localization` target; the iOS permission prompt is localized too.
- The app is now called **Screon** (Screen + On: a screen that stays connected), with a new app icon. Bundle identifier is `com.ledinhcuong.screon`.
- Project documentation and automation: `CLAUDE.md`, `AGENTS.md`, `.claude/` rules and skills, CI, issue and pull request templates,
  Dependabot, `CODEOWNERS`, `.editorconfig`.

## 0.1.0

First public release.

- Native RFB client: handshake, None / VNC / Apple Remote Desktop (type 30) authentication, Raw, CopyRect and ZRLE, cursor,
  clipboard (Apple's protocol and standard cut-text), Metal rendering.
- iPhone and iPad app: touch, Apple Pencil, mouse and trackpad, hardware and on-screen keyboard, Bonjour discovery,
  saved connections with Keychain-stored passwords, quality and display modes, automatic reconnect.
- Security: an account login never silently falls back to VNC authentication; Diffie-Hellman groups are validated
  (≥ 2048 bits, Miller-Rabin); Raw rectangles are read in bands and the framebuffer is capped at 8K; server-pushed standard
  clipboard text is not written to the pasteboard unprompted; the app warns about unencrypted transport and weak logins.
