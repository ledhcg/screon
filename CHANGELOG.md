# Changelog

## Unreleased

- **The toolbar of a session goes to any edge.** Drag or throw it, open or collapsed: it always snaps to an edge, in a row at the top and bottom, upright at the
  sides, and stays there, also next time.
- **The Mac's screen as video.** With Screon on the Mac, the picture is now compressed by the Mac's video hardware (HEVC) and sent inside the encrypted link, instead of
  waiting for one lossless picture after another. When the network is slow, pictures are left out rather than shown late. "Best quality" keeps the lossless pictures.
  Needs the new Mac app and its Screen Recording permission; without them, with several displays or accounts on the Mac, or on a locked screen, everything works as before.
- The loading indicator now keeps its dot ahead of the ring and stays inside its frame, even in small controls.

- Fix: sometimes the pointer still moved in Screon but the Mac no longer followed until you reconnected by hand. The connection had died without a word: iOS keeps
  repeating unanswered input for minutes. Screon now notices within about ten seconds that the Mac has stopped answering and reconnects by itself, also after a short
  visit to another app.
- **iPad wide-window controls (`>= 760 pt`).** On wide iPad windows, the sidebar anchors modifier keys (`⌘ ⌥ ⌃ ⇧`), Undo and Escape to the lower half within thumb reach, and a lower-edge thumb pad offers hold-to-click Left and Right mouse buttons so one hand can hold a modifier or mouse button while the other hand or Apple Pencil points. Three-finger swipes send Mission Control (`⌃↑`), Application Windows (`⌃↓`) and Space switching (`⌃←`/`⌃→`).
- **Console Mode (on-screen game controls and physical game controllers).** Multi-touch on-screen left/right sticks (or look pad), D-pad, face buttons (`A`/`B`/`X`/`Y`), shoulders (`L1`/`R1`), triggers (`L2`/`R2`) and menu buttons, with built-in presets (WASD + Mouse, Arrow keys, Desktop pointer), full remapping, stick sensitivity and dead zone, control size and placement, and left-handed side swap. Physical Xbox, PlayStation and MFi controllers (`GameController`) use the same mapping and hide on-screen controls while connected. Every held key and mouse button is released on close, preset change, disconnect/reconnect, controller disconnect, backgrounding, focus loss or view-only.
- **Apple Watch as an air mouse.** While a Mac is open in Screon on the iPhone, move your arm to move the pointer. Tap the Watch or twist the wrist outward to click, twist
  inward to right-click, hold to drag, turn the crown to scroll. Letting the arm hang pauses it.
- **The iPhone and iPad as a microphone for the Mac.** Turn it on in the options of a session with a paired Mac, and every app on the Mac can choose "Screon" as its
  microphone. Sound travels inside the encrypted link and only while Screon is on screen. The Mac app installs the virtual microphone once, on its Permissions page, with an
  administrator's approval, and removes it again.
- **Air pointer.** A new touch style on the iPhone: rest a finger on the screen and turn the phone to move the Mac pointer. A tap clicks at the
  pointer, a tap followed by a resting finger drags, two fingers scroll. Slow, normal or fast.
- Icons respond to a press on iPhone, iPad and Mac. The bin lid lifts, keys tap in sequence and the gauge needle swings. With Reduce Motion they briefly fade.
- **A look of its own.** Every screen of the iPhone, iPad and Mac app is drawn with Screon's own controls, icons, sheets, menus and animations
  (`Sources/DesignKit`); nothing uses the system's lists, buttons or symbols any more. Graphite, black and white, so the orb is the only thing with a colour; green, amber and red only for a state.
  A light and a dark theme to choose from. The orb looks exactly as before, on neutral black.
- **Everything can be read.** Text and icons reach at least 4.5:1 on every surface, more with Increase Contrast; a test computes it. Before, placeholders were at
  1.7:1, white on the blue accent at 3.2:1 and orange warnings at 2.3:1.
