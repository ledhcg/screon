# Design standard

**Graphite Monochrome.** The maintainer's specification is [`docs/graphite-design-system.vi.md`](../../docs/graphite-design-system.vi.md) (in Vietnamese); this file is the
working standard made from it, and says where the app goes its own way. The look of Screon lives in **one package**: `Sources/DesignKit`, shared by the iPhone/iPad app and the Mac app. Views put its pieces together and
draw nothing themselves: no raw colour, size, radius, icon or animation. What is missing is added to the package first.

## Principles

1. **The orb is the only colourful thing.** Everything else is graphite, black, white and silver. No teal, cyan or mint, no tinted grey.
2. **Solid, not glassy.** No blur, material, gradient or glow. Steps of surface colour and space give depth; an edge only where something is entered.
3. **One thing per screen.** One primary button; what is rarely needed sits behind one tap.
4. **Say it with the control, not beside it.** See "Words".
5. **It answers at once.** Every touch moves something and is felt.

## The orb is frozen

`Sources/OpticalLink`, `Sources/HaloDisplay/HaloRenderer.swift` and `HaloView.swift`, the night background (`Paint.night`), and the place and size of an orb do not
change for looks. The guide ring around it is neutral. Nothing is drawn over it, dims it or tints it. Its colours come with each code by themselves; **nobody chooses them**.
`OrbFrozenTests` fails when an orb looks different.

## Colour

- Only `Paint` names. Text and icons: `ink`, `inkSoft`, `inkFaint`, or a state (`danger`, `warning`, `success`). On a filled control: `onAccent`, `onDanger`.
- `accent` is near black on light and near white on dark: the one primary action, a switch that is on, a key that is held. A chosen segment is `segment`, a chosen row `selected`.
- Green is only for a computer or device that is really there, amber for limits and warnings, red for errors and for what deletes or ends something. A dot takes its
  colour from `Paint.dot` and always has a word beside it.
- Text reaches 4.5:1 on every surface, edges of fields and switches 3:1, more with Increase Contrast. `PaintTests` computes every pair and that every grey is neutral.
- Colour never carries a meaning alone: an icon or a word says it too.
- Icons at rest are `ink`; a tile behind one has no edge.
- Disabled is `inkDisabled` on `accentDisabled`, never opacity.
- Over a Mac screen and around an orb everything is dark (`alwaysDark`, `dock`), in any theme. Elsewhere the theme is System, Light or Dark (`ThemeChoice`).

## Shape and size

- 4 pt grid. Continuous corners from `Metrics.Radius`. A capsule holds one line; text that can wrap sits in a rounded rectangle.
- Hit area 44 pt (28 pt with a pointer on the Mac). Rows 52 pt (40 pt). Buttons 48 pt, secondary 44 pt (32 pt). Keys are one size.
- Content is at most 640 pt wide. From 760 pt on, the computer list is a sidebar.

## Type and icons

- `type(.display … .mono)`; never a fixed font size outside the package. Everything survives the largest text size: rows stack, nothing is cut.
- Icons come from `Icon`, drawn by us (`Tools/icons/icons.json`, 24 pt grid, 1.75 pt round lines). No SF Symbols. One icon has one meaning everywhere.

## Motion

| Use | `Motion` |
|---|---|
| finger or pointer down | `press`, 0.10 s, scales to 0.98 (a key goes down 1.5 pt) |
| icon on press | `iconCycle`, 0.42 s with per-part timing, or 0.15 s fade with Reduce Motion |
| a value changes (switch, segment, selection) | `change`, 0.17 s |
| a sheet, menu or dock comes or goes | `surface`, 0.26 s |
| something good happened | `delight`, 0.32 s |

- Button styles and standalone `KeyCap` set `iconPressed` for their labels. `IconView` starts one cycle on the down edge. Release leaves it running and another press restarts it.
  Keep actions immediate. Icons outside controls stay still unless explicitly drawn on arrival.
- In `Tools/icons/icons.json`, `motion` is an optional list of tracks. Omitting it gives the whole icon a small bounce.
  Each track owns its `parts` (zero-based strokes then fills, all by default). Split paths at absolute M commands to animate details independently.
  Choose a `curve` (`bounce`, `arc`, `flick`, `swing`, `step` or `draw`) and optionally a `time` interval in 0...1. Use `offset` and `pivot` in grid points,
  `scale` as x/y factors and `angle` in degrees. The default pivot is the group's centre. Reserve `step` for rotations ending on a symmetry and `draw` for strokes.
  Run `python3 Tools/icons/generate.py` after changes.
- Things move from where they belong: a menu grows from its button, a sheet comes from the bottom of a phone, rows rise in order (`arrives`), an icon that is
  the subject of a screen draws itself (`DrawnIcon`), an error shakes its field once.
- Nothing loops except waiting (`Spinner`, a `LiveDot` while reconnecting). Nothing delays the user: input works during every animation.
- Reduce Motion turns all of it into a short fade.

## Haptics

Every control answers a touch; the styles of the package do it. `Haptics.success()` when something ends well, `Haptics.warning()` before something is lost.
Not on the Mac picture: its touches are the Mac's input.

## Words

- Production text only. **No descriptions of features, no explanations of settings, no hints about how the app works inside.** If a control needs a
  sentence, its name or its place is wrong.
- Buttons are verbs ("Connect", "Remove"), one to three words. Titles are nouns. Sentence case. No full stop in a title or a button.
- An error says what happened and what to do, in one or two short sentences, without codes or blame.
- A question that deletes something says exactly what is lost.
- What stays: anything about security or privacy a person must know before a decision (a login that is not protected, passwords about to leave the device).
- An empty screen has one sentence and one thing to do.
- English in code, Vietnamese in `vi.lproj`, both written for people, not translated word by word.

## Patterns

- A computer is a card: tile, name, how it is ("Available"), its actions as **labelled** buttons, and "More" for the rest. Long press is never the only way.
- Deleting asks first (`dialog`). Something small that happened is a toast (`Overlays.say`). Something that goes on is a `Banner`.
- Settings of a session are a sheet; when they no longer fit on a phone they get segments, never one long list. The current value is on the right of its row.
- Sheets: down, beside, Escape and the close button all close them, unless something would be lost.

## Where this differs from the specification

- `inkFaint` on light is `66666E`, not `71717A`: that stayed at 4.1 to 4.4:1 on the canvas and in fields, below the specification's own goal of 4.5:1.
- The controls are our own, not native ones with a tint: the maintainer's decision. Accessibility comes from `accessibilityRepresentation` and the tests.
- The colours of an orb stay the six palettes of `OrbPalette`, picked by chance. The gold and copper of the specification are a reference for the eye; it asks for a camera benchmark
  before a renderer palette changes.

## What stays with the system

Permission prompts, Face ID, the Keychain, AutoFill, the keyboard, text editing inside `Field`, the file picker, `PasteButton` (the only way to paste without a question),
window controls and menu bars.

## The Watch

`App/ScreonWatch` uses the text styles and buttons of watchOS: `DesignKit` is made for screens that are touched or pointed at. The same rules for words hold, and nothing but
black, white and greys.

## Done means

1. No system control, material, SF Symbol, raw colour or fixed font size in the views (`DesignRulesTests`).
2. VoiceOver reads name, value and state; everything works with a keyboard and at the largest text size.
3. Looked at on a phone (390 pt) and an iPad, light and dark, English and Vietnamese, over a bright and a dark Mac screen.
4. `docs/app-status.md` says what was looked at and what was not.
