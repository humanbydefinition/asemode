# Portable Interchange & Ecosystem Integration

[← Previous: Canvas, Grids & Regridding](04-canvas-and-grids.md) • [User Guide Home](README.md) • [Next: Native Operation Guards & Document Integrity →](06-native-guards-and-safety.md)

---

Asemode is designed as an open creative hub within the **`textmode.art`** ecosystem. By supporting the standard **Textmode Document v4** (`.textmode.json`) format, you can exchange live, editable character-cell artwork between Aseprite and web tools, animation libraries, and external converters.

---

## 1. The Textmode Document v4 Specification

The [Textmode Document format](https://github.com/humanbydefinition/textmode-document) is a platform-independent JSON schema representing multi-layer, animated textmode art:

- **Format & Metadata:** Format identifier (`textmode.document`), semantic version (`4.0.0`), and optional creation timestamp with generator info.
- **Frames & Animation:** Ordered frame array with per-frame display duration (`durationMs`) and layer collections.
- **Layer & Grid Architecture:** Unique layer IDs, grid dimensions (`cols`, `rows`), cell pixel size (`cellWidth`, `cellHeight`), opacity, blend modes, and coordinate offsets.
- **Font Descriptors:** Font identity hashes (`sfnt-v1-sha256:<digest>`) and family names.
- **Cell Records:** 2D cell matrices with UTF-8 characters, independent 32-bit RGBA `foreground` (ink) and `background` (cell) colors, and per-cell stamp transforms (`flipX`, `flipY`, `rotation`).

---

## 2. Exporting Artwork to JSON

1. Choose **Sprite > Asemode > Export..** (Command: `AsemodeExport`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/export.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/export.png">
  <img alt="Export Textmode Document dialog showing target file selector, frame mode options, and layer selection." src="../images/screenshots/dark/export.png" width="500">
</picture>

2. In the **Export Textmode Document** dialog, configure:
- **Artwork JSON:** Select the destination `.textmode.json` file path.
- **Frames:** Choose **All frames** or **Active frame**.
- **Layers:** Choose **All Asemode layers** or **Active Asemode layer**.
Click **Export** to prepare the export summary.

3. Review the export summary in the **Review Textmode Export** dialog:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/review-export-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/review-export-warnings.png">
  <img alt="Review Textmode Export dialog with warnings detailing excluded raster layers and out-of-bounds cells." src="../images/screenshots/dark/review-export-warnings.png" width="520">
</picture>

- Confirms **Frames:**, **Layers:**, and **Coverage:** (**Current canvas**).
- Highlights any diagnostic notices, such as `Native layers are not exported.` or omitted occupied cells outside the canvas.
- Warns if a tileset uses an Alpha or Luminance mask. Portable JSON uses the Textmode mask for remap layers, so those layers can look different after import.
4. Click **Save JSON** to write the `.textmode.json` file.

---

## 3. Importing JSON Artwork

1. Choose **Sprite > Asemode > Import Textmode JSON..** (Command: `AsemodeImport`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-json.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-json.png">
  <img alt="Import Textmode JSON file selection dialog." src="../images/screenshots/dark/import-json.png" width="500">
</picture>

2. Under **Artwork JSON**, select your `.textmode.json` file and click **Read document**. Asemode reads the document and matches fonts asynchronously.
3. In **Import Textmode Layers**, choose **New sprite** or **Add layers to active
   sprite**. The **Default font** supplies a font for layers without a match.
   Exact matches are selected automatically.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-layers.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-layers.png">
  <img alt="Import Textmode Layers dialog showing file summary, destination, default font, read-only cell size, and Ready to import status." src="../images/screenshots/dark/import-layers.png" width="460">
</picture>

4. Check the read-only **Cell size**. A new sprite uses the size stored in
   the document. An existing Asemode sprite uses its own grid. If the selected
   layers use different cell sizes or exceed the import limits, choose a shared
   size in the **W** and **H** fields that appear, or click **Choose smaller
   cells...** when font masks or staging memory exceed the budget.
5. Open the **Layers** tab to include or exclude a layer in a particular frame,
   or to choose another font or tileset for it. Notices update automatically.
   Open the **Notices** tab (or click **Inspect notices** on the **Import**
   tab) to inspect and filter them by category. Unavailable characters appear
   as spaces while keeping their Unicode values. If a font clips, **Fit to
   cells** tries a size that fits the imported characters, and **Preview
   clipped...** inspects the affected fonts. When notices are listed, check
   **Accept the listed import changes** below the divider to confirm them
   before importing.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-layers-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-layers-warnings.png">
  <img alt="Import Textmode Layers dialog on the Notices tab with category filter pills, tagged scrollable diagnostic list, clipping preview and Fit to cells actions, and confirmation checkbox." src="../images/screenshots/dark/import-layers-warnings.png" width="520">
</picture>

6. Click **Import** when the current choices are ready.

---

## 4. Troubleshooting Import Issues

If an imported file uses an unsupported format version, contains invalid syntax, or lacks filesystem permissions, Asemode displays the **Import needs changes** dialog.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-needs-changes.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-needs-changes.png">
  <img alt="Import needs changes dialog explaining schema validation issues and recommending fixes." src="../images/screenshots/dark/import-needs-changes.png" width="520">
</picture>

- **Diagnostic Details:** Outlines the exact syntax error, missing font reference, or OS sandboxing notice.
- **Resolution:** Click **Back to options** to return to the configuration modal and adjust your settings. Use Textmode Document 4.0.0 or 4.1.0.

Asemode uses one Unicode scalar per editable cell and per tile key. A map with a flag emoji or a letter followed by a combining mark produces an error. For Playscii maps with one complete mapping row per image row, Asemode accepts text and emoji presentation selectors after a base character and uses the base character as the key.

Playscii maps can repeat characters or leave tiles unlabeled. Asemode keeps the first occurrence of each character and assigns the other tiles deterministic private-use keys based on their sheet positions. These keys are part of the portable tileset ID. To match a document that uses them, import the original image and map in Asemode or use a tool that assigns the same keys.

If a document exported by an older Asemode build cannot match its tileset, select the original tileset in the library and re-export the document. Asemode verifies saved tilesets and uses the canonical ID when exporting them.

---

## 5. Ecosystem Recipes

- **[create.textmode.art](https://create.textmode.art/):** Export a `.textmode.json` from the web canvas and open it in Aseprite to add detailed pixel art layers, shading, and multi-frame animation.
- **[export.textmode.art](https://export.textmode.art/):** Convert photos, pixel art, or video frames into textmode representations, download the `.textmode.json`, and import directly into Aseprite.
- **[textmode.js](https://github.com/humanbydefinition/textmode.js):** Use [textmode.export.js](https://github.com/humanbydefinition/textmode.export.js) in your JavaScript sketches to export animated text cels for editing in Aseprite.
- **[Textmode Overlay](https://extension.textmode.art/):** Capture browser textmode sessions and inspect them directly in Aseprite.

---

[← Previous: Canvas, Grids & Regridding](04-canvas-and-grids.md) • [User Guide Home](README.md) • [Next: Native Operation Guards & Document Integrity →](06-native-guards-and-safety.md)
