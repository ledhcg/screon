# UI redesign plan

Status: **built** on 2026-12-22 (all phases), then recoloured to
[Graphite Monochrome](graphite-design-system.vi.md), which replaces the teal accent and the colours of section 3; the standard that came out of it is `.claude/rules/design-system.md`, and what was checked is in
[`app-status.md`](app-status.md). The audit below describes the app before it. Goal: every surface and control of Screon (iPhone, iPad, Mac) drawn by Screon itself, one modern look, and no
text, icon or background that is hard to read. **The orb does not change.**

Base: `main` at `2c14b6c`, audited on 2026-12-22 by reading the code, computing contrast ratios, and screenshots of the simulator (iPhone and
iPad, light and dark). Not photographed: the session options sheet, App Mode, the scan screen and the Mac app; findings about them come from the code.

## 1. What must not change: the orb

Frozen, byte for byte or pixel for pixel:

| Frozen | Where |
|---|---|
| Hidden code, its strength, timing and scanner | `Sources/OpticalLink/` |
| The globe, its six palettes, colour change, success animation (ring and check mark) | `Sources/OpticalLink/`, `Sources/HaloDisplay/` |
| The night background behind an orb (`0.008, 0.035, 0.043`) | `Style.night`, `ScanView`, `SendComputersView` |
| Place and size of the orb, aiming circle and progress ring | `ScanView`, `SendComputersView`, `PairingView`, `OverviewPage` |

Only text and buttons *around* the orb get the new style, and nothing is drawn over it, dimmed, blurred or tinted. The scanner finds the globe by its outline
against the dark, so any light added near it is a functional risk, not only a visual one.

Guards, built **before** any other work (phase 0):

1. A test with a fixed hash of the palettes and of the sprites `SphereParticleField` writes at fixed times, with and without a code.
2. Layout tests for the frame of the orb on every screen that shows one, at fixed window sizes.
3. `Tools/orb-benchmark/run.sh` before and after: same results.
4. Every phase ends with `git diff --stat main -- Sources/OpticalLink Sources/HaloDisplay`, which must be empty.

## 2. Audit

### 2.1 Colour defects

