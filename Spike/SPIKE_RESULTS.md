# Spike Results — Nov 25, 2026

A throwaway prototype in `Spike/` tested the risky parts of [ARCHITECTURE.md](../ARCHITECTURE.md) before the real build. Tests ran on the iPhone 17 Pro and iPad Pro 11" (M4) simulators, iOS 26.0, built with Xcode 26.0.1, deployment target iOS 18.

Run it:

```bash
cd Spike && xcodebuild -project QuickDrawSpike.xcodeproj -scheme QuickDrawSpike -sdk iphonesimulator -derivedDataPath build build
```

An on-screen debug readout shows the scale, whether the board is rotated, the board frame, the last stroke in court-space inches, and the undo/redo state.

## Verdicts

| # | Question | Result | Evidence |
|---|---|---|---|
| 1 | Does a fixed-zoom `PKCanvasView` store strokes in court space? | ✅ **Yes** | Predicted court coordinates from screen math matched the readout exactly: (179,439)→(179,140) on the rotated half court, (530,477) on the rotated full court |
| 1b | Is ink sharp when zoom is above 1 (iPad, 1.42×)? | ✅ Yes | Full-res screenshot shows crisp stroke edges. PencilKit re-renders at the zoom level rather than upscaling |
| 2 | Does drawing into a 90°-rotated board work? | ✅ **Yes** | Touch mapping is exact in rotated layouts. Rotating the device changes the board layout, but the stroke keeps the same court coordinates and stays aligned with the court |
| 3 | Is `overrideUserInterfaceStyle = .light` needed? | ✅ **Required** | A/B test in Dark Mode: with the lock off, **black ink renders near-white (invisible on the white court)** and red darkens. With it on, colors are correct |
| 4 | Does a per-canvas `UndoManager` override catch PencilKit's own stroke undo? | ✅ Yes | Stroke undo and redo go through `QDCanvasView.undoManager` |
| 5 | Is Clear undoable? | ✅ Yes, with manual registration | Clear → Undo restores the stroke, then Undo again removes the stroke |
| 6 | Separate drawing per court type | ✅ Works | Half and Full each keep their own strokes across switches |
| 7 | Layout change keeps drawing and undo history | ✅ Yes | iPad rotation: same `PKCanvasView`, undo still available afterwards |

## Bugs found and fixed in the spike

- **Court lines scaled around the wrong point.** `layer.sublayerTransform` scales around the layer's center. The fix is to anchor each `CAShapeLayer` at `.zero` and set its own affine scale. Carry this into M1.

## Findings that change the plan

1. **The half court shouldn't auto-rotate.** On the iPhone and the portrait iPad, the half court rotated so the basket sat at the side, and on the landscape iPad it flipped back to basket-at-top. The court turning under the coach when they rotate the device is disorienting, and the size gain is small (about 17%). → **Lock the half court to basket-at-top. Only the full court auto-rotates.**
2. **The bottom toolbar is too costly in phone landscape.** The full court dropped to 0.38× (board 410×255) because the two-row toolbar takes most of the height. → A leading-edge vertical toolbar in wide-and-short containers (already in the plan) is a must for M1, not polish.
3. **Switching court type resets undo.** This is by design, since each court gets fresh undo. It's worth confirming with coaches, but there's no change for now.
4. **Pen width reads about 4.7–5.5 units for a "7" pen** with simulated touch, because PencilKit applies force and azimuth. Pick width presets by eye on a real device.

## Not verified (needs real hardware or tooling)

- **Resize during a stroke** (fold or rotate while a finger is down). The simulator tools can't rotate mid-gesture. Test on a device.
- **iPhone Duo.** No Duo simulator runtime is installed with Xcode 26.0.1. The size-driven layout should cover it, but this is unproven.
- **Apple Pencil** input, latency, and drawing performance with many strokes. Simulator touches only.
- Launch time (target under 2 s). Not measured.

## Round 2: dark mode and shape cleanup (same day)

| # | Question | Result | Evidence |
|---|---|---|---|
| 8 | Can we offer a real dark board? | ✅ Yes | A `BoardTheme` sets a dark board and light lines. Ink is remapped by palette slot: black becomes white chalk, and blue and red become brighter variants. Switching dark → light → dark restores exact colors. The in-app System/Light/Dark menu works independently of the system setting |
| 9 | Arrow cleanup (line + V) | ✅ Works | A wobbly shaft snapped straight with a symmetric head, merged into one stroke. A curvy stroke with no V was left alone |
| 10 | Dashed pass cleanup | ✅ Works | 4–5 rough dashes became evenly spaced dashes after a 1 s pause. Dashes + V became a dashed arrow |
| 11 | One Undo restores raw strokes | ✅ Yes | |
| 12 | Erasing one dash removes the whole pass | ✅ Yes | Shared-`creationDate` grouping |

**Bugs found and fixed in round 2**
- **PencilKit froze** (no rendering or input) when the drawing was replaced while the next stroke was in progress. PencilKit's change callback arrives late, after the next stroke begins. The fix is to recognize only in an idle pass after `canvasViewDidEndUsingTool`.
- **Per-point opacity is ignored by pen ink**, so a one-stroke dashed line rendered solid. The fix is one stroke per dash, grouped.
- `didSet` doesn't fire inside `init`, so the court colors were never applied. The fix is an explicit `applyTheme()`.

**Still to tune on a real device:** the dash pause (1 s), how sensitive V detection is, and how fast drawing affects grouping. Simulated touches arrive faster than a human, so several shapes got cleaned in one pass. Correct, but undo then reverts them together.

## Recommendation

Both risky architecture bets hold up: the fixed-zoom canvas and the rotated board. Proceed to **M1** using this spike's `CourtGeometry` and `CanvasHostView` as the starting point, with findings 1 and 2 applied.
