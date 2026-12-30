# iPad Control & Console Mode Plan

This document specifies the wide-window iPad session layout, multi-finger Mac gestures, and Console Mode (on-screen game controls and physical game controller support) for Screen Sharing (RFB) sessions. All new input logic lives in `Sources/InputKit` and produces protocol-neutral `InputIntent`s so App Mode can reuse it later.

## 1. Wide-window iPad layout (`>= 760 pt`)

- **Threshold**: `DeviceProfile.wideWidth = 760 pt`. Windows narrower than `760 pt` (iPhone, iPad Slide Over, narrow Split View, compact Stage Manager) keep the existing phone/compact layout unchanged.
- **Keep the Mac picture large**:
  - The floating top toolbar stays compact.
  - When the Sidecar-style sidebar is shown (`.leading` or `.trailing`), utility buttons (Disconnect, Keyboard, Extra keys, Console) sit at the top, and thumb-reachable controls (`Undo`, `esc`, `⌘`, `⌥`, `⌃`, `⇧`) anchor to the **lower half** so the left (or right) thumb reaches them naturally while holding the iPad with two hands.
  - In wide windows (`>= 760 pt`, both landscape and portrait) outside Console Mode and outside View-only mode, a compact **lower-right thumb pad** (mirrored to lower-left if the sidebar is on `.trailing`) sits in the bottom corner with **Left** and **Right** hold-to-click mouse buttons (`PressControl`), plus a quick Console Mode toggle.
- **Two-handed hold + point**:
  - Sidebar modifiers and thumb-pad mouse buttons use `UIControl` touch tracking (`PressControl`), which does not compete with `ScreonView`'s gesture recognizers.
  - One thumb can hold a modifier (`⌘`, `⌥`, `⌃`, `⇧`) or a mouse button (`Left`, `Right`) while the other hand or Apple Pencil points and drags on the Mac screen.
  - `TouchMapper` merges externally held mouse buttons into every pointer move/drag and clears them on `releaseAll()`.

## 2. Large-screen gestures & conflict analysis

- **New three-finger swipes** (enabled on wide/iPad screens when controlling; disabled in View-only and while Console Mode is active):
  - **3-finger swipe up** → Mission Control (`⌃↑`: Control + Up Arrow)
  - **3-finger swipe down** → Application Windows (`⌃↓`: Control + Down Arrow)
  - **3-finger swipe left** → Next Space (`⌃→`: Control + Right Arrow)
  - **3-finger swipe right** → Previous Space (`⌃←`: Control + Left Arrow)
- **Why 3-finger swipes do not collide**:
  - **iPadOS system gestures**: App switching and Home use 4–5 fingers or the bottom Home indicator. iPadOS 3-finger text-editing gestures (undo/copy/paste) are already disabled on `ScreonView` via `editingInteractionConfiguration = .none`.
  - **Existing Screon gestures**: 1-finger tap/pan/long-press (`maxTouches = 1`), 2-finger tap/pan/pinch/rotate (`min/maxTouches = 2`), Apple Pencil (`.pencil`), and indirect mouse/trackpad (`.indirectPointer`) are untouched. The 3-finger recognizer uses `min = 3, max = 3` and `allowedTouchTypes = [.direct]`, requires a clear movement threshold (`>= 48 pt`) with a dominant axis (`1.5×`), and fires at most once per gesture.

## 3. Console Mode

### On-screen layout
- Rendered over the Mac screen in solid Graphite Monochrome (`DesignKit`), keeping the center of the Mac picture clear.
- Controls: **Left stick**, **Right stick** (or **Look pad** touch surface), **D-pad** (4/8-way), **4 face buttons** (`A`, `B`, `X`, `Y`), **shoulders** (`L1`, `R1`), **triggers** (`L2`, `R2`), and **menu buttons** (`Menu`, `Options`).
- Every control uses UIKit multi-touch tracking (`UITouch` identity per control) so multiple controls (e.g., Left stick + Right stick + R2 + A) can be held simultaneously.
- When a physical controller (Xbox, PlayStation, MFi via `GameController`) connects, on-screen controls step aside automatically while the controller drives the same mapping engine.

### Presets & control-to-key map

| Control | WASD + Mouse (default) | Arrow Keys | Desktop Pointer |
|---|---|---|---|
| Left stick | `W` / `A` / `S` / `D` | `↑` / `←` / `↓` / `→` | Mouse pointer |
| Right stick / Look pad | Mouse pointer | Mouse pointer | Scroll |
| D-pad | `↑` / `←` / `↓` / `→` | `↑` / `←` / `↓` / `→` | `↑` / `←` / `↓` / `→` |
| `A` / `B` / `X` / `Y` | `Space` / `C` / `R` / `E` | `Space` / `X` / `Z` / `C` | `LMB` / `RMB` / `Return` / `Backspace` |
| `L1` / `R1` | `Q` / `F` | `Shift` / `Return` | `⌘` / `⇧` |
| `L2` / `R2` | `RMB` / `LMB` | `A` / `S` | `⌃` / `⌥` |
| `L3` / `R3` (physical) | `Shift` / `V` | `Shift` / `Space` | `LMB` / `RMB` |
| `Menu` / `Options` | `Escape` / `Tab` | `Escape` / `Tab` | `Escape` / `Tab` |

### Stick processing, key holds, and customization
- **Dead zone & response curve**: Radial dead zone (`0.05...0.45`, default `0.15`), rescaled to `0...1`, shaped by a power curve (default `1.6`), scaled by sensitivity (`0.25...3.0`, default `1.0`).
- **Digital key hysteresis**: Stick-to-key axes engage at `>= 0.45` and release at `<= 0.30` to prevent chatter near the threshold. Diagonals hold both keys simultaneously (e.g., `W` + `D`).
- **Real key down/up, no auto-repeat**: `ConsoleEngine` reference-counts active keysyms and mouse buttons across all controls so overlapping bindings emit one `isDown: true` on `0 → 1` and one `isDown: false` on `1 → 0`.
- **Customization & untrusted persistence**: Users can remap any control, adjust stick sensitivity and dead zone, adjust control scale (`0.75...1.35`) and vertical/horizontal placement, switch Right stick between Stick and Look pad, and toggle left-handed side swap. Saved JSON is validated on load with strict bounds and falls back to the default preset if malformed.

### Safety: no stuck input
`ConsoleEngine.releaseAll()` releases every held key (in reverse press order) and mouse button, emitting exact matching releases through `SessionController.sendUserInput`, whenever:
1. Console Mode closes
2. A preset or binding changes
3. A physical controller disconnects
4. The session disconnects or reconnects
5. The app enters the background
6. The window loses focus (`sceneDidDeactivate` / `sceneWillDeactivate`)
7. View-only mode is turned on (Console Mode sends nothing while view-only)

## 4. Honest limits

- **Absolute pointer only**: RFB `PointerEvent` carries absolute screen coordinates `(x, y)`, not relative hardware mouse deltas (`dx, dy`). Games that lock or capture the mouse pointer for 3D camera rotation (first-person shooters, some 3D engines) may hit screen edges or fail to turn the camera continuously.
- **Keyboard and mouse emulation only**: The remote Mac sees standard keyboard keys and mouse events, not a virtual HID game controller. Games that require a native gamepad API without keyboard/mouse support cannot be controlled as a gamepad. Screon does not install or emulate a virtual controller driver on the Mac.
