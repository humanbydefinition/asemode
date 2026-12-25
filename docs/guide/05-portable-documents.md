# 05 · Portable Documents & `textmode.art`

[← Previous: Grids, Transforms & Protected Operations](04-grids-and-protected-operations.md) • [User Guide Home](README.md) • [Next: Settings, Shortcuts & Quick Reference →](06-settings-and-reference.md)

---

Exchange multi-layer, animated textmode artwork—including fonts, tilesets, per-cel overrides, and blend modes—between Asemode and the [`textmode.art`](https://textmode.art) ecosystem.

## 1. Supported Formats

Asemode works with portable **Textmode Documents** (`textmode.document` format):

- **Import:** Reads `.textmode`, `.textmode.json`, and `.json` files (versions **4.0.0**, **4.1.0**, and **4.2.0**).
- **Export:** Writes **4.2.0** documents as compact **`.textmode`** (default, smallest file size) or formatted **`.textmode.json`** (human-readable).

> [!NOTE]
> Legacy **[create.textmode.art](https://create.textmode.art/) project** files cannot be imported directly into Asemode. Open them in create.textmode.art and export them as a Textmode Document first.

## 2. Importing a Textmode Document

1. Open **Sprite > Asemode > Import Textmode Document..** and choose a `.textmode`, `.textmode.json`, or `.json` file.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-json.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-json.png">
  <img alt="Import Textmode Document file picker dialog." src="../images/screenshots/dark/import-json.png" width="460">
</picture>

2. Click **Read document** to inspect the document. Asemode matches every layer's fonts and tilesets against your installed Library and opens **Import Textmode Layers**.

### Reviewing the Three Tabs

| Import tab | Layers tab |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-layers.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-layers.png"><img alt="Import Textmode Layers dialog on the Import tab showing destination, default font, cell size, and notice summary." src="../images/screenshots/dark/import-layers.png" width="380"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-layers-overrides.png"><source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-layers-overrides.png"><img alt="Import Textmode Layers dialog on the Layers tab showing per-layer inclusion and font/tileset overrides." src="../images/screenshots/dark/import-layers-overrides.png" width="380"></picture> |

- **Import tab:** Choose whether to create a **New sprite** or **Add layers to active sprite**, pick a default fallback font, adjust cell dimensions when available, and confirm readiness. When notices are present, check **Accept the listed import changes** to enable **Import**.
- **Layers tab:** Toggle individual layers on or off (**Include this frame's layer**), check automatic font/tileset matches, or pick a replacement font or tileset in **Layer font**.
- **Notices tab:** Review filterable warnings or blockers (such as version migration, missing glyphs, clipped fonts, unsupported blend modes, or collapsed layer names).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-layers-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-layers-warnings.png">
  <img alt="Import Textmode Layers dialog on the Notices tab showing filterable diagnostics and Preview clipped and Fit to cells buttons." src="../images/screenshots/dark/import-layers-warnings.png" width="460">
</picture>

### Fixing Common Import Warnings

- **Clipped fonts:** Click **Fit to cells** to automatically shrink clipping fonts to fit the grid, or click **Preview clipped...** to inspect and fit individual font sources in the **Clipped Fonts** window.
- **Missing fonts or tilesets:** Either import the original `.ttf`/`.otf` or tileset into your Library first, or select a substitute font/tileset on the **Layers** tab.
- **Oversized canvas:** If the document exceeds Aseprite's canvas limits, use **Choose smaller cells...** on the **Import** tab to scale cell dimensions down cleanly.
- **Import needs changes:** If the selected file is unreadable, invalid JSON, or an unsupported format, Asemode explains what to fix and returns you to the file picker.

## 3. Exporting a Textmode Document

1. Open **Sprite > Asemode > Export..** while an Asemode layer is active.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/export.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/export.png">
  <img alt="Export Textmode Document dialog showing destination file, format, frames, and layers options." src="../images/screenshots/dark/export.png" width="440">
</picture>

2. Choose your destination file and options:
   - **File format:** Compact **`.textmode`** (recommended default) or formatted **`.textmode.json`**.
   - **Frames:** `All frames` or `Active frame`.
   - **Layers:** `All Asemode layers` or `Active Asemode layer`.
3. Click **Export** to inspect **Review Textmode Export**, then click **Save**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/review-export-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/review-export-warnings.png">
  <img alt="Review Textmode Export dialog showing export summary and warnings for excluded native layers and off-canvas cells." src="../images/screenshots/dark/review-export-warnings.png" width="420">
</picture>

The review screen highlights any differences before writing:

- **Native pixel layers** are skipped (only Asemode textmode layers are exported).
- **Partial edge cells** on the canvas boundary are included whole; occupied cells completely outside the canvas bounds are omitted.
- **Blend modes:** All 19 `textmode.art` blend modes export and import accurately. If an Asemode layer uses a native Aseprite blend mode outside those 19, switch it to one of the 19 supported modes before exporting.

## 4. Sharing Custom Fonts & Tilesets

Portable documents reference fonts and tilesets by identity rather than embedding font binaries or sprite-sheet images inside the export file:

- **Bundled fonts** match automatically on any machine running Asemode or `textmode.art`.
- **Custom fonts & tilesets:** Share the original `.ttf`/`.otf` font or sprite-sheet image (and `.char` map, if used) alongside your `.textmode` file. Once your collaborator adds them to their Library, Asemode matches them automatically on import.

## 5. `textmode.art` Ecosystem Workflows

- **Round-trip with [create.textmode.art](https://create.textmode.art/):** Export `.textmode` from Asemode, drag it into Create to edit in the browser, export back to `.textmode`, and open via **Import Textmode Document..**.
- **Convert images & video with [export.textmode.art](https://export.textmode.art/):** Convert photos, illustrations, or video clips into `.textmode` documents, then import into Asemode to paint over, refine frames, or layer with pixel art.
- **Capture generative art from [code.textmode.art](https://code.textmode.art/) / [textmode.js](https://github.com/humanbydefinition/textmode.js) & [Textmode Overlay](https://extension.textmode.art/):** Export JSON snapshots using [textmode.export.js](https://github.com/humanbydefinition/textmode.export.js) or the browser extension and import them directly into Asemode.

---

[← Previous: Grids, Transforms & Protected Operations](04-grids-and-protected-operations.md) • [User Guide Home](README.md) • [Next: Settings, Shortcuts & Quick Reference →](06-settings-and-reference.md)
