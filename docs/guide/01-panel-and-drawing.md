# 01 · Panel & Drawing

[← Previous: Getting Started](00-getting-started.md) • [User Guide Home](README.md) • [Next: Layers, Animation & Editing →](02-layers-and-editing.md)

---

The **Asemode** panel is your glyph and tileset palette. Pick stamps in the panel, choose colors in Aseprite's standard color bar, and draw on the canvas with Aseprite's native tools.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode.png">
  <img alt="Asemode panel showing active layer header, search box, category dropdown, glyph grid, stamp status bar, and vertical tool rail." src="../images/screenshots/dark/asemode.png" width="320">
</picture>

## 1. Panel Anatomy

- **Header:** Shows the active layer name, active cel's font or tileset name, and cell pixel size.
- **Search bar:** Filters characters by Unicode name (for example, `box`, `arrow`, or `shade`) or by typing/pasting the character itself.
- **Category dropdown:** Switches between `All characters`, `Recently used`, `Most used: active frame`, `Most used: all frames`, and every Unicode block present in the active font.
- **Glyph grid:** Displays all available characters or tiles. Left-click sets your **primary stamp** (gold highlight); right-click sets your **secondary stamp** (corner bracket highlight).
- **Status footer:** Shows live primary and secondary stamp previews, the hovered glyph name or hint, and a cell-size button (`12px`, `20px`, `28px`, or `36px`) that cycles the glyph picker preview size.
- **Vertical tool rail:** Quick-access buttons for stamp targeting, color swap, orientation transforms, Replace selection, Copy/Paste cells, and Settings. When the panel is short, extra actions tuck into an overflow (`...`) flyout menu.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-overflow-flyout.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-overflow-flyout.png">
  <img alt="Compact Asemode panel showing the tool rail overflow flyout menu." src="../images/screenshots/dark/asemode-panel-overflow-flyout.png" width="320">
</picture>

## 2. Painting with Native Tools

Asemode layers work directly with Aseprite's built-in drawing tools:

- **Pencil, Line, Rectangle, Filled Rectangle, Ellipse, Paint Bucket, and Eyedropper** paint or sample whole character cells aligned to the grid.
- **Left-click** paints your primary stamp; **right-click** paints your secondary stamp (or erases if set to empty).
- **Eraser** clears cells back to empty.
- **Eyedropper** samples the glyph, orientation, and colors of an existing cell on the canvas.

## 3. Colors and Dual Stamps

Asemode maps Aseprite's standard color picker directly to character ink and cell fill:

- **Foreground Color** controls **Ink** (the character strokes).
- **Background Color** controls **Cell Fill** (the backdrop behind the glyph). Set its alpha to `0` for transparent cells so lower layers show through.
- **Native RGBA tilesets** use each tile's original image colors and transparency instead of foreground/background remapping.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-tileset.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-tileset.png">
  <img alt="Asemode panel displaying a native RGBA tileset with full-color tile previews." src="../images/screenshots/dark/asemode-panel-tileset.png" width="320">
</picture>

## 4. Stamp Transforms

The vertical tool rail lets you transform stamps before painting:

1. **Target toggle** (top rail button): Switches whether left-clicking a rail action applies to the **Primary** stamp or **Both** stamps. Right-click any transform button on the rail to apply it to the **Secondary** stamp directly.
2. **Swap Ink and Cell Colors:** Inverts foreground and background colors on the targeted stamp(s).
3. **Flip Horizontally / Flip Vertically:** Mirrors the glyph inside its cell.
4. **Rotate 90° Counterclockwise / Clockwise:** Rotates the glyph in 90° increments.
5. **Reset Orientation:** Clears all flips and rotations back to upright.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-both-target-oriented.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-both-target-oriented.png">
  <img alt="Asemode panel with Both target selected and a rotated primary stamp." src="../images/screenshots/dark/asemode-panel-both-target-oriented.png" width="320">
</picture>

All six actions are also available under **Sprite > Asemode > Stamps** (`Primary`, `Secondary`, `Both`) and can be bound to keyboard shortcuts.

## 5. Finding Glyphs Fast

Use the search box and category dropdown to locate characters quickly:

- **Search:** Type part of a Unicode name (such as `box` or `triangle`) to filter the grid immediately.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-search.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-search.png">
  <img alt="Asemode panel filtered by the search query 'box'." src="../images/screenshots/dark/asemode-panel-search.png" width="320">
</picture>

- **Recently used:** Lists stamps you have painted recently across projects. In **Settings..**, you can optionally track **Orientation** and **Colors** so clicking a recent entry restores its exact flip/rotation and colors.
- **Most used (active frame / all frames):** Scans the active layer and ranks glyphs by usage count—helpful for maintaining visual consistency or picking from an existing piece's palette.

| Recently used | Most used |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-recent.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-recent.png"><img alt="Recently used glyph view showing orientation and color variants." src="../images/screenshots/dark/asemode-panel-recent.png" width="280"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-used.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-used.png"><img alt="Most used glyph view showing frequency-ranked glyphs." src="../images/screenshots/dark/asemode-panel-used.png" width="280"></picture> |

## 6. Panel Status Banners

When the active layer cannot be painted, the panel explains why and preserves your artwork:

| Banner / Message | Meaning and next step |
| :--- | :--- |
| **Select an Asemode layer** | The active layer is a regular pixel layer, or no sprite is open. Select a textmode layer in the Timeline or add one via **Add Textmode Layer..**. |
| **Unlock and show the layer** | The active textmode layer (or one of its parent groups) is locked or hidden. Unlock and show it in Aseprite's Timeline to resume painting. |
| **Select a primary stamp** (footer) | The saved primary stamp is missing from the active cel's font (for example, after switching fonts). Pick a glyph in the panel to resume. |
| **Layer unavailable: invalid layer data** | The layer's metadata or font data is incomplete. Undo the last edit or restore an earlier `.aseprite` file. |
| **Layer unavailable: update Asemode** | The layer was created with a newer Asemode format version. Update Asemode to edit it. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-locked.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-locked.png">
  <img alt="Asemode panel showing the locked layer status banner." src="../images/screenshots/dark/asemode-panel-locked.png" width="320">
</picture>

---

[← Previous: Getting Started](00-getting-started.md) • [User Guide Home](README.md) • [Next: Layers, Animation & Editing →](02-layers-and-editing.md)