- **The computer list** shows cards with labelled actions; on a wide iPad it is a sidebar with a page for each computer. A saved computer can be **edited**
  (name, address, account). Changing the address or the account forgets the saved password, so it is never sent to another computer.
- **Session options** are in four parts instead of one long list. The screen of the iPhone or iPad stays on during a session.
- **Orbs choose their colours themselves.** Every code brings new ones; the colour picker is gone. While the scanner opens, an orb rests in the
  circle and gives way to the camera.
- Fix: on an iPad the App Mode window could come back alone, without a way to the list of computers. It has one now.
- Shorter words everywhere: explanations of features are gone, warnings about security stay.
- **The orb is just a globe now.** Its code can no longer be seen: no rings, no clusters, no gold markers, no dark gaps. It is an airy globe
  of fine dust with ridges that drift and breathe, and the code is a slight trade of red for green at equal brightness
  (`docs/pairing.md`). In simulated scans it is read in about 0.4 s.
- **Scanning is faster and copes with bad conditions.** The whole message is now one soft-decoded code: poor pictures add up instead of being
  thrown away. In simulated scans a code is read in about 0.4 s instead of 1.2 s, and also with a reflection on the screen, a finger over the
  rim, a shaking hand, colour stripes or half of the pictures lost. The look of the orb is unchanged. The checksum of a
  scanned message grew from 8 to 32 bits.
- **Six colours for the orb**: Glacier Gold, Aurora, Ember, Moonstone, Nebula, Jade. By default every new code wears another one, with a
  soft change of colour. A button (⌘R on the Mac) makes a new code at once.
- The ring and the check mark of a finished pairing are made of loose, living grains instead of solid lines. The orb is drawn larger and
  with crisper stars, at the full resolution of the screen.
- New orbs need the new scanner: update Screon on the iPhone or iPad and on the Mac together. The new scanner still reads old orbs.
- **One Mac app: Screon.** Screon Helper (App Mode) and Screon Link (encrypted Screen Sharing) are now one app, version 0.4.0, with a window
  (Overview, Devices, Permissions, Settings) and a compact menu bar panel. It keeps the helper's bundle identifier, so permissions
  already granted and App Mode pairings stay. Devices paired with Screon Link have to scan an orb once more.
- **The orb replaces the QR code.** App Mode is set up by scanning the same orb. The QR code, the animated visual code (`VisualCode`) and
  the copied pairing link are gone; six digits remain for a device without a camera.
- The Mac app rests when nobody is connected: it no longer reads every window of the Mac each second. Measured idle on one Mac:
  0.11 s of CPU time per minute instead of 0.71 s, and 48 MB instead of 102 MB for the two apps together.
- Fix: the Mac app stayed without a window while macOS asked for Keychain access.
- App Mode, the session settings sheet, Tailscale and everything else from the beta branch are now in the same app as the orb, the tunnel,
  drag lock and Hold.
- security: an App Mode invitation is sent only to a device that has just scanned the orb on screen, over the encrypted connection, once.
- **An orb is read only inside the circle.** The scanner used to read an orb anywhere in the camera picture. It now looks only around the
  circle on screen, refuses an orb that is outside, cut off, too small or too large for it, and says which way to move.
- **Success looks the same on both screens.** When a pairing or a transfer finishes, the orb on the Mac and the orb on the iPhone or iPad
  burst and condense into a ring with a check mark at the same moment. The scanning device used to go black. Reduce Motion shows the end
  state at once. The animation carries no data (test `successAnimationCarriesNoData`).

