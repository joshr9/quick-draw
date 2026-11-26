# Quick Draw — Design Session Brief

Paste everything below the line into a Claude design session. Attach screenshots of the current app, and any mockup or reference apps you like, before sending.

---

I'm designing **Quick Draw**, a native iOS/iPadOS basketball coaching whiteboard. A coach opens it, draws a play on a court with a finger or Apple Pencil, and saves it. It's used during timeouts, so it must read at a glance and never get in the way of drawing.

**Personality:** Fast. Athletic. Refined. A premium athletic brand (Nike energy) meets a canvas-first creative tool (Apple Freeform, Linear-level polish). It should look like a professional coaching instrument, not a sports-management app or a default SwiftUI template.

**Fixed constraints (don't change these):**
- The court is always **pure white with #25272B charcoal markings** (NFHS high-school dimensions). Nothing decorative inside the court.
- Half court shows **the basket at the top**. The far half may show faded below it for context.
- Brand accent **#FF6B00**, used only for primary actions, active selections and the brand mark.
- Ink colors are black #171717, blue #2563EB (default) and red #EF4444.
- The app chrome **follows the iPhone's Light/Dark setting**. Dark palette: background #101114, surface #1C1E22, elevated #282B30, text #F5F5F7, secondary text #8E929B.
- iOS 26 **Liquid Glass** for floating controls, used with restraint.
- Native SF Pro type. Touch targets ≥ 44 pt.
- Screens: iPhone portrait (390×844), iPhone landscape, iPad, and an iPhone Duo that unfolds. Unfolding switches the half court to the full court.

**Existing tools (no new features):** three ink colors, three pen thicknesses, eraser, undo, redo, clear, a Half/Full court switch, and a ⋯ menu with "Clean up arrows & passes". Coming soon: Save, and a **My Plays** gallery of saved plays shown as white court thumbnails.

**What I want from this session:**
1. Three distinct visual directions for the **drawing screen** on iPhone, each in dark and light. Each needs a clear point of view, not three shades of one idea.
2. For the direction I pick: the iPad and unfolded-Duo layouts, the iPhone landscape layout, toolbar states (selected, disabled, pressed), and the **My Plays** gallery with an empty state.
3. A small **design system** sheet: color tokens, type scale, spacing, radii, shadows, motion notes, and component specs (tool pill, swatch, segmented control, play card).
4. App icon and wordmark explorations, 3–4 options.

The current directions I'm comparing are:
- **A · Graphite Pro:** graphite chrome, a white rounded court card, one frosted tool pill.
- **B · Court Glass:** the white court runs edge to edge, with small glass islands floating over it.
- **C · Locker Room:** bold condensed type tabs, an orange monogram, a docked tool bar.

Push further than these; don't just copy them.
