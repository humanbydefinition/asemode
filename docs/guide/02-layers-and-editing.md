# 02 · Layers, Animation & Editing

[← Previous: Panel & Drawing](01-panel-and-drawing.md) • [User Guide Home](README.md) • [Next: Fonts & Tilesets →](03-fonts-and-tilesets.md)

---

Combine textmode layers with pixel art, animate across frames with per-cel fonts or tilesets, copy and paste cells safely, and batch-edit regions with live preview.

## 1. Mixing Textmode and Pixel Art Layers

Asemode layers live alongside standard Aseprite layers inside any RGB sprite:

- Add another textmode layer anytime with **Sprite > Asemode > Add Textmode Layer..**.
- Add standard pixel art layers, layer groups, opacity adjustments, and visibility toggles in Aseprite's Timeline as usual.
- Use transparent cell backgrounds (background color alpha `0`) on upper textmode layers to composite text over pixel art or other textmode layers.
- **Blend modes:** Standard Aseprite layer blend modes work on textmode layers. All 19 blend modes supported by the `textmode.art` ecosystem (`Normal`, `Addition`, `Multiply`, `Screen`, `Subtract`, `Darken`, `Lighten`, `Overlay`, `Soft Light`, `Hard Light`, `Color Dodge`, `Color Burn`, `Difference`, `Exclusion`, `Hue`, `Saturation`, `Color`, `Luminosity`, and `Divide`) are preserved during portable export and import.

## 2. Animation & Per-Cel Fonts and Tilesets

Textmode layers animate just like standard Aseprite layers: add frames, adjust durations, create tags, and use onion skinning freely.

In addition, **each cel on a textmode layer can use its own font or tileset** while sharing the document's cell grid. This lets you switch typefaces mid-animation, mix retro fonts with sprite-sheet tilesets across frames, or apply a different tileset to a specific frame range.

### Assigning a Font or Tileset to Specific Cels

**Fonts & Tilesets..** automatically reacts to your current Timeline selection:

1. Open **Sprite > Asemode > Fonts & Tilesets..** (you can keep it open while clicking around the Timeline).
2. Select your target in Aseprite's Timeline:
   - **Single cel** (active frame on a multi-frame sprite): the replace button reads **Replace font..**.
   - **Multiple cels or a frame range** (part of the timeline): the replace button reads **Replace N cels..**.
   - **Entire layer** (layer header selected, all frames selected, or single-frame sprite): the replace button reads **Replace layer..** (multi-frame) or **Replace font..** (single-frame).
3. Choose the desired font or tileset and click the replace button.
4. Review the **Scope** row in **Font Metrics Preview** and confirm.

| Multi-cel selection in Fonts & Tilesets | Active cel font in Asemode panel |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-cel-selection.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-cel-selection.png"><img alt="Fonts and Tilesets dialog showing Replace 2 cels button for a multi-cel timeline selection." src="../images/screenshots/dark/font-cel-selection.png" width="380"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-cel-font.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-cel-font.png"><img alt="Asemode panel updated to display the active cel's BESCII font and glyph palette." src="../images/screenshots/dark/asemode-panel-cel-font.png" width="240"></picture> |

- As you scrub through frames in Aseprite's Timeline, the **Asemode** panel header and glyph grid update automatically to show the active cel's font or tileset.
- You can assign a font or tileset to an empty frame; Asemode prepares the cel automatically as soon as you draw.
- **Linked cels:** If you replace the font on a linked cel without selecting its linked peers, **Font Metrics Preview** warns you (`Selected cel will be unlinked`) and unlinks it cleanly so the other linked frames stay intact. Conversely, Aseprite's **Link Cels** command is blocked if the selected cels use different fonts or tilesets—set them to the same font first.
- **Restoring a whole layer to one font:** Select the layer header in the Timeline and use **Replace layer..** to unify every cel on that layer.

## 3. Cell-Aware Copy and Paste

Standard Aseprite `Paste` (`Ctrl/Cmd+V`) is blocked on textmode layers because raw pixel pastes cannot preserve character identities. Instead, use Asemode's cell clipboard:

- **Copy:** Select a region with any Aseprite selection tool (Marquee, Lasso, Magic Wand) and click **Copy** on the panel's tool rail (or **Sprite > Asemode > Selection > Copy**).
- **Paste:** Move to any textmode layer, frame, or sprite—even one with a different font or cell size—and click **Paste** on the tool rail (or **Sprite > Asemode > Selection > Paste**).

Copied cells preserve their characters, colors, and orientations and snap cleanly to the destination grid. If the destination font lacks some copied characters, Asemode prompts you before pasting:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/alert-paste-missing-glyphs.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/alert-paste-missing-glyphs.png">
  <img alt="Alert asking how to handle copied characters that are missing in the destination font." src="../images/screenshots/dark/alert-paste-missing-glyphs.png" width="440">
</picture>

- **Paste:** Replaces unavailable characters with spaces while keeping each cell's foreground color, background color, and orientation.
- **Cancel:** Aborts the paste without modifying the layer.

## 4. Replace Selection

Batch-recolor or swap characters across any active selection without repainting cell by cell:

1. Select an area on an Asemode layer.
2. Choose your target glyph and foreground/background colors in the Asemode panel and color bar.
3. Click **Replace** on the tool rail (or **Sprite > Asemode > Selection > Replace..**).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/replace-selection.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/replace-selection.png">
  <img alt="Replace selection dialog with Foreground, Background, and Glyph checkboxes and live preview." src="../images/screenshots/dark/replace-selection.png" width="380">
</picture>

4. Toggle any combination of **Foreground**, **Background**, and **Glyph** (for example, uncheck **Glyph** to recolor existing text while keeping every character and orientation intact).
5. Inspect the live before/after preview—it updates immediately as you change colors, stamps, checkboxes, or the canvas selection—then click **Apply**.

Replace applies only to occupied cells in the active frame and commits as a single undo step.

---

[← Previous: Panel & Drawing](01-panel-and-drawing.md) • [User Guide Home](README.md) • [Next: Fonts & Tilesets →](03-fonts-and-tilesets.md)
