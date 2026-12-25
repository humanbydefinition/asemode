# Portable Interchange & Ecosystem Integration

[← Previous: Canvas, Grids & Regridding](04-canvas-and-grids.md) • [User Guide Home](README.md) • [Next: Native Operation Guards & Document Integrity →](06-native-guards-and-safety.md)

---

Asemode exchanges live, editable character-cell artwork with the **`textmode.art`** ecosystem by using the standard **Textmode Document** format. Asemode reads versions 4.0.0, 4.1.0, and 4.2.0, and writes version 4.2.0. Readers must support 4.2.0 before a writer switches to it.

Use `.textmode` for compact Create-compatible downloads and `.textmode.json` for readable, formatted interchange files.

---

## 1. The Textmode Document v4 Specification

The [Textmode Document format](https://github.com/humanbydefinition/textmode-document) is a platform-independent JSON schema representing multi-layer, animated textmode art:

- **Format and Metadata:** Format identifier (`textmode.document`), semantic version, and optional creation timestamp with generator information. Asemode migrates 4.0.0 and 4.1.0 inputs to canonical 4.2.0 documents.
- **Frames and Animation:** Ordered frame array with per-frame display duration (`durationMs`) and layer collections, including blank intervals.
- **Layer and Grid Architecture:** Unique layer IDs, optional per-frame display names, grid dimensions (`cols`, `rows`), cell pixel size (`cellWidth`, `cellHeight`), opacity, blend modes, visibility, and coordinate offsets. Names can change between frames; IDs identify the logical layer.
- **Font and Tileset Descriptors:** Version 4.1.0 supports font identity hashes (`sfnt-v1-sha256:<digest>`) and tileset references (`tileset-v1-sha256:<digest>`) with optional names and tileset color modes (`remap` or `native`). Each layer references one font or one tileset.
- **Per-frame profiles:** Asemode keeps a font or tileset change on the same native layer when only the cel profile changes. Export writes the profile used by each cel. A blend-mode change still requires separate native layers.
- **Layer names:** Version 4.2.0 stores an optional name on each frame snapshot. Asemode uses the current native layer name when it exports a cel. On import, it uses the first explicit name in selected frame order, or the ID when no name is present. If names differ across snapshots that become one native layer, Asemode keeps the first explicit name and reports `LAYER_NAMES_COLLAPSED`. A later export uses that native name for each cel. Version 4.0.0 and 4.1.0 names are ignored.
- **Cell Records:** 2D cell matrices with UTF-8 characters, independent 32-bit RGBA `foreground` (ink) and `background` (cell) colors, and per-cell stamp transforms (`flipX`, `flipY`, `rotation`).

| File choice | Import | Export |
| :--- | :--- | :--- |
| `.textmode` | Reads compact or formatted portable JSON. | Writes compact UTF-8 JSON. This is the default export choice, as in Create. |
| `.textmode.json` | Reads compact or formatted portable JSON. | Writes UTF-8 JSON with two-space indentation and a trailing newline. |
| `.json` | Accepted by the file picker and validated as a Textmode Document. | Keeps an explicitly chosen `.json` filename for formatted JSON. |

The JSON `format` and `formatVersion` fields identify the document. File suffixes are discovery and naming hints, not validation rules.

### Blend Modes

Asemode accepts 19 portable blend-mode names on import. These are the names that Create and textmode.js use: `normal`, `additive`, `multiply`, `screen`, `subtract`, `darken`, `lighten`, `overlay`, `softLight`, `hardLight`, `colorDodge`, `colorBurn`, `difference`, `exclusion`, `hslHue`, `hslSaturation`, `hslColor`, `hslLuminosity`, and `divide`.

Asemode maps each name to the matching Aseprite blend mode and writes the same name on export. Import and export do not change the name. For example, Asemode maps `hslHue` to the Aseprite `HSL_HUE` blend mode and `divide` to `DIVIDE`.

If a document contains a different blend-mode name, Asemode rejects the import. The error code is `UNSUPPORTED_BLEND_MODE`. The error path identifies the layer, for example `$.frames[0].layers[0].blendMode`. Asemode does not replace an unknown name with `normal`.

Some native Aseprite blend modes have no portable name. For example, the `SRC` mode has no equivalent in the list above. If an Asemode layer uses such a mode, export fails with `UNSUPPORTED_BLEND_MODE`. Change the layer blend mode to a supported mode and export again. Asemode does not write a different name in place of the native mode.

---

## 2. Exporting a Textmode Document

1. Choose **Sprite > Asemode > Export..** (Command: `AsemodeExport`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/export.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/export.png">
  <img alt="Export Textmode Document dialog showing the destination picker, file format selector, frame mode options, and layer selection." src="../images/screenshots/dark/export.png" width="500">
</picture>

2. In the **Export Textmode Document** dialog, configure:
   - **Textmode Document:** Select the destination path.
   - **File format:** Keep **.textmode (compact JSON)** for the default compact file, or choose **.textmode.json (formatted JSON)** for a readable file with two-space indentation.
   - **Frames:** Choose **All frames** or **Active frame**.
   - **Layers:** Choose **All Asemode layers** or **Active Asemode layer**.

   Switching the file format keeps the current directory and filename stem. Asemode adds the chosen suffix when a name has no recognized suffix, preserves a compatible suffix and its case, and replaces one conflicting recognized suffix. For example, `poster.JSON` stays `poster.JSON` for formatted JSON and becomes `poster.textmode` for compact JSON. An extensionless name such as `poster` becomes `poster.textmode` or `poster.textmode.json`.
3. Click **Export** to prepare the document.
4. Review the summary in the **Review Textmode Export** dialog:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/review-export-warnings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/review-export-warnings.png">
  <img alt="Review Textmode Export dialog with warnings detailing excluded raster layers and out-of-bounds cells." src="../images/screenshots/dark/review-export-warnings.png" width="520">
</picture>

- Confirms the **File**, **Format**, **Frames:**, **Layers:**, and **Coverage:** (**Current canvas**).
- Highlights diagnostic notices, such as `Native layers are not exported.` or omitted occupied cells outside the canvas.
- Warns if a tileset uses an Alpha or Luminance mask. Portable remap uses the Textmode mask, so those layers can look different after import.
5. Click **Save** to write the reviewed file. If the final file exists, Asemode asks for confirmation before replacing it. Closing the review cancels the export without writing.

Layers split on import because their blend mode changes across frames remain separate native layers on export. Font and tileset changes alone stay on one native layer.

---

## 3. Importing a Textmode Document

1. Choose **Sprite > Asemode > Import Textmode Document..** (Command: `AsemodeImport`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-json.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-json.png">
  <img alt="Import Textmode Document file selection dialog." src="../images/screenshots/dark/import-json.png" width="500">
</picture>

2. Select a `.textmode`, `.textmode.json`, or plain `.json` file and click **Read document**. Asemode reads the file on the main thread, validates its contents, and matches fonts asynchronously. The file picker lists `.textmode` and `.json` filters; `.textmode.json` and plain `.json` both use the `.json` filter. Any selected path is validated by content.
3. In **Import Textmode Layers**, choose **New sprite** or **Add layers to active
   sprite**. The **Default font** supplies a font for layers without a match.
   Exact font and tileset matches are selected automatically.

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

The import preserves frame order, millisecond timing, blank intervals, per-frame layer presence and labels, supported presentation, layer order, and font or tileset references subject to Asemode's compatibility rules. Layer names never change identity or font and blend grouping. One successful import is a single undoable Aseprite transaction.

---

## 4. Troubleshooting Import Issues

If an imported file uses an unsupported format version, contains invalid syntax, contains a conversion Asemode cannot represent, or lacks filesystem permissions, Asemode displays the **Import needs changes** dialog.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/import-needs-changes.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/import-needs-changes.png">
  <img alt="Import needs changes dialog explaining schema validation issues and recommending fixes." src="../images/screenshots/dark/import-needs-changes.png" width="520">
</picture>

- **Diagnostic details:** Outlines the exact syntax error, schema issue with its JSON path, missing font or tileset reference, or host file access notice.
- **Resolution:** Click **Back to options** to return to the file picker and choose another file. Use Textmode Document 4.0.0, 4.1.0, or 4.2.0. Older portable documents and legacy `textmode.layer` files can be opened in Create and re-exported as 4.2.0.
- **Create project files:** If a file is a historical Create project, either compressed with a `TMP2` header or JSON with the `create.textmode.art.project` format identifier, Asemode tells you to open it in Create and export it as a Textmode Document. In [create.textmode.art](https://create.textmode.art/), open the project, choose **File > Export > Textmode document**, select `.textmode` or `.textmode.json`, then import that export in Asemode.
- **File size limits:** Asemode accepts input and output documents up to 64 MiB and up to 4,000,000 dense cells. Create accepts files up to 256 MiB, so a valid Create file can exceed Asemode's limits. If only the formatted `.textmode.json` output exceeds the limit while compact output fits, choose **.textmode (compact JSON)** or select fewer frames or layers.
- **Blend modes:** If import reports `UNSUPPORTED_BLEND_MODE`, the document contains a blend-mode name that is not in the 19-name list in [Blend Modes](#blend-modes). If export reports the same code, an Asemode layer uses a native Aseprite mode with no portable name, such as `SRC`. Change the name in the source document, or change the layer blend mode in Aseprite, and try again.

Asemode uses one Unicode scalar per editable cell and per tile key. A map with a flag emoji or a letter followed by a combining mark produces an error. For Playscii maps with one complete mapping row per image row, Asemode accepts text and emoji presentation selectors after a base character and uses the base character as the key.

Playscii maps can repeat characters or leave tiles unlabeled. Asemode keeps the first occurrence of each character and assigns the other tiles deterministic private-use keys based on their sheet positions. These keys are part of the portable tileset ID. To match a document that uses them, import the original image and map in Asemode or use a tool that assigns the same keys.

If a document exported by an older Asemode build cannot match its tileset, select the original tileset in the library and re-export the document. Asemode verifies saved tilesets and uses the canonical ID when exporting them.

### Sharing fonts and tilesets

Textmode Documents reference fonts and tilesets by identity. Share custom font files separately. For custom tilesets, also share the matching sheet image and character map so the receiver can import the same asset and match its identity. If the exact asset is not available on the other side, choose an explicit font or tileset substitution in **Import Textmode Layers** and review the listed notices before importing.

---

## 5. Ecosystem Recipes

- **[create.textmode.art](https://create.textmode.art/):** Export a `.textmode` download from the web canvas, choose **Sprite > Asemode > Import Textmode Document..**, edit the artwork in Aseprite, then export `.textmode` or `.textmode.json` from Asemode and open either file in Create again. Create imports both suffixes and its default download is `.textmode`.
- **[export.textmode.art](https://export.textmode.art/):** Convert photos, pixel art, or video frames into textmode representations, download the `.textmode.json`, and import directly into Aseprite.
- **[textmode.js](https://github.com/humanbydefinition/textmode.js):** Use [textmode.export.js](https://github.com/humanbydefinition/textmode.export.js) in your JavaScript sketches to export animated text cels for editing in Aseprite.
- **[Textmode Overlay](https://extension.textmode.art/):** Capture browser textmode sessions and inspect them directly in Aseprite.

---

[← Previous: Canvas, Grids & Regridding](04-canvas-and-grids.md) • [User Guide Home](README.md) • [Next: Native Operation Guards & Document Integrity →](06-native-guards-and-safety.md)
