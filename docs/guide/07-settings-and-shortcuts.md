# Settings, Customization & Shortcuts

[← Previous: Native Operation Guards & Document Integrity](06-native-guards-and-safety.md) • [User Guide Home](README.md) • [Next: Quick Reference & Command Palette →](08-quick-reference.md)

---

Asemode is built to adapt to your creative pace. Through the **Settings** dialog and Aseprite's native keyboard shortcut configuration, you can establish global defaults for new projects and map hotkeys for instant stamp transformations.

---

## 1. The Asemode Settings Dialog

To open preferences, select **Sprite > Asemode > Settings..** (Command: `AsemodeSettings`).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/settings.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/settings.png">
  <img alt="Asemode Settings dialog showing configuration fields for new textmode sprite defaults, font selection, and keyboard shortcuts." src="../images/screenshots/dark/settings.png" width="520">
</picture>

### Configuration Options

| Setting Group | Option | Valid Range / Options | Default | Description |
| :--- | :--- | :--- | :--- | :--- |
| **New Textmode Sprite defaults** | **Columns** | `1` to `1024` | `40` | Default horizontal cell count for new sprites. |
| | **Rows** | `1` to `1024` | `25` | Default vertical cell count for new sprites. |
| | **Font** | Any registered font | `ATASCII` | Initial typeface assigned to new textmode layers. |
| | **Font size** | `8` to `128` px | `8` | Default font rendering size. |
| | **Background** | Valid `#rrggbbaa` hex | `#ffffff00` (Transparent) | Initial background fill color for canvas cells. |
| **Glyph views** | **Recently used: Orientation** | Checked / Unchecked | Unchecked | Separate rotated and flipped variants in **Recently used** and restore orientation on click. |
| | **Recently used: Colors** | Checked / Unchecked | Unchecked | Separate foreground/background color pairs in **Recently used** and restore colors on click. |
| | **Most used: Orientation** | Checked / Unchecked | Checked | Separate rotated and flipped variants in **Most used** views and restore orientation on click. |
| | **Most used: Colors** | Checked / Unchecked | Unchecked | Separate foreground/background color pairs in **Most used** views and restore colors on click. |
| | **Clear recent history** | Action button | — | Prompts for confirmation (with a **Don't ask again** option) and clears all persisted **Recently used** history without closing **Asemode Settings**. |

Click **Reset defaults** at the bottom of the dialog to restore all **New Textmode Sprite defaults**, **Glyph views** checkboxes, and the **Clear recent history** confirmation prompt to their factory defaults (your **Recently used** history is preserved).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/screenshots/dark/confirm-clear-recent.png">
  <source media="(prefers-color-scheme: light)" srcset="../images/screenshots/light/confirm-clear-recent.png">
  <img alt="Clear recent history confirmation dialog with Don't ask again checkbox." src="../images/screenshots/dark/confirm-clear-recent.png" width="400">
</picture>

> [!NOTE]
> Grid dimensions enforce an overall memory ceiling of **4,194,304 total cells** ($2048 \times 2048$). If input dimensions exceed this limit, values are automatically clamped to maintain smooth interactive performance.

---

## 2. Keyboard Shortcut Integration

Asemode registers every command and stamp transform with Aseprite's native command bus. You can bind custom keys to any action to build an ultra-fast textmode painting workflow.

### Opening the Shortcut Configuration
Choose **Sprite > Asemode > Keyboard Shortcuts...** (Command: `AsemodeKeyboardShortcuts`) or navigate to **Edit > Keyboard Shortcuts**. In the search filter, type `Asemode` to view all available commands.

### Recommended Shortcut Map

| Action | Command Identifier | Recommended Key | Notes |
| :--- | :--- | :--- | :--- |
| **Swap Ink and Cell Colors** | `AsemodeSwapColors` | `TODO` | Quickly invert foreground and background colors. |
| **Flip Stamp Horizontally** | `AsemodeFlipHorizontal` | `TODO` | Mirrors the active stamp along the vertical axis. |
| **Flip Stamp Vertically** | `AsemodeFlipVertical` | `TODO` | Flips the active stamp upside down. |
| **Rotate Stamp Clockwise** | `AsemodeRotateClockwise` | `TODO` | Rotates glyph 90° clockwise. |
| **Rotate Counterclockwise**| `AsemodeRotateCounterclockwise` | `TODO` | Rotates glyph 90° counter-clockwise. |
| **Reset Orientation** | `AsemodeResetOrientation` | `TODO` | Clears all rotation and flip states. |
| **Toggle Asemode Panel** | `AsemodePanel` | `TODO` | Quickly hide or reveal the dockable panel. |
| **Copy Cells** | `AsemodeCopyCells` | `TODO` | Captures cells with glyphs and colors. |
| **Paste Cells** | `AsemodePasteCells` | `TODO` | Pastes cells snapping to active grid. |
| **Replace Selection** | `AsemodeReplace` | `TODO` | Opens character and color replacement dialog. |

---

[← Previous: Native Operation Guards & Document Integrity](06-native-guards-and-safety.md) • [User Guide Home](README.md) • [Next: Quick Reference & Command Palette →](08-quick-reference.md)
