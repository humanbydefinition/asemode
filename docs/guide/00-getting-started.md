# 00 · Getting Started

[User Guide Home](README.md) • [Next: Panel & Drawing →](01-panel-and-drawing.md)

---

Install Asemode, create your first textmode sprite, and learn how to add textmode layers to existing pixel art.

## Requirements

- **Aseprite 1.3.18.6 or later** (standard build).
- **RGB Color Mode** for any sprite that contains Asemode layers. If you want to add textmode layers to an Indexed or Grayscale sprite, convert it first via **Sprite > Color Mode > RGB Color**.
- Sprites already managed by another tile-management extension are not supported.

## Installation

1. Download the `.aseprite-extension` package from [GitHub Releases](https://github.com/humanbydefinition/Asemode/releases) or [itch.io](https://humanbydefinition.itch.io/asemode).
2. In Aseprite, open **Edit > Preferences... > Extensions > Add Extension**.
3. Select the downloaded file and confirm that **Asemode** is enabled.
4. Check **Sprite > Asemode** in the menu bar.

> [!NOTE]
> When you import a custom font, tileset, or portable document, or when you export a file, Aseprite prompts for file permission. Grant access to that file; Asemode does not require full script trust.

## Create Your First Textmode Sprite

1. Open **Sprite > Asemode > New Textmode Sprite..**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/new-sprite.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/new-sprite.png">
  <img alt="New Textmode Sprite dialog showing Columns, Rows, Font, Font size, Background color, and live Cell and Canvas dimensions." src="../images/screenshots/dark/new-sprite.png" width="380">
</picture>

2. Configure your canvas:
   - **Columns & Rows:** Grid size in character cells (default `40 × 25`; valid range `1` to `1024` per side).
   - **Font:** Any bundled font or saved item from your Library (default `ATASCII`).
   - **Font size:** Pixel height for vector fonts (`8` to `128` px).
   - **Background:** Initial canvas background color (defaults to transparent; pick an opaque color if you want a solid backdrop).
   - **Cell & Canvas:** Live pixel dimensions calculated from your font and grid size. If the pixel size exceeds Aseprite's `65,535 × 65,535 px` limit, reduce the grid or font size.
3. Click **Create**.

Asemode opens a new RGB sprite, adds your first textmode layer (`Text 1`), and opens the **Asemode** panel so you can start drawing immediately.

## Add Textmode to an Existing Sprite

You can combine textmode and regular pixel art in the same RGB sprite:

1. Open any RGB sprite in Aseprite.
2. Choose **Sprite > Asemode > Add Textmode Layer..**.
3. Pick a font or tileset from the browser. If the sprite does not have a textmode grid yet, choose **Automatic** (matches the font or tileset) or **Custom** under **Cell dimensions**.
4. Click **Add layer..** and confirm the **Font Metrics Preview**.

All textmode layers in a sprite share the same cell grid, while each layer—and each animation cel—can use its own font or tileset.

## Open and Close the Panel

- Toggle the panel anytime from **Sprite > Asemode > Open/Close Asemode Panel**.
- When you open or switch to a sprite that contains Asemode layers, the panel opens automatically if it is not already open.

---

[User Guide Home](README.md) • [Next: Panel & Drawing →](01-panel-and-drawing.md)
