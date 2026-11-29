# Quick Draw — Technical Architecture (MVP)

Companion to the Quick Draw Product Brief v1.0. This document decides *how* the app is built before any code is written. Items marked **SPIKE** must be proven in a throwaway prototype in week 1 before the rest of the plan is locked in.

Toolchain found on this Mac: Xcode 26.0.1 with iPhone 17 / Air / 16e and iPad simulators. No iPhone Duo simulator is installed yet, so the Duo checks below can't run until one is.

---

## 1. Core idea: one coordinate space, many screens

Every point the app stores lives in **court space**, a fixed coordinate system measured in **inches of real court**. The screen never decides where a stroke "is". It only decides how big court space is drawn.

```
court space (stored, fixed)  ──scale + rotate──▶  screen (changes all the time)
```

This one rule covers four brief requirements: drawings don't distort, they stay aligned with the court lines, pen width looks the same on every device, and resizing doesn't lose data. Plays saved on an iPhone open correctly on an iPad or an unfolded Duo.

### Court spec (rule set)

MVP uses **NFHS (US high school)** dimensions, which fit the target audience (youth, middle school, high school, rec).

| Element | Value |
|---|---|
| Full court | 84 ft × 50 ft |
| Three-point arc | 19 ft 9 in from basket center |
| Lane (key) | 12 ft wide |
| Free-throw line | 15 ft from backboard face |
| Basket center | 5 ft 3 in from baseline |
| Backboard | 6 ft wide, 4 ft in from baseline |
| Center circle | 6 ft radius |

The canvas includes a **3 ft out-of-bounds margin** on every side, because coaches draw inbound plays outside the lines.

**Every drawing lives in one court space.** It's a 2280 × 1872-unit floor with the court at (636, 636, 1008 × 600) and the baskets at the left and right. The 50 ft of floor around the court lets the board run edge to edge on any screen, and the floor is drawable too.

**"Half court" is a view, not a separate drawing.** It fits the left end of the court, from the baseline to 3 ft past the half-court line, with the basket at the top (iPhone) or on the left (foldable phone, detected with `UIHingeInteraction`, so unfolding continues the court to the right). A rotate button next to the court switch flips it either way and is remembered. Only the half court's lines are drawn; the board below the half-court line is plain white surface you can still draw on.

