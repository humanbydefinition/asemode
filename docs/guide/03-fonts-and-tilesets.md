# 03 · Fonts & Tilesets

[← Previous: Layers, Animation & Editing](02-layers-and-editing.md) • [User Guide Home](README.md) • [Next: Grids, Transforms & Protected Operations →](04-grids-and-protected-operations.md)

---

Use bundled retro pixel fonts, import static TrueType/OpenType fonts, or slice custom sprite-sheet tilesets into your local Library.

## 1. The Fonts & Tilesets Browser

Open **Sprite > Asemode > Fonts & Tilesets..** to browse installed fonts and tilesets, add layers, or replace fonts on the active layer or cel selection.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font.png">
  <img alt="Fonts and Tilesets dialog showing the filter, search box, import buttons, asset list, specimen preview, sizing controls, and action buttons." src="../images/screenshots/dark/font.png" width="520">
</picture>

The dialog stays **live-reactive** while open: switch sprites, layers, or timeline cel selections in Aseprite and the preview, sizing options, and replace button label update automatically.

- **Filter & Search:** Filter by `All`, `Fonts`, or `Tilesets`, and search by name.
- **Sizing options (vector fonts):**
  - **Fit to cells:** Automatically picks the largest crisp font size that fits the sprite's cell dimensions without stretching. It checks characters used in the target cels/layer (or common characters for a new layer) and reduces size only when needed to avoid clipping.
  - **Custom:** Lets you pick any exact pixel size (`8`–`128` px).
  - On an unmanaged RGB sprite (no textmode grid yet), choose **Automatic** or **Custom** under **Cell dimensions** to establish the sprite's grid.
- **Color mode (tilesets):** Choose **Color-remapped (monochrome)** to tint tiles with your foreground and background colors, or **Native tile colors (RGBA)** to keep the image's original colors and transparency.
- **Footer actions:**
  - **Add layer..** creates a new textmode layer with the selected font or tileset.
  - **Replace font.. / Replace layer.. / Replace N cels..** replaces the font or tileset on the active single-frame layer, whole multi-frame layer, or selected timeline cels.

## 2. Bundled Retro Fonts

Official Asemode releases include **18 curated pixel fonts**:

| Font | Native Cell Size | Author |
| :--- | :--- | :--- |
| **ATASCII** | 8×8 px | Damian Vila |
| **BESCII** | 8×8 px | Damian Vila |
| **CHUNKY** | 8×8 px | batfeula |
| **CPC464** | 8×8 px | Damian Vila |
| **Cultist Script** | 8×8 px | littlebitspace |
| **DUNGEON.mode** | 8×8 px | datagoblin |
| **FROGBLOCK** | 8×8 px | Polyducks |
| **IBM CGA** | 8×8 px | VileR |
| **Kitchen Sink** | 6×8 px | Retroshark and Polyducks |
| **Mycelium OG** | 8×8 px | littlebitspace |
| **Rook** | 8×8 px | Funky Tiger Highsaturn |
| **T64** | 8×8 px | littlebitspace |
| **UNSCII 8** | 8×8 px | Viznut |
| **UNSCII 8 Alt** | 8×8 px | Viznut |
| **UNSCII 8 Fantasy** | 8×8 px | Viznut |
| **UNSCII 8 MCR** | 8×8 px | Viznut |
| **UNSCII 8 Thin** | 8×8 px | Viznut |
| **UrsaFont** | 8×8 px | UrsaFrank |

Use each font's native cell size or whole-number multiples (such as 16×16 px for an 8×8 font) for crisp pixel edges. You can inspect character specimens, author credits, and source links anytime under **Sprite > Asemode > About..** (**Fonts** tab); full license texts are listed in [Third-Party Notices](../../THIRD_PARTY_NOTICES.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/about-fonts.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/about-fonts.png">
  <img alt="About dialog Fonts tab showing a bundled font specimen, author credit, and Author website and Font source buttons." src="../images/screenshots/dark/about-fonts.png" width="520">
</picture>

## 3. Importing Custom Fonts (.ttf / .otf)

Asemode supports static TrueType (`.ttf`) and OpenType (`.otf`) fonts. Variable fonts, color fonts, font collections (`.ttc`), and WOFF files are not supported.

1. In **Fonts & Tilesets..**, click **+ Font..** to open **Import Font**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-upload.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-upload.png">
  <img alt="Import Font dialog showing file picker, interactive glyph preview deck, preview size control, display name, and Save to Library button." src="../images/screenshots/dark/font-upload.png" width="520">
</picture>

2. Select a `.ttf` or `.otf` file in **Font file**.
3. Inspect the interactive glyph preview deck: hover or use arrow keys to inspect individual glyphs, and optionally adjust **Font size** to preview pixel metrics (this preview size is not locked into the saved font).
4. Set a **Display name** and click **Save to Library**.