- Screon Helper 0.3.2 (build 9): App Mode works with Macs on macOS 15 and 26 (QUIC one-way streams, issue #7), and the helper no
  longer aborts when a window resize is cancelled in builds made with Xcode 26 (issue #6). Helper 0.3.1 announces it.
- App Mode over QUIC: on macOS 15 and 26 no window, input or audio stream could open (iPadOS 26 not checked), so App Mode showed
  no windows there; only macOS 27 worked. Those one-way streams were created with newly made QUIC options, which these systems
  refuse with "Network is down"; they now use options derived from the connection's own (issue #7). A failed stream now reports
  its underlying error.
- Helper: built with Xcode 26.6, the helper aborted ("freed pointer was not the last allocation") when a pending window resize was
  cancelled, e.g. the iPad disconnected right after resizing a window. The stage and the capture engine now call `Task.sleep` directly
  instead of through a stored default closure (issue #6). Releases built with Xcode 27 were not affected.
- Screon Helper 0.3.1: the update check works. 0.3.0 shipped without the update public key, so it never checked; 0.3.1 embeds the
  key and reads a signed manifest from a fixed release (`helper-update`) instead of `releases/latest`, so releases of the iOS app
  no longer hide it. Install 0.3.1 by hand once; later versions are announced by the helper. `scripts/publish-helper-release.sh`
  publishes a notarized image, signs the manifest and updates the channel.
- Pairing: new animated visual code, Screon's own format (`docs/visual-code.md`). The Mac shows the pairing link as dots on a dark plate,
  a few frames in turn, and Screon on the iPad or iPhone reads them with the camera (any angle, some tilt). The standard QR code stays
  as a fallback ("Show Standard QR Code") and the camera reads both. The Mac shows a new code every 60 seconds while the window is open.
  The decoder refuses a picture that would map a cell to an infinite or huge position instead of trapping (test `extremeTransformsAreRefusedNotTrapped`).
- Helper: the pairing window is dark and, like pairing an Apple Watch, shows the QR code in a glowing frame with a cloud of lights
  circling it; on success the cloud draws in, turns green and the frame shows a check mark. Reduce Motion stops the animation.
- App Mode: the Menus button and the iPad menu bar were always empty because the iPad never offered the `menus` capability, so the
  helper ignored every menu request. It is offered now.
- App Mode: a Mac window that changes size no longer shows a zoomed, cropped picture (the stream layout is applied only to a picture of
  the same size); on iPhone, rotating the device or showing the keyboard no longer resizes the Mac window.
- App Mode: the window list sheet shows each app's icon, and a swipe to the left offers Close for a window (never closes on a full swipe).
  Running apps in the launcher get a swipe to Quit.
- App Mode launcher is a grid of icons in a wide window (iPad) and a list in a narrow one (iPhone); settings and pairing sheets are
  form-sized on iPad.
- Pairing: the camera fills the screen with a framed viewfinder (animated corners, sweeping line, light button, haptic and a check mark
  when the code is read), with Scan / Paste / Code as a bar under it.
- Network settings: a saved Tailscale token stays visible as a row (last four characters) with Check, Replace and Remove; a token typed
  but not saved is saved when the sheet closes, and it can be shown while typing.
- The "…" button of a session (Screen Sharing and App Mode) opens a bottom sheet instead of a system menu: icon and title on the left,
  the current value on the right (tap it for a menu of the other values), switches for on/off settings, and a full-width red
  Disconnect (App Mode: Close this window) button at the foot. The disconnect button of the toolbar and the sidebar is now a red
  fill with a white icon.
- App Mode: the Mac app's menus open from the Menus button as a sheet that asks the Mac when it opens and again until it answers, and
  asks again when the link comes up. Before, a menu requested while the link was still connecting was never sent and stayed empty.
- Extra keys: every key is the same 44 × 40 cap (esc, tab, home, end, pg↑, del and the arrows no longer differ in width), the
  clipboard keys share one icon size, and the sidebar keys match them.
- Every control gives haptic feedback: buttons and keys tap when pressed, pickers and switches tick when they change (rule in
  `.claude/rules/design-system.md`, checked by `DesignRulesTests`).

- Design system: one look for the whole app (`DesignSystem.swift`, rules in `.claude/rules/design-system.md`). Everything that floats
  over a remote screen is now dark and opaque with a hairline edge (no more grey frosted glass that washed out over a bright Mac
  screen), every icon is monochrome (blue only marks what is selected), all keys share one shape (modifiers, esc, tab, arrows,
  clipboard, sidebar), round buttons are one 44 pt style, corners are continuous with radii from one table, and the Windows
  sheet on iPhone is an opaque surface lighter than the black behind it instead of melting into it.
- The Mac picture has rounded corners (12 pt for the whole screen, the window's own radius in App Mode), which also hides the white
  or black wedges the Mac leaves in a window's corners.
- Deleting a computer from the list asks first and says what goes and what stays on the Mac (the pairing is still listed there).
  A full swipe no longer deletes.
- Each computer in the list has quick actions at the end of its row: Screen Sharing and App Mode. A computer whose App Mode is not
  set up shows a "set up" icon and opens the setup.
- Availability: the list now probes the Screen Sharing port of every saved computer (its own address and the ones its helper
  offered) and marks the ones that answer, instead of only trusting Bonjour, so computers reached over Tailscale show as available.
- Tailscale: computers on a tailnet get a black tile instead of the blue one, and the list says "Tailscale" (or that Tailscale is not
  connected). The network a computer was found on is saved with it. With an API token saved under Network (Keychain only, sent only to
  api.tailscale.com), the Macs of your tailnet that answer on Screen Sharing are listed under "On Tailscale" even before you save them.
- Fix: a hang in the App Mode TCP fallback (a lock held while a waiting task was resumed could deadlock with cancelling that task),
  found by sampling a test run that never ended; and the approval-race tests no longer depend on the order of two unrelated events.

- Fix: waits in the App Mode link (one-shot results, stream inboxes, the TCP fallback's stream reads) now end when their task
  is cancelled. Before, a cancelled task could wait forever, so shutting a session down did not stop it and a test run could
  hang for hours; replaced window and audio readers now drain their stream instead of being cancelled.
- Fix (Screon Helper 0.3.0 build 5): build 4 quit as soon as an iPhone or iPad opened a window (the capture background colour
  was freed while the stream copied its configuration), and could quit at launch or after a change in its window when several
  apps were tracked at once (the observer thread was started twice). Both are fixed, with regression tests.

- The helper release workflow now signs, notarizes and staples the disk image too, keeps the image and the signed update
  manifest as a run artifact, and publishes the GitHub Release only when `publish` is checked.
- Screon Helper 0.3.0 (build 4): fills a window's transparent rounded corners with black (no more dark wedges on the iPad),
  re-sends a key frame when its stream config could not go out, and finishes a window's old stream before opening the new
  one when the iPad re-subscribes.

## 0.3.0 — 2026-10-16 (TestFlight beta, build 6)

- The App Mode fixes on the Mac side (black window corners, a key frame re-sent when its stream config could not go out, a
  re-subscribed window stream replaced in order) need Screon Helper newer than 0.2.0 build 3; the iPad-side fixes work with
  build 3 already.

- Network: Screon now follows the device's network. Offline, it says so at once instead of timing out, and a dropped session
  waits for the network without using up its reconnect attempts. A session is reconnected right away when the device switches
  between Wi-Fi and mobile data or comes back after an outage of 3 s or more (shorter drops are left to the connection).
- Tailscale: Screon detects when Tailscale is connected on the device and shows it under Network (new button in the computer
  list), with a Use Tailscale switch. Tailscale addresses are skipped when they cannot answer, tried first on mobile data, and a
  Tailscale address typed for Screen Sharing explains what to do when Tailscale is off. An App Mode window that can only reach
  its Mac through Tailscale reconnects by itself once Tailscale connects.
- Cursor styles replace only the Mac's arrow: the text I-beam, resize arrows, the pointing hand and the crosshair stay the
  Mac's own, so you still see what a click will do.
- App Mode launcher: a failure that needs you (pair again, Tailscale) no longer shows a spinner, and Try again appears only
  where it can help.

- Fix: the Mac screen was partly hidden by the device. The iOS status bar sat over the Mac menu bar, and the notch or Dynamic
  Island, the home indicator and the rounded display corners covered the Mac's corners and Dock. The status bar is now hidden
  during a session, Fit keeps the whole Mac screen clear of them, and in Fill or zoomed in the covered edges can be dragged into
  view.
- Fix (App Mode): Mac windows showed dark wedges at their rounded corners; the letterbox is now black like the corners.
- Fix (App Mode): resizing or re-subscribing a window could drop the whole link ("reconnecting" on every window). A QUIC
  window stream the Mac finished was taken for a read error, and a replacement stream that arrived first was rejected.
- Fix (App Mode): a window could stay frozen on its last picture when the key frame after a reconnect or resize was lost; the
  iPad now keeps asking (rate-limited) and the helper re-sends one when its stream config could not go out.
- Fix (App Mode): a dead link (Wi-Fi change, Mac asleep) was not noticed for a minute or more; it is now closed and reconnected
  when pings go unanswered for about 35 s, and probed at once when the app returns to the foreground.
- Fix: closing a Screen Sharing window left its session running in the background; a write error left the screen frozen while
  the toolbar still said "Controlling"; key releases sent just before disconnecting could be lost, leaving a modifier stuck on
  the Mac; returning to the app during a failing reconnect attempt no longer waits out the full backoff.
- On iPhone, the full-desktop view no longer has a Done button floating over the session toolbar: Disconnect closes it.
- Session controls stay dark in Light Mode, wrapping banners use rounded rectangles, floating cards share continuous 18-point
  corners, and the "Gestures on Mac" options are disabled with servers that do not support them.

- Cursor styles: the session menu has a Cursor submenu where you can keep the Mac's own pointer or pick one of six Screon
  arrows (filled or outlined, plain or with click rays, dots, a dashed or a dotted ring). The arrows are drawn as vectors
  at high resolution with a white halo, so they stay sharp and visible on dark and light content; App Mode windows use the
  same choice. When the Mac hides its pointer, the chosen arrow is hidden too.
- iPad pointer: with a mouse or trackpad, the round iPadOS pointer can be replaced by one of the same six arrows on the app's own
  screens (Pointer menu in the computer list's toolbar). Buttons keep their hover effect, and the Mac screen still shows the
  Mac's cursor.
- Fix: in the session's options menu the item icons were tinted white (the toolbar button's colour) while their text was
  dark, so the icons were almost invisible in Light Mode. Icons now follow the text colour.

- Screon Helper has the Screon app icon, and is distributed as a Developer ID-signed, notarized download (0.2.0, build 3).

- Fix (App Mode): on iPhone, a window opened and was immediately shown as "closed on the Mac". A tooltip of the Mac app (a
  tiny window Accessibility reports as a window) counted as a new window, and the iPhone switched its only screen to it just
  before it vanished. The helper no longer treats popup-sized or popup-layer windows as windows, and on iPhone new Mac
  windows only get a badge instead of replacing the window being used.

- Fix (Screon Helper): a window opened on the iPhone or iPad loaded and was then shown as "closed on the Mac" at once. Moving it
  onto the virtual display gave it a new Accessibility element, which the helper took for a new window. Windows are now
  identified by their window-server number, and the virtual display is off by default until it is proven on more Macs.

- Fix (Screon Helper): every Mac app showed "0 windows" and no window could be opened with the release build of the helper:
  an optimizer-only bug attached every window to pid 0. Windows now list and stream correctly.
- Fix (Screon Helper): opening a window that is minimised on the Mac showed "Waiting for the first frame" forever; the helper
  now restores it first, because a minimised window delivers no frames.

- App Mode over Tailscale (or another VPN): the helper's pairing code and window now include its Tailscale address (100.x)
  next to the LAN ones, and a paired iPhone or iPad remembers every address and tries them in turn when it reconnects, so App
  Mode keeps working away from the home network. Devices paired earlier need to pair again once to learn the extra address.

## 0.2.0 — 2026-10-16 (TestFlight beta)

- Screon Helper 0.2.0 (build 2), the same version as the iOS app.
- Fixes from testing App Mode on a real iPad and Mac: the helper starts on a real Mac (its identity lives in the login
  keychain), windows actually stream (capture uses the window-server number), the helper keeps a well-known port so a paired
  iPad reconnects after a restart, pairing waits while iOS asks for Local Network access, the launcher says when the helper
  lacks permissions, and the helper's pairing window offers Copy Link and shows the Mac's address and port.
- **App Mode (beta, iPadOS 26, needs the Screon Helper on the Mac):** individual Mac windows as iPad windows over a pinned,
  mutually authenticated link (QUIC, TCP+TLS fallback). Set up from a saved computer by scanning the pairing code, pasting its
  link or comparing six digits; pairing is approved on the Mac and can be revoked there. RFB mode is unchanged.
  - Windows: each Mac window in its own iPad window (or as tabs) with video, child menus and popovers, a local cursor, touch,
    Apple Pencil (pressure, tilt, hover), mouse, trackpad and keyboard input, and input methods such as Vietnamese Telex.
  - Launcher: running apps with window counts, recent and installed apps, search, cached icons; an open window comes forward
    instead of opening twice; iPad windows follow the Mac window and resize it once you stop dragging; windows are found again
    after a reconnect, a helper restart or a relaunch; on iPhone one window at a time with a switcher.
  - Menus and shortcuts: the Mac app's menus in the iPad menu bar and a "Menus" button, Mac key equivalents as shortcuts, ⌘W
    setting, window actions (close, minimise, zoom, exit full screen, show on full desktop), new windows open or show a badge.
  - Sound (48 kHz PCM, 20–40 ms adaptive jitter buffer), clipboard sync (text, RTF, HTML, PNG; password-manager content never
    sent), file drop onto a window (the Mac opens only plain documents), per-computer streaming settings.
  - Clear messages when the Mac is locked, a permission is missing, a window cannot stream, the device was removed or the apps
    need updating.
- **Screon Helper** (macOS menu bar app): shows who is connected, pairs iPads with a QR code or six digits (approved with Touch ID
  or the account password), renames and revokes paired iPads, guides through the macOS permissions, can open at login, and tells
  you when a newer helper is released (signed manifest; nothing is installed automatically).
- Security (App Mode):
  - Pairing secrets are single use, bound to the TLS transcript, scoped to the pairing method the Mac user opened, one pairing at
    a time, rate-limited per address; six-digit pairing is a human comparison, never derived on the wire.
  - A revoked or disconnected device can no longer act on messages it had queued; one host cannot hold every handshake slot;
    an extra iPad beyond the session limit is refused before it is welcomed (close code 9).
  - The helper injects input only into the session's own windows when they are verifiably topmost (unknown windows and other
    apps' overlays fail closed); keys go only to a window of the session; ending one iPad's session releases only its input.
  - Received files open only as allow-listed documents, with an app that declares it opens them, never with apps that run code,
    never macro-enabled Office or SVG files, and never without the quarantine mark.
  - Images and video from the helper are bounded before decoding; only PNG/JPEG are accepted for surfaces and cursors.
- New packages `LinkProtocol`, `LinkTransport`, `WindowKit`, `HelperCore`, the `mock-link-helper` test tool, and a manual
  helper release workflow (Developer ID, notarization, signed update manifest).
- Fix: a pairing offer and a resume token issued in the same instant are evicted oldest first; file names in transfers are
  validated on Unicode scalars (combining marks can no longer hide a leading dot).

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