**Look:**
- The screen is the whiteboard: no clipboard or card. The surface (white, or black in dark mode) runs edge to edge and the court is drawn straight onto it, fitted as large as it will go into the space the floating controls leave (measured per arrangement in SwiftUI and passed to `CanvasHostView.fitRectInWindow`).
- **Folded Duo menu.** A Liquid Glass column floats over the court in the strip under the status indicators. Swipe it right to tuck it away (remembered); a slim handle at the edge brings it back with a tap or a pull. While a stroke comes within about 56 pt of it, it fades to 12% and ignores touches, then returns about 0.35 s after the pen lifts (`TouchObserver` in `CanvasHostView` watches touches without claiming them).
- **Full bleed.** On an iPad or unfolded Duo the court runs baseline to baseline across the whole screen width, and the status indicators sit over its corner. One dock below holds every tool. The folded Duo has the same shape as one open panel, so it shows that same half court, edge to edge from the top, at nearly the open scale, with the tools in thumb reach below. Unfolding just reveals the other half.
- On an unfolded Duo the full court is centered on the hinge (the screen's middle), so the half-court line sits on the fold and each panel holds one half at the same size (`CanvasHostView.splitAtHinge`).
- A Duo's side status strip is only kept clear next to the indicators (camera, time, Wi‑Fi); below them the strip holds controls (open) or court (folded).
- In half-court view, the court hangs from the top of that area; full court is centered.
- Court layers: white (or charcoal) playing surface, paint and center circle with a faint accent wash, 2.25 pt boundary, 1.25 pt inner lines, orange rims.

Because of this, switching Half ↔ Full, or unfolding an iPhone Duo, never converts or loses strokes. Marks drawn on the far half stay saved while the half court is showing, and an "N more on full court" button reveals them.

Each saved play stores `courtSpecID = "nfhs-v1"`. If FIBA or NBA courts are added later, old plays keep rendering against the spec they were drawn on.

### Court geometry module

`CourtGeometry` is a pure-Swift type that takes `(courtType, spec)` and returns `CGPath`s in court space (boundary, center line, lane, FT circle, arc, rim, backboard). It has no UIKit or SwiftUI dependency, so it can be unit-tested. All three of these use the same paths:

1. The on-screen court layer (`CAShapeLayer`, line width scaled to stay thin on any screen)
2. Thumbnail rendering
3. PNG export

Because of that, the court lines in an export can never differ from what's on screen.

---

## 2. PencilKit integration

### View stack (per canvas)

```
CanvasHostView (UIView, fills available space)
 └─ BoardView (sized to court space × fitScale, centered, optionally rotated 90°)
     ├─ CourtLayerView      — CAShapeLayer, white bg, charcoal #303030 lines, never touchable
     └─ QDCanvasView        — PKCanvasView subclass, transparent, receives all touches
```

The court and the strokes are separate layers, as the brief requires. The eraser can only touch PencilKit strokes, so court lines can never be erased.

### Scaling: fixed-zoom PKCanvasView — **SPIKE 1**

`PKCanvasView` is a `UIScrollView`. Setup:

- `contentSize` = court-space size (for example 1080 × 672)
- `minimumZoomScale = maximumZoomScale = zoomScale = fitScale`, where `fitScale = min(availW / courtW, availH / courtH)`
- `isScrollEnabled = false`, no bounce, pinch disabled
- On every layout change, recompute `fitScale` and set all three zoom values. The stored `PKDrawing` is never touched.

PencilKit re-rasterizes strokes at the current zoom, so lines stay sharp at every size. **Spike goal:** confirm there is no blur or flash when the scale changes, and confirm live strokes go in at the correct court-space coordinates.

*Fallback if zoom misbehaves:* keep the canvas at 1:1 court size and scale `BoardView` with a `CGAffineTransform`. Touches still map correctly through view transforms. The downside is that ink is rasterized at 1× and then scaled.

### Orientation: rotate the board, not the data — **SPIKE 2**

A full court laid out horizontally on a portrait iPhone is tiny (about 0.36× scale). Showing it vertically is about 70% larger. So layout picks the rotation that gives the larger `fitScale`:

```
rotate = fitScale(rotated) > fitScale(canonical) * 1.05   // hysteresis avoids flip-flopping
```

When rotated, `BoardView.transform = rotation(90°)`. Strokes are still stored in canonical court space, so a play drawn vertically on a phone shows up horizontally on a landscape iPad with no conversion. **Spike goal:** confirm PencilKit input, the eraser, and stroke rendering all behave inside a rotated superview.

*Fallback:* turn auto-rotation off and use a fixed orientation per device class. Letterboxing is acceptable for MVP.

### Tools

| Brief item | Implementation |
|---|---|
| Pen | `PKInkingTool(.pen, color:, width:)`. Width is in court units, so it looks identical on every device. Three presets: thin 4, medium 7, thick 11 |
| Colors | Black #171717, Blue #2563EB (default), Red #EF4444 |
| Eraser | `PKEraserTool(.vector)` (erases a whole stroke, the fastest option during a timeout). Switch to `.bitmap` if coach testing shows partial erase is wanted |
| Undo / Redo | `QDCanvasView` overrides `undoManager` to return **its own `UndoManager`** per canvas, so SwiftUI's responder chain can't mix stacks up |
| Clear | `let old = canvas.drawing; canvas.drawing = PKDrawing()` plus a manually registered undo that restores `old`. Setting a drawing in code is **not** undoable automatically |
| Input | `drawingPolicy = .anyInput` (finger and Pencil). An optional iPad setting "Pencil only, finger scrolls" can come later |
| First stroke | Pen + Blue is active at launch. No tool selection needed |

A custom floating SwiftUI toolbar replaces `PKToolPicker`. The tool picker is too heavy for a three-color whiteboard and can't be placed freely.

### PencilKit gotchas to handle up front

1. **Dark mode is our theme, not PencilKit's.** PencilKit inverts ink in Dark Mode; in the spike, black ink went near-white on the white court. So `BoardView` is always `overrideUserInterfaceStyle = .light`, and dark mode is a `BoardTheme` we draw ourselves (see §2a).
2. **Loading a play** must reset that canvas's undo stack, so undo doesn't jump back into the previous play.
3. **Representable identity.** The `UIViewRepresentable` wrapping `CanvasHostView` must keep a stable identity: no `.id()` that changes on resize, and no `if/else` view branches around it. Recreating the view mid-session would lose in-progress state and the undo history.
4. **Resize during a stroke** (fold, rotate, or split view while drawing). Let PencilKit finish or cancel the stroke, and apply the new `fitScale` on the next layout pass. Test this explicitly.

---

## 2a. Dark mode (validated in the spike)

- **Follows the iPhone's Light/Dark setting.** There's no in-app override; the board theme comes from the system color scheme.
- **`BoardTheme`** sets the board background, court line color, and ink palette:

| | Light | Dark |
|---|---|---|
| Board | #FFFFFF | #18181B |
| Court lines | #303030 | #9CA3AF |
| "Black" ink | #171717 | #F4F4F5 (white chalk) |
| Blue | #2563EB | #60A5FA |
| Red | #EF4444 | #F87171 |

- **Storage is always the light palette.** On display, strokes are remapped to the current theme by palette slot (nearest color match). On save, they're mapped back. A play drawn in dark mode opens correctly in light mode and exports with light colors.
- Switching theme clears the undo stack, because the undo history holds old-theme drawings. Theme switches are rare, so this is acceptable.

## 2b. Shape cleanup (validated in the spike)

Coaches' shorthand: a **solid arrow** is a cut or movement, and a **dashed line** is a pass. Cleanup is on by default, has a toolbar toggle, and **one Undo always returns the raw strokes**.

| You draw | It becomes |
|---|---|
| A line, then a "V" at its end | One clean arrow stroke. The shaft is straightened **only if it was nearly straight** (deviation ≤ 8% of length or 6 pt), so curved cuts stay curved. The head is symmetric: 30°, 5.5× pen width |
| 3+ short dashes in a row, then a pause (1 s) | Evenly spaced dashes, 16″ dash / 11″ gap in court units, along a straight line, or along a smoothed curve if the dashes curved |
| Dashes, then a "V" | A dashed arrow |
| Anything else | Untouched |

Implementation rules learned the hard way:
1. **Never replace `canvas.drawing` while a stroke is in progress.** Doing so froze PencilKit's renderer and input in the spike. PencilKit also reports drawing changes *late*, often after the next stroke has begun. Recognition therefore runs only in an idle pass, 0.12 s after `canvasViewDidEndUsingTool`, over every stroke appended since the last pass.
2. **Pen ink ignores per-point opacity**, so a dashed line can't be one stroke. It's N strokes sharing one `path.creationDate`, which acts as the group ID. Erasing any piece removes the whole group.
3. Thresholds are in **screen points** (× 1/fit), so gestures feel the same on phone and iPad. Output sizes are in **court units**, so shapes look the same everywhere.
4. Corners and ends are tripled control points, because `PKStrokePath` is a cubic B-spline and would round them otherwise.

---

## 3. State and data flow

```
@Observable BoardSession  (one per window/scene)
   courtType, currentTool, color, width
   drawing: PKDrawing                 ← one drawing, full-court space; half court is a view of it
   activePlayID: UUID?                ← nil = unsaved scratchpad
   isDirty
        │  binds to
        ▼
CanvasHostView (UIKit) ── canvasViewDrawingDidChange ──▶ BoardSession ──debounce──▶ ScratchpadStore
```

- **Switching court type** only changes the view, so the strokes and undo history are untouched.
- `BoardSession` lives above the view hierarchy, so layout changes (compact → expanded, rotation) can't affect the drawing.
- Last-selected court type goes in `@AppStorage`.

---

## 4. Local persistence

### Saved plays: SwiftData

```swift
@Model final class Play {
    var id: UUID = UUID()
    var name: String = ""
    var courtTypeRaw: String = "half"
    var courtSpecID: String = "nfhs-v1"
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    @Attribute(.externalStorage) var drawingData: Data = Data()   // PKDrawing.dataRepresentation()
    @Attribute(.externalStorage) var thumbnailPNG: Data? = nil
    var schemaVersion: Int = 1
}
```

- Every property has a default and there are no `@Attribute(.unique)` constraints. Those are the rules SwiftData needs to sync through CloudKit later, so turning sync on later is a configuration change, not a migration. Sync stays off for MVP.
- `PKDrawing.dataRepresentation()` keeps strokes fully editable, which satisfies "reopen without data loss".
- Thumbnails are generated off the main thread on save (court paths + `drawing.image(from:scale:)`). They're cached, but can always be regenerated from the drawing.
- Default name: `"Play – Nov 25, 3:42 PM"`.
- Duplicate copies the record with a new `id` and the name `"<name> copy"`.
- Delete requires a confirmation dialog.
- My Plays uses `@Query(sort: \.modifiedAt, order: .reverse)` in a `LazyVGrid`.

### Scratchpad: plain files, not SwiftData

Recovery has to be the most reliable path in the app, and launch has to be fast. So the scratchpad stays separate from the database:

```
Application Support/Scratchpad/
   state.json          { activePlayID, activePlayName, isDirty, version }
   drawing.pkdrawing   one drawing in full-court space (half court is a view of it)
```

- Written with `Data.write(options: .atomic)` about **0.5 s after the last stroke change**, and immediately when `scenePhase` becomes `.inactive` or `.background`.
- Read **synchronously at launch, before the first frame**. The files are a few KB, so this stays well inside the 2-second launch target. SwiftData loads lazily and only when My Plays opens.
- If you're editing a saved play, the scratchpad holds your unsaved edits and `activePlayID`. Relaunching reopens the play in the same state.
- **New drawing** clears the scratchpad files and `activePlayID`. Saved plays are never touched.
- "Unsaved changes" means the coach edited the board (stroke, erase, undo, clear) since it was saved or opened. App-made changes, such as re-coloring ink for dark mode, don't count. Opening a play or starting a new drawing over unsaved changes asks first.
- Implemented in `ScratchpadStore` (QuickDrawCore, unit-tested), `BoardSession` (autosave, save/open/new), `Persistence/Play.swift` and `Library/PlaybookSheet.swift` (M3: card grid, search, rename/duplicate/delete; thumbnails drawn per appearance and cached, the stored PNG is the light one).

---

## 5. Device adaptation (iPhone, iPhone Duo, iPad)

**Rule: layout is driven only by the container's size, never by device model or idiom.** This is how the brief's "avoid hardware assumptions" requirement is met. A Duo unfolding, iPad split view, Stage Manager, and rotation are all the same event to the app: the available size changed.

The controls use the Modern Clipboard look (molded marker tray, Chalk/Carbon tokens in `DesignSystem.swift`). The **minimum OS is iOS 26**.

| Container (`ToolLayout`) | Toolbars |
|---|---|
| `compact`: narrow and tall (iPhone portrait, folded Duo) | Court switch + undo/redo + ⋯ at the top; marker tray (markers, eraser, thickness) at the bottom |
| `sideRails`: wide and short (iPhone landscape) | Court switch on the leading edge; undo/redo, ⋯ and a vertical marker tray on the trailing edge |
| `expanded`, taller than wide (iPad portrait) | No top bar and no court switch; one bottom tray holds markers, eraser, thickness, undo/redo/clear, ⋯ |
| `expanded`, wider than tall (iPad landscape, unfolded Duo) | No court switch; one full-height tool dock down the right edge |

**Large screens always show the full court.** On an expanded container (iPad, unfolded Duo) the board always shows the full court and the court switch is hidden. Compact screens (iPhone, folded Duo) show whichever court the coach picked, half by default, so folding a Duo returns to that pick. This is `CourtSpace.court(expanded:compactChoice:)` in QuickDrawCore and is unit-tested. Debug builds have **⋯ → Simulate Folded Phone** to exercise this without a Duo.

Requirements for the Duo and expandable displays:

- **Do not set `UIRequiresFullScreen`.** Support all orientations and window resizing so the system can give the app the expanded display instead of letterboxing it.
- When the available size changes, only `fitScale`, the rotation, and the toolbar placement update. `BoardSession` and the `PKCanvasView` instance survive.
- Use no fold or hinge APIs in MVP. If a hinge or posture API is confirmed later (for example, to keep the toolbar off the fold), add it as an enhancement on top of the size-driven layout.
- Testing: once a Duo simulator is available, test closed, half-open, and open postures, including transitions in the middle of a stroke.

Navigation is a single `NavigationStack` with Quick Draw as the root. My Plays is pushed (iPhone) or shown as a sheet (large containers). A `⋯` menu holds New, Court type, Export, and Settings. There is no tab bar, which keeps the screen for drawing.

---

## 6. Export / share (P1)

`PlayExporter.image(canonical:mode:halfBasketLeft:name:)` draws the light palette on white: `CourtGeometry` paths (clipped at the half-court line for a half court), then the PencilKit image, 2048 px on the long edge, plus a caption bar with the play name and the wordmark. A half court keeps the board's orientation; a full court always exports landscape. It's shared from **⋯ → Share Image** or a playbook card's menu through `UIActivityViewController`, with a link-metadata preview, so Messages, AirDrop and Save Image all work (`NSPhotoLibraryAddUsageDescription` is set). Thumbnails use `PlayThumbnail` with the same paths.

**Accessibility (M4):** every control is at least 44 pt (`QD.Metrics.compactControl`, court switch, thickness switch). VoiceOver: the board reads its court, mark count and play name; the thickness switch is one adjustable control; saves, clears and new drawings are announced.

---

## 7. Project structure

```
QuickDraw.xcodeproj
QuickDraw/                     app target (SwiftUI, iOS 26)
  App/        QuickDrawApp + RootView (measures container → ToolLayout, compact/expanded)
  Board/      BoardScreen, BoardSession, BoardRepresentable, CanvasHostView, Toolbar, BoardTheme
  Library/    (M3) MyPlaysScreen, PlayCard, rename/delete flows
  Persistence/ (M2) Play (@Model), ScratchpadStore, PlayRepository
Packages/QuickDrawCore/        local Swift package, unit-tested with `swift test` on the Mac
  CourtGeometry, CourtSpace (+ ToolLayout, court choice), StrokeCleanup, DrawingUtilities
Spike/                         throwaway prototype from the spike phase (reference only)
```

Run the core tests:

```bash
cd Packages/QuickDrawCore && swift test
```

Putting the coordinate math and court geometry in a package makes them testable without a simulator. These are the parts where bugs would cause distortion.

---

## 8. Build order

| Step | Deliverable | Proves |
|---|---|---|
| **0. Spikes (1–2 days)** | Throwaway app: fixed-zoom canvas, rotated board, light-mode override, custom undo manager, resize mid-stroke | Sections 2 and 5 hold up on real hardware |
| **M1 Whiteboard** | CourtGeometry (NFHS), board stack, toolbar, undo/redo/clear, half/full switching | Definition of Done 1–4 |
| **M2 Persistence** | ScratchpadStore, `Play` model, save/reopen | DoD 5, 6, 8 |
| **M3 Playbook** | My Plays grid, thumbnails, rename/duplicate/delete | DoD 7 |
| **M4 Polish** | Adaptive toolbar, Duo/iPad layouts, accessibility (VoiceOver labels, 44 pt targets), export | DoD 9 |
| **M5 Coach testing** | TestFlight build | Success metrics |

### Tests that matter most

- `CourtSpace`: fit and rotate math for every court type × container shape, plus round-trips of points between court space and screen.
- Persistence: save → reload → `dataRepresentation()` byte-equal; scratchpad survives a simulated kill between writes.
- UI test: draw, background the app, terminate, relaunch, and confirm the stroke is present.

---

## 9. Open decisions (need a product call)

1. ~~Minimum iOS version~~ **Decided: iOS 26**, Liquid Glass everywhere.
2. **Eraser type:** whole-stroke (recommended) vs partial.
3. **Half-court orientation:** basket at the top (recommended, matches most clipboards) vs bottom.
4. **Rule set:** confirm NFHS for v1.

## Player markers

With Clean Up on, a small hand-drawn O (one closed, roundish loop up to 90 pt across) or X (two short strokes crossing near their middles, within 2.5 s) becomes a clean marker: one standard size (28 pt on screen), a crisp weight (at most 4.5 pt, never heavier than the pen), in the pen's color. They stay ordinary PencilKit strokes (an X is a two-stroke group), so undo, erase, save, thumbnails and export all just work. Recognition lives in `StrokeCleanup` and is unit-tested (`PlayerMarkerTests`).

## Play notation: screens, dribbles, ball, numbers

Also in `StrokeCleanup` (tests in `PlayMarksTests`):
- **Screen:** a line, then a short bar across its end (straddling it, 55–125° to the line) → a clean ⊥ (one stroke).
- **Dribble:** one zigzag stroke (4+ alternating turns, short legs) → an even zigzag along the same path, ending in a short straight run; a V drawn next adds an arrowhead to the same stroke.
- **Tap inside a clean O** cycles its number 1–5 → none (single-line digits drawn as strokes, in the ring's group so they erase with it). **Tap just outside** puts the ball (a filled dot) there; there is one ball, so tapping beside another player moves it.

Every cleaned stroke carries a `MarkTag` in its points' azimuth (ignored by monoline ink), trusted only on strokes the app built (points exactly 1 ms apart). `PlayMarks` reads players, numbers, the ball and movement lines back from any drawing.

## Steps

A play is a list of drawings (`BoardSession.steps`; `drawing` is the step on the board). **+** on the last step calls `PlayMarks.nextStep(after:)`: players, numbers and the ball are kept; each player moves to the end of the line that starts at them (cut, dribble or screen; up to three chained); a pass from the ball carrier moves the ball to the teammate nearest its end; every line is cleared. Saved as `Play.stepsData` (a property list of `[Data]`, nil for one step; `drawingData` is always step 1, so older builds and thumbnails still work) and in the scratchpad as `steps.plist` plus `stepIndex`. Share exports one image per step.

## Play and video

`PlayAnimation` (core, tested) turns a play's steps into one timeline: each step's lines draw on, the board settles, then every player and the ball travel along their own lines (matched across steps by marker group; "Next step" keeps it) while the lines fade. The ball rides its carrier's dribble, then follows the pass. Anything without a match fades. In-app ▶ Play renders frames over the board (`CanvasHostView.startPlayback`), with pause, scrub and step label; Share as Video renders the same frames through `PlayExporter` to an H.264 MP4 (`PlayVideoExporter`, 30 fps, 1280 px). Player numbers are redrawn upright for whatever orientation renders them. Everything is free for now (no Pro tier).

## Court styles

**⋯ → Court Style**: Classic (white, or black in dark mode, with thin lines; follows Appearance), Hardwood (maple floor, paint stained a darker wood so all three inks read, heavier white lines; light UI), Chalkboard (slate board, chalk lines, light inks; dark UI). `CourtStyle` and `CourtPalette` in `DesignSystem.swift`. Exports and thumbnails stay Classic so shared images read anywhere.

## Release (M5: TestFlight)

Ready in the project: app icon (clipboard design; source image and the script that makes it full-bleed in `design/icon/`, the earlier flat design kept in `design/icon/flat-alternative/`), bundle ID `com.joshr9.quickdraw`, version 1.0 (1), Sports category, `ITSAppUsesNonExemptEncryption = NO` (no export-compliance question), `PrivacyInfo.xcprivacy` (UserDefaults, reason CA92.1; no tracking, no data collected), first-run tips (TipKit, one at a time: players, save, steps, tuck menu). Debug-only controls are compiled out of Release.

To ship a build:
1. Xcode → QuickDraw target → Signing & Capabilities → choose your Team (Apple Developer Program).
2. App Store Connect → Apps → + → New App: iOS, name "Quick Draw" (or an available variant), bundle ID `com.joshr9.quickdraw`, SKU of your choice.
3. Xcode → Product → Archive (destination "Any iOS Device") → Distribute App → App Store Connect → Upload.
4. App Store Connect → TestFlight: answer the beta questions, add testers (internal right away; external after a quick beta review).
