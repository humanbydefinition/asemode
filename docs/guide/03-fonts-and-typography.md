# Fonts & Typography System

[← Previous: Multi-Layer Architecture & Composition](02-layers-and-composition.md) • [User Guide Home](README.md) • [Next: Canvas, Grids & Regridding →](04-canvas-and-grids.md)

---

Typography is the core visual engine of textmode art. Asemode pairs a curated catalog of **18 bundled retro pixel typefaces**—11 in source builds and all 18 in official release builds—with an extensible **TrueType/OpenType font importer**, allowing you to bring classic or custom typefaces into your artwork.

---

## 1. Bundled Retro Font Catalog

Asemode comes pre-packaged with curated pixel fonts representing retro computing platforms and modern textmode art. Official release builds include all 18 fonts; source builds include the 11 default fonts. Only fonts installed in the current build appear in the library.

| Font Identifier | Display Name | Native Cell Size |
| :--- | :--- | :--- |
| `atascii` | ATASCII | 8×8 px |
| `bescii` | BESCII | 8×8 px |
| `chunky` | CHUNKY | 8×8 px |
| `cpc464` | CPC464 | 8×8 px |
| `cultist-script` | Cultist Script | 8×8 px |
| `dungeon-mode` | DUNGEON.mode | 8×8 px |
| `frogblock` | FROGBLOCK | 8×8 px |
| `ibm-cga` | IBM CGA | 8×8 px |
| `kitchen-sink` | Kitchen Sink | 6×8 px |
| `mycelium-og` | Mycelium OG | 8×8 px |
| `rook` | Rook | 8×8 px |
| `t64` | T64 | 8×8 px |
| `unscii-8` | UNSCII 8 | 8×8 px |
| `unscii-8-alt` | UNSCII 8 Alt | 8×8 px |
| `unscii-8-fantasy` | UNSCII 8 Fantasy | 8×8 px |
| `unscii-8-mcr` | UNSCII 8 MCR | 8×8 px |
| `unscii-8-thin` | UNSCII 8 Thin | 8×8 px |
| `ursafont` | UrsaFont | 8×8 px |

Use the native dimensions or matching whole-number multiples for the font’s cell size.

### Font Specimens & Licenses
Inspect character specimens, author attributions, and licenses for any font under **Sprite > Asemode > About..** on the **Fonts** tab:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/about-fonts.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/about-fonts.png">
  <img alt="About dialog Fonts tab showing specimen preview, font description, and open source license credits." src="../images/screenshots/dark/about-fonts.png" width="540">
</picture>

---

## 2. Managing Fonts

