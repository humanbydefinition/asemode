# 06 · Settings, Shortcuts & Quick Reference

[← Previous: Portable Documents & `textmode.art`](05-portable-documents.md) • [User Guide Home](README.md)

---

Customize Asemode defaults, bind keyboard shortcuts, look up every menu command, and find quick answers to common questions.

## 1. Asemode Settings

Open **Sprite > Asemode > Settings..** (or click the gear icon at the bottom of the Asemode panel tool rail). Changes save automatically.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/settings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/settings.png">
  <img alt="Asemode Settings dialog showing New Textmode Sprite defaults, Glyph views options, Clear recent history, Reset defaults, and Keyboard Shortcuts." src="../images/screenshots/dark/settings.png" width="420">
</picture>

- **New Textmode Sprite defaults:** Set your preferred initial **Columns** (`1`–`1024`), **Rows** (`1`–`1024`), **Font**, **Font size** (`8`–`128` px), and **Background** color for new sprites.
- **Glyph views:**
  - **Recently used (`Orientation`, `Colors`):** When checked, clicking an entry in `Recently used` also restores its saved flip/rotation and/or ink and cell colors.
  - **Most used (`Orientation`, `Colors`):** Controls whether `Most used` groups glyphs by character only or tracks distinct orientations and color pairs separately (`Orientation` is enabled by default).
  - **Clear recent history:** Wipes your cross-project `Recently used` list without affecting your artwork or `Most used` scans.
- **Reset defaults:** Restores all new-sprite defaults and glyph view toggles to factory values.
- **Keyboard Shortcuts...:** Jumps directly to Aseprite's shortcut editor.

## 2. Keyboard Shortcuts

Asemode does not override your existing Aseprite shortcuts. To assign your own keys:

1. Open **Sprite > Asemode > Keyboard Shortcuts...** (or **Edit > Keyboard Shortcuts...**).
2. Type `Asemode` (or any command title below, such as `Flip Horizontally` or `Replace`) in the search bar.
3. Click **Add**, press your preferred key combination, and click **OK**.

**High-value actions to bind first:**
- **Open/Close Asemode Panel** — quickly tuck the glyph picker away while painting.
- **Primary Stamp** transforms (`Swap Ink and Cell Colors`, `Flip Horizontally`, `Flip Vertically`, `Rotate 90° Clockwise`, `Rotate 90° Counterclockwise`, `Reset Orientation`) — ideal for box-drawing and directional tiles.
- **Selection > Replace..**, **Copy**, and **Paste** — fast batch editing without reaching for the menu.
- **Fonts & Tilesets..** — jump straight into font/tileset switching across layers and cels.

## 3. Command Directory

Every command is available from **Sprite > Asemode**, **View > Run Command**, and **Keyboard Shortcuts...**.

### Document & Workspace

| Menu Location | Command | Enabled When |
| :--- | :--- | :--- |
| `Sprite > Asemode` | **New Textmode Sprite..** | Always |
| `Sprite > Asemode` | **Import Textmode Document..** | Always |
| `Sprite > Asemode` | **Open/Close Asemode Panel** | Always |
| `Sprite > Asemode` | **Add Textmode Layer..** | Eligible RGB sprite is open |
| `Sprite > Asemode` | **Fonts & Tilesets..** | Always |
| `Sprite > Asemode` | **Grid..** | Asemode sprite is open |
| `Sprite > Asemode` | **Export..** | Active layer is an Asemode layer |
| `Sprite > Asemode` | **Settings..** | Always |
| `Sprite > Asemode` | **Keyboard Shortcuts...** | Always |
| `Sprite > Asemode` | **About..** | Always |

### Selection

| Menu Location | Command | Enabled When |
| :--- | :--- | :--- |
| `Sprite > Asemode > Selection` | **Replace..** | Active layer is an Asemode layer |
| `Sprite > Asemode > Selection` | **Copy** | Active selection on an Asemode layer |
| `Sprite > Asemode > Selection` | **Paste** | Active layer is an Asemode layer and cells were copied |

### Stamps (`Primary`, `Secondary`, `Both`)

Found under **Sprite > Asemode > Stamps > Primary / Secondary / Both**:

- **Swap Ink and Cell Colors**
- **Flip Horizontally**
- **Flip Vertically**
- **Rotate 90° Counterclockwise**
- **Rotate 90° Clockwise**
- **Reset Orientation**

## 4. Frequently Asked Questions

**Why do Asemode layers require RGB Color Mode?**
Each character cell can use its own foreground and background RGBA colors independently. Indexed and Grayscale sprites cannot store arbitrary dual-channel cell colors. Convert existing sprites via **Sprite > Color Mode > RGB Color** first.

**How do I draw with a transparent cell background?**
Set Aseprite's **Background Color** alpha to `0`. Only the foreground glyph strokes will be painted, allowing lower pixel art or textmode layers to show through.

**How do I change the font on just one frame (or a few frames)?**
Select that cel or frame range in Aseprite's Timeline, open **Sprite > Asemode > Fonts & Tilesets..**, choose your font or tileset, and click **Replace font..** or **Replace N cels..**. To unify the entire layer again, select the layer header in the Timeline and click **Replace layer..**.

**Can I export a normal PNG or GIF from an Asemode sprite?**
Yes. Because Asemode layers render natively inside Aseprite, use **File > Export As...** as usual for PNG, GIF, sprite sheets, or video. Use **Sprite > Asemode > Export..** when you want an editable `.textmode` or `.textmode.json` file.

**Why did Asemode block `Ctrl/Cmd+V` or a raster filter?**
Raw pixel pastes and raster filters would corrupt the tilemap data that stores character identities. Use **Sprite > Asemode > Selection > Copy / Paste** for textmode cells, and apply raster filters on a separate pixel art sprite or layer.

**What happens if I open a sprite or `.textmode` file whose custom font I don't have installed?**
- **Existing `.aseprite` sprites** embed their own font and tileset data, so they always open and remain editable without the original `.ttf` or sheet file.
- **Portable `.textmode` imports** let you pick any installed font or tileset as a substitute on the **Layers** tab, or import the original font/tileset into your Library first.

---

[← Previous: Portable Documents & `textmode.art`](05-portable-documents.md) • [User Guide Home](README.md)
