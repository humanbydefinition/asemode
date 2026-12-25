# The Asemode Panel & Drawing Workflow

[← Previous: Getting Started](00-getting-started.md) • [User Guide Home](README.md) • [Next: Multi-Layer Architecture & Composition →](02-layers-and-composition.md)

---

The **Asemode Panel** is your command center for textmode drawing. It connects Aseprite's native drawing tools with character cells, allowing you to paint glyphs, transform stamps, and browse Unicode characters seamlessly. Ink and cell colors come from Aseprite's native foreground and background colors.

Each timeline cel can use its own font or tileset. The panel follows the active frame. If a cel overrides its layer's font, the header adds **`(cel)`** after the profile name, and the glyph browser shows that cel's glyphs and stamps.

Toggle the panel at any time via **Sprite > Asemode > Open/Close Asemode Panel** (Command: `AsemodePanel`).

---

## 1. Anatomy of the Panel

| Layer default font | Cel font override |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode.png"><img alt="The Asemode panel showing the layer's default ATASCII font." src="../images/screenshots/dark/asemode.png" width="260"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-cel-font.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-cel-font.png"><img alt="The Asemode panel showing the BESCII font and its cel override cue." src="../images/screenshots/dark/asemode-panel-cel-font.png" width="260"></picture> |

1. **Document Header & Filters:** Displays the active layer name, font profile, and cell dimensions (or contextual status warnings), followed by stacked character-name search and Unicode block filter controls.
2. **Interactive Glyph Viewport & Embedded Footer:** Maximized scrollable glyph grid paired with an embedded bottom status bar showing live **Primary** (left-click) and **Secondary** (right-click) stamp swatches, the active or hovered character name with orientation badge, and a clickable tile-size pill (`12px` / `20px` / `28px` / `36px`).
3. **Right Vertical Tool Rail:** Compact `18×18` segmented Aseprite toolbuttons organized into four groups:
   - **Stamp Click Target Toggle:** Switches left-click stamp transforms between **Primary** and **Both** stamps (right-clicking any transform icon always targets the Secondary stamp).
   - **Stamp Transforms:** Swap ink/cell colors, flip horizontal/vertical, rotate 90° CCW/CW, and reset orientation.
   - **Selection Actions:** Replace in selection, copy selected cells, and paste cells.
   - **Settings Anchor:** Opens **Asemode Settings** from the bottom-right corner.
   - **Compact Overflow (`...`):** When you reduce the panel height below the full rail height, inter-group gaps tighten smoothly and overflowed buttons move into a bottom **`...` (More Tools)** button. Clicking **`...`** opens an in-canvas flyout strip to the left of the rail that preserves full left/right-click stamp transforms, stays open for repeated stamp adjustments, wraps button groups cleanly onto multiple rows in narrow panels, and dismisses automatically on one-shot actions, outside clicks, or `Escape`.
4. **Ink & Cell Colors:** Use Aseprite's native color picker. The glyph uses **Foreground Color** (ink) and the cell uses **Background Color** (cell).

| Overflow collapsed (`...`) | 1-row overflow flyout | Compact 2-row wrapped flyout |
| :---: | :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-overflow.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-overflow.png"><img alt="The Asemode panel resized shorter with the bottom More Tools overflow button." src="../images/screenshots/dark/asemode-panel-overflow.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-overflow-flyout.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-overflow-flyout.png"><img alt="The Asemode panel with the horizontal tool rail overflow flyout open." src="../images/screenshots/dark/asemode-panel-overflow-flyout.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-overflow-compact.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-overflow-compact.png"><img alt="The compact Asemode panel with the overflow flyout wrapped into two grouped rows." src="../images/screenshots/dark/asemode-panel-overflow-compact.png" width="175"></picture> |

---

## 2. Drawing with Native Aseprite Tools

- **Pencil (`B`):** Left-click paints the **Primary Stamp**; right-click paints the **Secondary Stamp**.
- **Paint Bucket (`G`):** Fills contiguous cells sharing matching glyphs or colors.
- **Line & Shapes (`L`, `U`):** Draws straight borders, hollow boxes, or filled areas using the active stamp.
- **Selection (`M`, Lasso):** Selects cell regions for copying, pasting, or search-and-replace.

> [!TIP]
> Turn on Aseprite's grid (**View > Show > Grid**) to see character boundaries as you paint.

---

## 3. The Dual Stamp & Color System

```text
Character cell
+-------+
|   A   |  A: ink color
+-------+  Surrounding area: cell color
```

- **Primary Stamp:** Bound to your primary brush action (left mouse button).
- **Secondary Stamp:** Bound to your secondary brush action (right mouse button) - ideal for shadow fills, solid blocks, or background clears.
- **Ink Color:** Comes from Aseprite's **Foreground Color**; change it in the native color picker.
- **Cell Color:** Comes from Aseprite's **Background Color**; change it in the native color picker.
- **Transparent Cells:** Set the **Background Color** alpha to `0` to let underlying pixel art or backdrop layers show through cleanly.

---

## 4. Stamp Orientation Transforms

Manipulate stamps using the panel buttons or menu commands under **Sprite > Asemode > Stamps**:

