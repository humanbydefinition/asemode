# Asemode

<div align="center">

![Asemode banner](docs/images/readme-banner.png)

<table align="center">
  <tr>
    <td><a href="https://www.lua.org/"><img alt="Lua" src="https://img.shields.io/badge/Lua-2C2D72?logo=lua&logoColor=white" /></a></td>
    <td><a href="https://discord.gg/sjrw8QXNks"><img alt="Discord" src="https://img.shields.io/discord/1357070706181017691?color=5865F2&amp;label=Discord&amp;logo=discord&amp;logoColor=white" /></a> <a href="https://humanbydefinition.itch.io/asemode"><img alt="itch.io" src="https://img.shields.io/badge/itch.io-visit-FA5C5C?logo=itchdotio&logoColor=white" /></a></td>
    <td><a href="https://ko-fi.com/V7V8JG2FY"><img alt="Ko-fi" src="https://shields.io/badge/ko--fi-donate-ff5f5f?logo=ko-fi" /></a> <a href="https://github.com/sponsors/humanbydefinition"><img alt="GitHub Sponsors" src="https://img.shields.io/badge/sponsor-30363D?logo=GitHub-Sponsors&logoColor=%23EA4AAA" /></a></td>
  </tr>
</table>

</div>

Asemode brings textmode art and sprite-sheet tilesets to [Aseprite](https://www.aseprite.org/). Draw and
edit glyphs directly on the canvas with native tools.

## Features

- **Native drawing** - Paint glyphs and tiles with Aseprite's native drawing tools.
- **Fonts and glyphs** - Choose from 18 bundled retro fonts or import static TrueType (`.ttf`) and OpenType (`.otf`) fonts; search characters by Unicode name or block.
- **Tilesets** - Slice sprite sheets (`PNG`, `BMP`, `GIF`, `WebP`, `TGA`) with optional `.char` or Playscii character maps in monochrome color-remapped mode or native RGBA tile colors.
- **Layers and per-cel animation** - Combine textmode, pixel art, and animation in the same RGB sprite, with different fonts or tilesets per layer and per animation cel.
- **Colors and stamps** - Use Aseprite's foreground and background colors for ink and cells, swap colors, and flip or rotate primary and secondary stamps.
- **Editing and grids** - Replace selected glyphs or colors, copy and paste cells, rotate or flip the canvas, and adjust grid and cell dimensions safely.
- **Portable artwork** - Import `.textmode`, `.textmode.json`, and `.json` documents and export compact `.textmode` or formatted `.textmode.json` files for the `textmode.art` ecosystem.
- **Customizable controls** - Assign keyboard shortcuts, configure new-sprite defaults, and tailor Recently used and Most used glyph views.

### Connect with the `textmode.art` ecosystem

Open Textmode Documents (`.textmode`, `.textmode.json`, or `.json`) with **Sprite > Asemode > Import Textmode Document..**. Export compact `.textmode` files by default, or choose formatted `.textmode.json` in **Sprite > Asemode > Export..**:

- Import compact `.textmode` downloads and conversions from [create.textmode.art](https://create.textmode.art/) and [export.textmode.art](https://export.textmode.art/).
- Exchange artwork in both directions with [create.textmode.art](https://create.textmode.art/).
- Import JSON exports from [textmode.js](https://github.com/humanbydefinition/textmode.js) sketches using [textmode.export.js](https://github.com/humanbydefinition/textmode.export.js).
- Import JSON exports from the [Textmode Overlay browser extension](https://extension.textmode.art/).

Asemode imports `textmode.document` 4.0.0, 4.1.0, and 4.2.0, and exports 4.2.0. Historical Create project files are not converted directly; open them in Create and export them as a Textmode Document.

## Requirements

- A standard build of **Aseprite 1.3.18.6 or later** (Lua API 41+).
- An **RGB sprite** when adding Textmode layers to existing artwork. Convert
  indexed or grayscale sprites to RGB first. Asemode creates new sprites in
  RGB mode. Projects assigned to another tile-management extension are not
  supported.

## Install

1. Download the `.aseprite-extension` file from [GitHub Releases](https://github.com/humanbydefinition/Asemode/releases)
   or the [Asemode itch.io page](https://humanbydefinition.itch.io/asemode).
2. In Aseprite, open **Edit > Preferences... > Extensions > Add Extension**.
3. Select the downloaded file and enable Asemode.
4. Open **Sprite > Asemode > New Textmode Sprite..** to start drawing. To
   add a Textmode layer to an existing RGB sprite, choose **Add Textmode Layer..**.

Commands are also available in **View > Run Command** and the keyboard shortcut
settings. Aseprite may ask to read a font, tileset, or document, or to write an
export. Grant access to that file; the extension does not require full script
trust.

## Next steps

Read the [User Guide](docs/guide/README.md) to get started with drawing, fonts,
tilesets, layers, and exchanging artwork with the `textmode.art` ecosystem.

- [Getting Started](docs/guide/00-getting-started.md) covers installation and your first canvas.
- [Fonts & Tilesets](docs/guide/03-fonts-and-tilesets.md) explains bundled fonts, custom `.ttf`/`.otf` imports, and sprite-sheet tilesets.
- [Portable Documents & `textmode.art`](docs/guide/05-portable-documents.md) describes Textmode Document import and export.
- [Settings, Shortcuts & Quick Reference](docs/guide/06-settings-and-reference.md) lists preferences, commands, and troubleshooting answers.

## Contributing

Thank you for considering a contribution to Asemode! (✿◠‿◠)

Read the [Contributing Guide](CONTRIBUTING.md) to get started.

## License

Asemode is licensed under the [MIT License](LICENSE).

## Acknowledgements

Asemode includes fonts and data by other creators. See the
[third-party notices](THIRD_PARTY_NOTICES.md) for credits and source details.