Open the font manager via **Sprite > Asemode > Fonts & Tilesets..** (Command: `AsemodeFont`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font.png">
  <img alt="Fonts &amp; Tilesets dialog showing the asset list, live specimen preview, sizing controls, and action buttons." src="../images/screenshots/dark/font.png" width="540">
</picture>

The manager lists installed bundled and user fonts and tilesets. Select an item to see its author and available source links. **Add layer..** adds a text layer. On a multi-frame sprite, **Set cel font..** applies the selected item to the active cel, or to the selected cels on that layer. **Replace layer..** applies it across the layer and clears cel overrides. On a single-frame sprite, **Replace font..** updates the layer and its cel together.

**Reset cel** returns the active cel to the layer's default font. You can assign a profile to an empty frame; Asemode creates a 1×1 cel that expands when you draw. If a target cel is linked to a cel outside the selected scope, the preview shows that Asemode will unlink it before changing the profile.

When you add a layer to an Asemode document or replace a font, the document's cell dimensions stay the same. **Fit to cells** selects a font size for those dimensions without stretching the font. It starts with the active cel's size for a cel assignment, the layer default size for a layer replacement, or the cell height when adding a layer. A cel assignment checks characters in its target frames. A layer replacement checks characters across the layer. It reduces the size only if those characters would extend outside their cells. For a new or empty target, it checks common characters instead.

Select **Custom** to choose the font size yourself. The preview reports the selected size, missing characters, and any outlines that may be clipped, including characters outside the fit check. If the font needs larger or differently shaped cells, open **Sprite > Asemode > Grid..** and select **Cell Size**. Changing cell size affects the document's textmode layers and requires a separate preview and confirmation.

---

## 3. Importing Custom TrueType/OpenType (.ttf/.otf) Fonts

Asemode turns static TrueType (`.ttf`) and OpenType (`.otf`) fonts into glyphs for your character cells. Variable fonts, color fonts, font collections (`.ttc`), and WOFF files are not supported; choose a regular `.ttf` or `.otf` file.

1. Open the library manager via **Sprite > Asemode > Fonts & Tilesets..**.
2. Click **+ Font..** to open the **Import Font** dialog.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-upload.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-upload.png">
  <img alt="Import Font dialog with a font file picker, glyph preview deck, preview sizing controls, display name, and Save to Library button." src="../images/screenshots/dark/font-upload.png" width="540">
</picture>

3. Choose a `.ttf` or `.otf` file using the **Font file** file picker.
4. Enter a **Display name** for the saved font.
5. Optionally adjust **Font size** (default `8`) to inspect glyph metrics and natural cell dimensions in the preview. Cell width and height are derived from the font at that size; this setting applies to the preview only and is not stored with the font.
6. Click **Save to Library**. The font is added to your user font catalog. If the same font is already in the Library, Asemode keeps its existing name and shows a notice.

The Import Font dialog only installs fonts into the Library. To apply a library font to artwork, select it in **Fonts & Tilesets..** and choose the action for the active cel, selected cels, or layer.

The **+ Tileset..** button opens the matching library-only **Import Tileset** dialog. Choose a sheet, configure slicing and the optional `.char` map, set a display name, and click **Save to Library**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/tileset-import.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/tileset-import.png">
  <img alt="Import Tileset dialog showing a sprite sheet with slice grid lines, magnified tile loupe, .char map picker, grid dimensions, and Save to Library button." src="../images/screenshots/dark/tileset-import.png" width="540">
</picture>

Choose **Color-remapped (monochrome)** to draw tiles with the character and cell colors, using the textmode brightness threshold. Choose **Native tile colors (RGBA)** to use the colors and transparency from the image.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-tileset.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-tileset.png">
  <img alt="Fonts &amp; Tilesets dialog with a user tileset selected, displaying its RGBA checkerboard specimen and Color mode selector." src="../images/screenshots/dark/font-tileset.png" width="540">
</picture>

You can import a Playscii tileset by choosing its image and original `.char` file. Asemode uses the columns and rows declared in the file. The filename in the header identifies the intended image, so you can also select a renamed copy. When you select a plain-grid map, enter the slice dimensions for the image.

For Playscii maps, the first occurrence of each character keeps its original key. Asemode assigns a Unicode private-use key to each repeated or unlabeled tile. Every tile stays available in the glyph browser, including artwork marked with a space in the map. Hover over the sheet in the import preview to see the key assigned to a tile.

---

## 4. Font Metrics Preview & Clipping Diagnostics

When you add a layer or replace a layer's font from the manager, Asemode analyzes character cell bounds and displays the **Font Metrics Preview**:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-metrics-preview.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-metrics-preview.png">
  <img alt="Font Metrics Preview showing font size, grid dimensions, natural bounds, baseline, clipping status, and sample glyphs." src="../images/screenshots/dark/font-metrics-preview.png" width="520">
</picture>

### Resolving Clipping Warnings
If a glyph's outline bounds extend beyond its cell, the preview shows pixels outside the cell in orange. The preview shows up to eight glyphs, with glyphs that may clip first. The **Clipping** count covers the full font job, not only the sample. When relevant, it also indicates whether glyphs already used on the layer may clip.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-metrics-preview-clipping.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-metrics-preview-clipping.png">
  <img alt="Font Metrics Preview showing missing glyph summary and orange glyph pixels outside the cell boundaries." src="../images/screenshots/dark/font-metrics-preview-clipping.png" width="520">
</picture>

When you apply a tileset, **Font Metrics Preview** displays the tileset name, color mode, and sample tiles within their full cell bounds:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/font-metrics-preview-tileset.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/font-metrics-preview-tileset.png">
  <img alt="Font Metrics Preview for a native-color tileset showing tile samples and full-cell bounds." src="../images/screenshots/dark/font-metrics-preview-tileset.png" width="520">
</picture>

> [!WARNING]
> If visible glyph pixels extend outside the cell, the canvas crops them. Outline bounds can extend outside a cell even when no visible pixels are cropped. To reduce clipping, close the preview and choose a smaller custom font size, or change the document's cell dimensions. Fitting cannot supply characters that are missing from the font.

---

## 5. User Font Management

Click **Manage..** in the Fonts & Tilesets manager to view your saved user fonts and tilesets, rename one, or remove it from the local Library:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/manage-user-fonts-populated.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/manage-user-fonts-populated.png">
  <img alt="Manage User Library dialog showing saved user fonts and tilesets, live specimen preview, display name, Library usage, and Rename and Remove buttons." src="../images/screenshots/dark/manage-user-fonts-populated.png" width="520">
</picture>

Select a font from **User font** to edit its **Display name**, then click **Rename** to save the new name. Click **Remove** and confirm to remove the font from the local Library. This does not remove font data already embedded in existing sprites or the original font file.

If the saved Library cannot be read, the dialog offers **Reset User Library**; reset discards the unreadable Library data.

---

[← Previous: Multi-Layer Architecture & Composition](02-layers-and-composition.md) • [User Guide Home](README.md) • [Next: Canvas, Grids & Regridding →](04-canvas-and-grids.md)