Target: 4.5:1 for text and 3:1 for icons and control edges; 7:1 for body text where possible
([Dark Mode, HIG](https://developer.apple.com/design/human-interface-guidelines/dark-mode.md),
[Sufficient Contrast criteria](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/sufficient-contrast-evaluation-criteria)).
"Measured" is read from screenshot pixels, "computed" from the colour values in the code or the nominal system values.

| # | Defect | Ratio | Where |
|---|---|---|---|
| C1 | White text or icon on the accent: selected keys, tabs, badges | 3.2 dark, 3.5 light (computed) | `ChromeRoundButtonStyle`, `KeyCapStyle`, `Sidebar`, `LauncherView:190,239`, `RemoteWindowScene:460` |
| C2 | Accent-coloured text on a light background (text buttons) | 3.5 on white, 3.2 on grey (computed) | sheets and lists |
| C3 | Grey help text on the grouped background | 3.3 (measured) | computer list, network settings |
| C4 | Grey second line of a row (account, address) | 4.0 (measured) | computer list |
| C5 | Placeholder of the address and token fields | 1.7 light, 2.5 dark (measured) | `ConnectionView`, `NetworkSettingsView` |
| C6 | Red error text on white | 3.6 (computed) | `ConnectionView:77,200,585`, `NetworkSettingsView:88`, `PairingViews:206`, `AppModeSettingsView:60` |
| C7 | Orange warnings on light, orange on an orange wash | 2.3 and 2.1 (computed) | `MainWindow:95`, `MenuView:64,71`, `ApprovalCenter`, `LauncherView:150` |
| C8 | Green as the only sign of "connected" or "available" | 2.2 on white (computed) | `MainWindow:212`, `MenuView:83`, `ComputerTile` dot |
| C9 | Dimmed controls at 40 %: the value of a disabled row cannot be read | 2.2 (computed) | `SettingsMenuRow` and others |
| C10 | A round button barely stands out from its bar, a row from its sheet | 1.3 and 1.1 (computed) | `Theme.chrome` on `chromeBar`, on `sheet` |

### 2.2 Inconsistencies

- The reveal-token eye is blue (1.9:1) although icons at rest are meant to be monochrome: `.foregroundStyle(.secondary)` inside a system button takes the button's tint.
- Switches are green on some screens and blue in a session. The launcher uses `Color.accentColor` in one place and `Theme.accent` in another.
- The ring around the availability dot is painted in `systemBackground`, but the dot sits on a card: in dark mode it shows as a black ring on grey.
- The night colour and the mint are defined three times (`Style`, `ScanView`, `SendComputersView`).
- The app and the Mac app have separate style files (537 and 45 lines) with nothing in common.
- Two worlds: hand-made dark chrome in a session, system lists everywhere else.
- Icons mix outlined, filled and two-tone glyphs in one row.
- On iPad the list is a stretched iPhone: rows run the full width and two thirds of the screen are empty.
- 26 fixed font sizes and no `ScaledMetric`: labels of keys, tiles and the Mac pairing window ignore the text size setting.

### 2.3 System UI in use today

| Kind | App | Mac |
|---|---|---|
| `List` / `Form` (and `Section`) | 11 (33) | 5 (12) |
| Navigation containers / toolbars | 10 / 9 | 1 / 1 |
| `.sheet` | 11 | 0 |
| Alerts and confirmations | 3 | 1 |
| `Menu` / `contextMenu` / `Picker` | 5 / 3 / 7 | 1 / 1 / 1 |
| `Toggle` | 7 | 5 |
| Text fields | 7 | 1 |
| `ProgressView` / `ContentUnavailableView` | 11 / 4 | 1 / 1 |
| Bordered buttons | 9 | 4 |
| Search / swipe actions | 1 / 3 | 0 |
| SF Symbols | 136 uses | 27 uses |
| Colours written into views | 50 | 25 |

About 75 different symbols are used across both apps.

## 3. Direction

**The orb is the only colourful thing in Screon.** Everything else is quiet: near-black ink, paper-like surfaces, one teal accent already used beside the
orb on the Mac. The interface steps back, the Mac picture and the orb stand out.

- **Flat and solid.** No glass, no blur, no gradients. Depth comes from one step of surface colour and one visible edge.
- **One geometry.** 4 pt grid; continuous corners 8 / 12 / 18 / 28; 44 pt hit areas; 52 pt rows.
- **One look, two themes.** Light and dark with the same layout; a choice of System, Light or Dark. Controls over a Mac screen are always dark.
- **Motion with a reason.** 160 ms for a press, 260 ms spring for a surface; Reduce Motion replaces movement with a fade.
- **Few words.** Long help text moves behind an info button; a screen says one thing.

### 3.1 Colour tokens

Views may only use these names. Each background has its own foreground, so an unreadable pair cannot be written by accident.

| Token | Light | Dark | For |
|---|---|---|---|
| `canvas` | `F3F5F6` | `070C0E` | behind everything |
| `surface` | `FFFFFF` | `12191C` | cards, sheets, bars |
| `raised` | `E8ECEE` | `1E272A` | buttons, keys, fields |
| `ink` | `0D1517` | `F2F6F7` | text, icons |
| `inkSoft` | `4A5659` | `B4C0C3` | second lines, help |
| `inkFaint` | `5E6A6D` | `95A2A5` | placeholders, disabled |
| `edge` | `7C888B` | `69777B` | edge of a control |
| `accent` / `onAccent` | `00666F` / `FFFFFF` | `61D4DE` / `04191C` | selection, primary action |
| `danger` / `onDanger` | `B3261E` / `FFFFFF` | `FF9189` / `2B0503` | errors, disconnect |
| `warning` | `7A4B00` | `FFC069` | warnings |
| `success` | `0B6B3C` | `5FE0A2` | available, done |

Computed lowest ratio over `canvas`, `surface` and `raised`:

| | `ink` | `inkSoft` | `inkFaint` | `accent` | `danger` | `warning` | `success` | `edge` | on accent | on danger |
|---|---|---|---|---|---|---|---|---|---|---|
| Light | 15.5 | 6.4 | 4.7 | 5.6 | 5.5 | 6.2 | 5.6 | 3.1 | 6.7 | 6.5 |
| Dark | 14.0 | 8.2 | 5.8 | 8.7 | 7.0 | 9.4 | 9.2 | 3.3 | 10.3 | 8.6 |

Rules: colour never carries a meaning alone (always an icon or a word as well); disabled means `inkFaint` and no edge, never opacity; Increase Contrast maps
`inkSoft` and `inkFaint` to `ink`. These values are a starting point: phase 1 looks at them on real screens before anything is built on them.

### 3.2 Type and icons

- Type stays **San Francisco**: it has every Vietnamese diacritic, optical sizes and Dynamic Type, and a bundled font would be a third-party asset. Seven
  styles (`display`, `title`, `heading`, `body`, `label`, `caption`, `mono`), all scaling with the text size setting.
- Icons become **Screon's own set**: about 75 glyphs, reduced to about 60, on a 24 pt grid, 1.75 pt round stroke, outlined; filled only while selected.
  They are drawn as vector paths in code, so they scale with text, need no asset and can be tested. Key glyphs (⌘ ⌥ ⌃ ⇧) stay text.

### 3.3 Components

All in a new package, `Sources/DesignKit`, shared by both apps.

| Component | Replaces |
|---|---|
| `SButton` (primary, quiet, danger, icon), `SKey` | bordered buttons, toolbar items, chrome styles |
| `SField`, `SSecureField` (label above, error below, clear and reveal) | `TextField` / `SecureField` looks |
| `SSwitch`, `SSegments`, `SChoice` (opens its own list), `SStepper` | `Toggle`, `Picker`, `Menu` |
| `SScreen`, `SBar`, `SSection`, `SRow` | `List`, `Form`, `Section`, navigation bars |
| `SSheet` (drag, stops, keyboard), `SDialog`, `SMenu`, `SToast` | `.sheet`, `.alert`, `contextMenu`, notices |
| `SSpinner`, `SProgress`, `SEmpty`, `SBadge`, `STile` | `ProgressView`, `ContentUnavailableView`, tiles |

Each component ships with: light, dark, Increase Contrast, pressed, focused, disabled; VoiceOver label, value and trait; Dynamic Type up to the accessibility sizes;
haptic; keyboard and pointer focus. A custom control loses what the system gives for free
([an accessibility audit of SwiftUI controls](https://www.deque.com/blog/swiftui-accessibility-goodies-gotchas-part-2/)), so custom controls present themselves as
the standard one through `accessibilityRepresentation`.

### 3.4 What has to stay system

These cannot be replaced, or not without taking something from the user:

- Permission prompts, Face ID / Touch ID, Keychain, password AutoFill, the keyboard, the file picker and the share sheet.
- `PasteButton`: the only way to paste without the "Allow Paste" question. It keeps its own button and gets the surface of a key.
- The caret, selection and input methods of a text field: `SField` draws everything around a system text field. Rebuilding these would break Vietnamese input.
- Window controls and the menu bar on iPad and Mac, and the Mac's menu bar icon.
- The preview layer of the camera.

## 4. Screens

### iPhone: computers

```
┌──────────────────────────────┐
│ Screon                 ◎  ⚙︎ │   ◎ scan an orb   ⚙︎ settings
│                              │
│ ┌──────────────────────────┐ │
│ │ ▣  Mac mini   ● Available│ │   the whole card connects
│ │    alice · Local network │ │
│ │ [ Screen ]  [ Windows ]  │ │   the two modes, with words
│ └──────────────────────────┘ │
│ ┌──────────────────────────┐ │
│ │ ▣  Studio     ○ Not seen │ │
│ └──────────────────────────┘ │
│ Nearby                       │
│  ▣ Office Mac         Add  › │
│                              │
│ (  +  Add a computer       ) │   address entry moves to a sheet
└──────────────────────────────┘
```

- The mode buttons get words: today they are two similar icons without a label.
- A long press opens `SMenu`: edit (name, address, account: missing today), password, streaming, pair again, delete.
- Availability is a word and a dot. No help text on the first screen; the empty state explains how to begin.

### iPad: computers

A 320 pt list on the left, the chosen computer on the right: large tile, status, both modes, last used, settings of that computer. In a narrow window
it falls back to the iPhone layout.

### Session

```
        ┌───────────────────────────────┐
        │ ● Mac mini  ⌨  ⇥  ✥  ⋯   ✕    │   dock: top or bottom, collapses to a pill
        └───────────────────────────────┘
```

- Every control over the picture has a visible `edge` and `ink` icon; selected means accent fill with `onAccent`, not white on blue.
- Options open in `SSheet`, in four tabs: Control, Picture, Gestures, Clipboard. Today it is one long list of 16 rows.
- Warnings are `SToast`: warning icon, text in `ink`, dismissable. Today the whole sentence is orange and stays.
- Sidebar and key bar use the same `SKey`; their size and place do not change, so nobody has to relearn them.

### App Mode

Launcher as a grid with search; running apps first. Window tabs, switcher and menus take the session components.

### Pairing (iPhone, iPad, Mac)

The orb scene stays as it is. The buttons, the text, the steps and the six-digit view get the new components, on the same night background.

### Mac app

Own sidebar and pages (Overview, Devices, Permissions, Settings), the menu bar panel and the approval window from the same components at desktop density
(28 pt controls, hover states, focus rings, ⌘-shortcuts shown). The window keeps its system title bar buttons.

## 5. Phases

Each phase is one branch, ends usable, and is released only when both themes and both languages were looked at.

| Phase | Content | Done when |
|---|---|---|
| **0. Guards** | Orb guards of section 1; screenshots of every screen in light and dark as a baseline; the shots test runs on iPhone too (its two session cases need `RFB_TOOLBAR_COLLAPSED=0` there) | the guards fail when a palette is changed on purpose |
| **1. Colour repair** | `DesignKit` with the tokens and contrast tests; replace all colours in the *existing* views | C1 to C10 fixed; no raw colour outside `DesignKit` |
| **2. Components** | Section 3.3 and the icon set, with a gallery screen in debug builds | every state in the gallery, both themes, largest text size |
| **3. Computers, sign-in, settings** | iPhone and iPad layouts, edit a computer, network settings | UI tests pass; no `List`, `Form` or system alert left there |
| **4. Session** | dock, key bar, sidebar, options, toasts | `run_input_test.sh` unchanged: ALL MATCH |
| **5. App Mode** | launcher, tabs, switcher, menus, file card | App Mode end-to-end against the mock helper |
| **6. Pairing frames** | everything around the orb | orb guards and benchmark unchanged |
| **7. Mac app** | main window, panel, approval | looked at in both themes; idle CPU not above today's 0.11 s per minute |
| **8. Clean-up** | remove old styles, rewrite the rules file, README pictures | the rule tests forbid system controls |

Phase 1 comes first on purpose: it fixes what is hard to read now, in small steps, without waiting for the redesign.

### Tests

- `DesignKitTests`: every permitted pair of tokens is computed and must reach its target, in light, dark and Increase Contrast. An added colour without a pair fails.
- `DesignRulesTests` grows a list of forbidden names (`List(`, `Form`, `.alert(`, `Toggle(`, `systemImage:`, `Color(red:` …) per finished folder, so a phase cannot slip back.
- The accessibility audit of XCUITest (`performAccessibilityAudit`: contrast, hit area, clipped text) on every screen.
- Screenshots at 390 pt, iPad portrait, landscape and a narrow window; English and Vietnamese; default and largest text size.

### Rules that have to change

`.claude/rules/design-system.md` says that screens follow the system look, that the accent is system blue and that tiles are blue or black. This plan replaces those
sections (phase 1 for colour, phase 8 for the rest). Its rules on haptics, hit areas, continuous corners and asking before deleting stay.

## 6. Risks

| Risk | Answer |
|---|---|
| Own sheets, menus and lists behave a little differently from what people know: back swipe, keyboard avoidance, drag to dismiss | Build them first in the gallery, compare with the system on a real device; keep the system's *behaviour* (gesture navigation, scroll view, text input) under Screon's *look* |
| Accessibility gets worse than today | A component is not done without the list in 3.3; audit in CI |
| Long lists get slow | `ScrollView` with `LazyVStack`; measured with 200 computers |
| Every OS version can break hand-made controls | No private API, no copies of system animations; UI tests on iOS 18, 26 and 27 |
| Large change while App Mode and the new orb are not yet proven on real devices | Try both on devices before phase 4 and phase 6 |
| The accent is close to one of the orb's colours | It is never drawn on the orb; the palette picker keeps its own look |

## 7. Decisions

Taken: teal accent; an icon set of our own; the pairing screens keep the orb and get new words and buttons. Added: nobody chooses the colours of an orb
any more, and an orb rests in the circle while the scanner opens. The questions were:

1. **Accent**: teal as in 3.1 (recommended: already Screon's colour beside the orb), or keep a blue, darkened until it is readable.
2. **Icons**: own set (as planned), or keep SF Symbols and save most of the drawing work.
3. **Pairing screens**: restyle the text and buttons around the orb (as planned), or leave those screens untouched altogether.
4. **Start**: phases 0 and 1 (recommended), then a look on real devices before phase 2.
