# Multi-Layer Architecture & Composition

[← Previous: The Asemode Panel & Drawing Workflow](01-panel-and-drawing.md) • [User Guide Home](README.md) • [Next: Fonts & Typography System →](03-fonts-and-typography.md)

---

Asemode features a **hybrid layer architecture**, allowing you to combine standard Aseprite pixel art layers, animation frames, and multiple textmode layers - each with its own independent typography, opacity, and blending mode.

---

## 1. Adding Textmode Layers

Add new textmode layers to any RGB sprite at any time via **Sprite > Asemode > Add Textmode Layer..** (Command: `AsemodeLayer`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font.png">
  <img alt="Fonts &amp; Tilesets dialog showing the selected font and Add layer action." src="../images/screenshots/dark/font.png" width="480">
</picture>

- **Font:** Choose any installed bundled retro font or user font. Each textmode layer can use a different typeface.
- **Font sizing:** In an Asemode document, **Fit to cells** fits the font to the existing cells by default. Select **Custom** to set the font size yourself. Cell dimensions are shared by the document.
- **Cell dimensions:** When adding the first textmode layer to an ordinary RGB sprite, choose a font size and use automatic or custom cell dimensions.
- **Action:** Click **Add layer**. To change an existing text layer's font, use **Sprite > Asemode > Fonts & Tilesets..**.

---

## 2. Hybrid Compositions: Mixing Pixel Art and Textmode

Asemode layers integrate seamlessly with Aseprite's timeline. The stack below is ordered from front to back, as it appears from top to bottom in the timeline:

```text
Layer Stack Hierarchy:
┌───────────────────────────────────────────────┐
│ [Textmode Layer] "UI_HUD"       (Font: unscii)│
├───────────────────────────────────────────────┤
│ [Raster Layer]   "Character"    (Pixel Art)   │
├───────────────────────────────────────────────┤
│ [Textmode Layer] "Backdrop"     (Font: t64)   │
├───────────────────────────────────────────────┤
│ [Raster Layer]   "Background_Gradient"        │
└───────────────────────────────────────────────┘
```

Textmode layers are native Aseprite tilemap layers. Raster layers are standard pixel layers.

- **Layer Ordering & Opacity:** Drag layers in the timeline to place text above or below pixel art. Adjust layer opacity sliders to create subtle shaded or translucent text effects.
- **Blending Modes:** All 19 portable blend modes work with textmode layers: `normal`, `additive`, `multiply`, `screen`, `subtract`, `darken`, `lighten`, `overlay`, `softLight`, `hardLight`, `colorDodge`, `colorBurn`, `difference`, `exclusion`, `hslHue`, `hslSaturation`, `hslColor`, `hslLuminosity`, and `divide`. These are the same names that Create and textmode.js use. See [Portable Interchange](05-portable-interchange.md) for how Asemode maps each name to an Aseprite blend mode.
- **Transparent Cells:** With cell background alpha at `0`, only glyph strokes are rendered, allowing underlying raster layers to show through cleanly.

### Per-Cel Fonts and Tilesets

One textmode layer can use different fonts or tilesets on different frames. Assign a profile to one cel or to the selected cels from **Fonts & Tilesets..**. The layer keeps its default profile for cels without an override. Empty frames can also receive a profile; Asemode creates a small cel that expands when you draw into it.

Linked cels keep their link when every linked cel in the group receives the same profile. If you change only part of a linked group, Asemode unlinks the selected cels first. The font preview reports this before you apply the change. To make the whole layer use one profile again, choose **Replace layer..**. Use **Reset cel** to return one cel to the layer default.

---

## 3. Cell-Aware Clipboard: Copy & Paste

Standard clipboard paste (`Ctrl+V` / `Cmd+V`) injects raw pixel bitmaps, which disrupts character cell mappings. To move textmode artwork cleanly, use Asemode's cell-aware clipboard:

1. **Copy Cells:** Select an area with the Rectangular Marquee (`M`) or Lasso and choose **Sprite > Asemode > Selection > Copy** (Command: `AsemodeCopyCells`).
2. **Paste Cells:** Move to the destination coordinate or switch layers and choose **Sprite > Asemode > Selection > Paste** (Command: `AsemodePasteCells`). Cells snap cleanly to grid boundaries with character identities and colors intact.

### Missing Glyph Warnings
If pasted cells contain characters not supported by the destination layer's font, Asemode prompts you before proceeding:

> [!WARNING]
> Missing characters will be replaced by fallback glyphs (such as spaces). Review target font compatibility before confirming:
>
> <picture>
>   <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/alert-paste-missing-glyphs.png">
>   <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/alert-paste-missing-glyphs.png">
>   <img alt="Alert modal warning that pasted cells contain characters missing in the active layer's font, offering substitute options." src="../images/screenshots/dark/alert-paste-missing-glyphs.png" width="500">
> </picture>

---

## 4. Replacing Attributes in Selections

The **Replace selection** tool (`Sprite > Asemode > Selection > Replace..`, Command: `AsemodeReplace`) applies current stamp attributes to occupied cells in the active frame:

1. Make a selection box (or press `Ctrl+A` / `Cmd+A` to select the entire layer).
2. Choose **Sprite > Asemode > Selection > Replace..**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/replace-selection.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/replace-selection.png">
  <img alt="Replace selection dialog showing Foreground, Background, and Glyph checkboxes, preview canvas, and Apply button." src="../images/screenshots/dark/replace-selection.png" width="540">
</picture>

Select which attributes to apply:
- **Foreground:** Replaces the ink color of selected cells with the active foreground color.
- **Background:** Replaces the cell fill color of selected cells with the active background color.
- **Glyph:** Replaces the character glyph and stamp orientation of selected cells with the active primary stamp.

Click **Apply** to confirm.

> [!NOTE]
> If no marquee selection is active when launching Replace, the Apply button remains disabled until you make a selection or press `Ctrl+A` to target the full layer.

---

[← Previous: The Asemode Panel & Drawing Workflow](01-panel-and-drawing.md) • [User Guide Home](README.md) • [Next: Fonts & Typography System →](03-fonts-and-typography.md)
