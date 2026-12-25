# 04 · Grids, Transforms & Protected Operations

[← Previous: Fonts & Tilesets](03-fonts-and-tilesets.md) • [User Guide Home](README.md) • [Next: Portable Documents & `textmode.art` →](05-portable-documents.md)

---

Resize your character grid or cell pixel dimensions safely, rotate or flip the whole canvas, and understand which native Aseprite commands Asemode protects.

## 1. Resizing the Grid and Cell Size

Every Asemode sprite shares one cell grid across all of its textmode layers. Open **Sprite > Asemode > Grid..** to change either the number of cells or the pixel size of each cell.

| Grid Size tab | Cell Size tab |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/grid-size.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/grid-size.png"><img alt="Grid dialog on the Grid Size tab showing Columns and Rows inputs." src="../images/screenshots/dark/grid-size.png" width="320"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/grid.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/grid.png"><img alt="Grid dialog on the Cell Size tab showing Cell width and Cell height inputs." src="../images/screenshots/dark/grid.png" width="320"></picture> |

### Grid Size (Columns × Rows)
Changes how many columns and rows fit on the canvas without altering cell pixel size or font scaling:

- Anchored to the **top-left** corner so existing text stays aligned to the grid.
- Applies across all layers (including regular pixel art layers).
- Expanding reveals more area; shrinking hides cells past the right or bottom edge while retaining their data in case you expand back later.
- Click **Resize grid..** to review the **Confirm canvas size** summary before applying.

### Cell Size (Cell Width × Cell Height)
Changes the pixel dimensions of every cell (`1`–`128` px per side) and re-renders every installed font and tileset for the new cell geometry:

- On pure textmode sprites, the canvas resizes to preserve your column and row count.
- On mixed sprites (containing custom pixel art layers), the canvas pixel dimensions stay intact so your pixel art is not distorted; the visible column and row count adjusts instead.
- Click **Resize cells..** to review **Confirm regrid**, including any clipped glyphs, clipped cells, or cells that would move off-canvas.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/confirm-regrid-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/confirm-regrid-warnings.png">
  <img alt="Confirm regrid dialog showing size changes and content impact warnings." src="../images/screenshots/dark/confirm-regrid-warnings.png" width="420">
</picture>

## 2. Canvas Rotate and Flip

Asemode natively supports Aseprite's whole-canvas transform commands on textmode sprites:

- **Sprite > Rotate Canvas:** `90° CW`, `90° CCW`, and `180°`
- **Sprite > Flip Canvas:** `Horizontal` and `Vertical`

When you run these commands on a sprite with Asemode layers, Asemode transforms both the cell grid positions and each cell's glyph orientation (flips and 90° rotations) while preserving all character identities and colors—and keeps regular pixel art layers in sync.

## 3. Protected Native Operations

Asemode layers store character identities and dual colors inside Aseprite tilemaps. Certain native raster commands would silently corrupt that data, so Asemode blocks them and points you to the safe workflow:

| Native Aseprite Action | Behavior | Safe Alternative |
| :--- | :--- | :--- |
| **Filters & Color Effects** (Blur, Outline, Invert, Brightness/Contrast, Hue/Saturation, Color Curve, Replace Color, Despeckle) | Blocked with alert | Apply filters on a separate pixel art sprite or layer, or use **Replace..** to recolor cells. |
| **Sprite > Color Mode** (Indexed, Grayscale, More Options) | Blocked with alert | Keep sprites in **RGB Color** mode (required for independent ink and cell colors). |
| **Layer > Flatten / Flatten Visible** (affecting textmode layers) | Blocked with alert | Export flattened images via **File > Export As...**, or keep layers separate while editing. |
| **Layer > Convert To** (Background or regular layer) | Blocked with alert | Keep Asemode layers as tilemap layers; add a separate pixel layer if you need raster painting. |
| **Frame > Link Cels** (mismatched fonts/tilesets) | Blocked with alert | Set the selected cels to the same font or tileset in **Fonts & Tilesets..** before linking. |
| **Edit > Paste** (`Ctrl/Cmd+V`) | Blocked with alert | Use **Sprite > Asemode > Selection > Copy** and **Paste** (or the panel tool rail buttons). |
| **Edit > Insert Text** | Blocked with alert | Select glyphs in the **Asemode** panel to draw textmode cells. |
| **Sprite > Sprite Size / Canvas Size** | Blocked with alert | Use **Sprite > Asemode > Grid..** (**Grid Size** or **Cell Size** tab). |
| **Switch out of Tiles mode / Manual tileset mode** | Blocked with status-bar tip | Keep **Tiles** mode and **Manual** tileset mode active on Asemode layers. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/alert-native-link-cels.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/alert-native-link-cels.png">
  <img alt="Modal alert explaining that selected cels use different Asemode fonts or tilesets and cannot be linked until unified." src="../images/screenshots/dark/alert-native-link-cels.png" width="460">
</picture>

## 4. Error Safety & Undo

Every Asemode editing action commits as a standard Aseprite undo step (`Ctrl/Cmd+Z`). If an unexpected error occurs or another background Asemode task is still running, Asemode halts the action and leaves your existing artwork unchanged.

---

[← Previous: Fonts & Tilesets](03-fonts-and-tilesets.md) • [User Guide Home](README.md) • [Next: Portable Documents & `textmode.art` →](05-portable-documents.md)