Saving installs the font into your local Library. Select it in **Fonts & Tilesets..** to add a layer or replace an existing layer or cel.

## 4. Importing Sprite-Sheet Tilesets

Turn any grid-aligned sprite sheet into a reusable Asemode tileset—either as tintable monochrome tiles or full-color RGBA tiles.

1. In **Fonts & Tilesets..**, click **+ Tileset..** to open **Import Tileset**.

| Monochrome / Playscii `.char` sheet | Native RGBA tileset sheet |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/tileset-import.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/tileset-import.png"><img alt="Import Tileset dialog showing a monochrome font sheet with slice grid and Playscii .char map." src="../images/screenshots/dark/tileset-import.png" width="380"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/tileset-import-rgba.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/tileset-import-rgba.png"><img alt="Import Tileset dialog showing a colorful RGBA sprite sheet with Native tile colors selected." src="../images/screenshots/dark/tileset-import-rgba.png" width="380"></picture> |

2. Choose a **Tileset image** (`PNG`, `BMP`, `GIF`, `WebP`, or `TGA`).
3. Configure slicing:
   - **Cols & Rows** (plus optional **Count**, **Margin**, and **Spacing**): Asemode suggests an initial grid and draws slice lines live over the sheet. Hover or press arrow keys on the preview to inspect each sliced tile in the magnified loupe.
   - **Optional `.char map`:** Attach a Playscii `.char` file or plain-grid `.txt` character map to map tiles to specific characters. Playscii maps automatically populate **Cols**, **Rows**, and **Count**. Repeated or unlabeled tiles receive unique keys automatically so every tile remains accessible in the glyph browser.
4. Pick a default **Color** mode:
   - **Color-remapped (monochrome):** Converts tile brightness into tintable ink/cell masks so you can paint each tile in any foreground and background color. Toggle the preview **Mask** overlay to inspect the monochrome result.
   - **Native tile colors (RGBA):** Preserves the sheet's full colors and alpha transparency directly.
5. Set a **Display name** and click **Save to Library**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-tileset.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-tileset.png">
  <img alt="Fonts and Tilesets dialog with a user tileset selected, showing its preview specimen and Color mode selector." src="../images/screenshots/dark/font-tileset.png" width="520">
</picture>

## 5. Font Metrics Preview & Clipping

Before committing a new layer or font replacement, Asemode shows **Font Metrics Preview**:

| Clean fit / per-cel scope | Clipping & missing glyphs |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-metrics-preview-scope.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-metrics-preview-scope.png"><img alt="Font Metrics Preview showing per-cel replacement scope and linked cel unlink notice." src="../images/screenshots/dark/font-metrics-preview-scope.png" width="320"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-metrics-preview-clipping.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-metrics-preview-clipping.png"><img alt="Font Metrics Preview highlighting clipped glyph pixels in orange and summarizing missing glyphs." src="../images/screenshots/dark/font-metrics-preview-clipping.png" width="320"></picture> |

- **Canvas & Grid:** Confirms cell pixel dimensions, column/row count, and whether the canvas has partial edge cells.
- **Scope & Linked cel:** On multi-frame replacements, confirms the exact target layer/frames and alerts you if a linked cel will be unlinked.
- **Missing:** Reports characters used in your artwork that do not exist in the replacement font. They render as spaces while keeping their original Unicode characters intact.
- **Clipping:** Pixels extending beyond the cell boundary appear highlighted in **orange**. Close the preview and choose a smaller custom font size—or resize the document's cells in **Grid..**—if visible strokes would be cropped.

## 6. Managing Your User Library

Click **Manage..** in **Fonts & Tilesets..** to organize imported fonts and tilesets:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/manage-user-fonts-populated.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/manage-user-fonts-populated.png">
  <img alt="Manage User Library dialog showing saved user fonts and tilesets, Rename, Remove, and usage quota." src="../images/screenshots/dark/manage-user-fonts-populated.png" width="500">
</picture>

- **Rename:** Select an item, edit **Display name**, and click **Rename**.
- **Remove..:** Removes an item from your local Library. Sprites that already use it keep their embedded font/tileset data, and your original files on disk are untouched.
- **Library quota:** Your local Library holds up to **64 items / 32 MiB**.
- **Recovery:** If saved Library data ever becomes unreadable, Asemode preserves the original data and offers a **Reset User Library** button.

---

[← Previous: Layers, Animation & Editing](02-layers-and-editing.md) • [User Guide Home](README.md) • [Next: Grids, Transforms & Protected Operations →](04-grids-and-protected-operations.md)