| Action | Command Identifier | Description |
| :--- | :--- | :--- |
| **Swap Colors** | `AsemodeSwapColors` | Inverts foreground and background colors. |
| **Flip Horizontal** | `AsemodeFlipHorizontal` | Mirrors glyph across the vertical axis. |
| **Flip Vertical** | `AsemodeFlipVertical` | Inverts glyph across the horizontal axis. |
| **Rotate 90° CW** | `AsemodeRotateClockwise` | Rotates the stamp 90° clockwise. |
| **Rotate 90° CCW** | `AsemodeRotateCounterclockwise` | Rotates the stamp 90° counter-clockwise. |
| **Reset Orientation**| `AsemodeResetOrientation` | Clears all rotation and flip states. |

> [!NOTE]
> All transform actions can target the **Primary Stamp**, **Secondary Stamp**, or **Both Stamps** via their respective submenus.

---

## 5. The Glyph Browser & Unicode Navigation

1. **Selecting Glyphs:** Left-click any grid cell to set the **Primary Stamp**; right-click to set the **Secondary Stamp**.
2. **Filtering by Group, Recently Used, or Most Used Glyphs:** Use the category dropdown (default: `"All characters"`) to switch to **Recently used**, **Most used: all frames**, or **Most used: current frame**, or jump between Unicode blocks present in the active font (such as *Basic Latin*, *Latin-1 Supplement*, *Box Drawing*, *Block Elements*, or *Geometric Shapes*).
3. **Searching:** Type into the search field (`placeholder: "Character name"`) to filter by character name (e.g., `heart`, `arrow`, `box`) or code point (`U+2588`).
4. **Recently used:** Select **Recently used** to browse the stamps you most recently drew to the canvas across sessions, filtered to glyphs supported by the active layer's font. Selecting, rotating, or recoloring a stamp in the panel does not add it to **Recently used** until you actually draw it on the canvas (or apply it with **Replace Selection**). By default, **Recently used** lists each character once; enable **Orientation** and/or **Colors** under **Glyph views** in **Asemode Settings** to separate and restore rotated, flipped, or colorized variants.
5. **Most used glyphs:** Select **Most used: all frames** in the category dropdown to browse cells on the active text layer across the animation ordered by frequency, or **Most used: current frame** to limit the list to the active frame. Hover over a glyph to see its orientation badge (when orientation awareness is enabled) and exact occupied cell count in the footer and status bar. A linked cel contributes once for each frame where it appears. Cells outside the canvas are excluded; partly visible cells are included.

When you switch frames, the panel updates the profile and glyph list for that cel. Stamps stay separate for each font profile on the layer.

On upgrade, **Recently used** drops older entries that stored only a character. Those entries could come from selecting a glyph. Entries with saved colors and orientation carry over.

Both **Recently used** and **Most used** follow a WYSIWYG rule configured in **Asemode Settings > Glyph views**:
* **Orientation:** When enabled (default for **Most used**), distinct rotations and flips appear as separate cells and clicking restores that cell's orientation. When disabled (default for **Recently used**), cells share your active orientation.
* **Colors:** When enabled, distinct foreground/background color pairs appear as separate cells rendered in their own colors, and clicking restores those colors (left-click updates primary and Aseprite's active colors; right-click updates only the secondary stamp). When disabled (default for both), cells preview and use your active ink and cell colors.

The **Most used** scan includes transparent and hidden cells, so a count can include cells that do not change the visible composite. While the view updates after an edit, it keeps the previous entries visible and shows an updating status. A warning indicates when invalid cells were skipped. Repair the document or undo the edit that caused the warning before relying on the count.

| Recently used (orientation and colors) | Most used (all frames) | Native RGBA tileset layer |
| :---: | :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-recent.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-recent.png"><img alt="The Asemode panel showing the Recently used glyph view with orientation and color awareness enabled." src="../images/screenshots/dark/asemode-panel-recent.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-used.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-used.png"><img alt="The glyph browser showing glyphs used on the active text layer via the category dropdown." src="../images/screenshots/dark/asemode-panel-used.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/asemode-panel-tileset.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/asemode-panel-tileset.png"><img alt="The Asemode panel displaying a native RGBA tileset layer with colorful tiles and live footer swatches." src="../images/screenshots/dark/asemode-panel-tileset.png" width="220"></picture> |

---

## 6. Panel Status Banners

When document state requires user attention, the top info area displays a contextual status banner.

| Banner Display | Status State | Recommended Action |
| :--- | :--- | :--- |
| **"Unlock and show the layer"** | Active layer is locked or hidden in the timeline. | Click the padlock or eye icon in the timeline to make it editable. |
| **"Layer unavailable: invalid layer data"** | Active layer font profile is missing or layer metadata is invalid. | Select a Textmode layer or restore the project's font data. |
| **"Layer unavailable: update Asemode"** | Project metadata requires a newer Asemode build. | Update Asemode to restore full editing support. |
| **"Select a primary stamp"** | Active primary stamp is missing or invalid in current font. | Click any character in the glyph grid to recreate the stamp. |

---

[← Previous: Getting Started](00-getting-started.md) • [User Guide Home](README.md) • [Next: Multi-Layer Architecture & Composition →](02-layers-and-composition.md)
