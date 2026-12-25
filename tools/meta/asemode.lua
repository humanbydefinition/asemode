---@meta
-- Describes values at module interfaces. These annotations are never loaded at runtime.
---@class AsemodeFontSource
---@field kind 'bundled'|'user'|'file'
---@field assetKind? 'sfnt'|'tileset'
---@field id? string
---@field path? string
---@field charPath? string
---@field sha256? string
---@field tilesetId? string

---@class AsemodeFontProfile
---@field kind 'truetype'|'bitmap'|'tileset'
---@field outlineKind? 'glyf'|'cff'
---@field colorMode? 'remap'|'native'
---@field maskMode? 'textmode'|'luminance'|'alpha'
---@field name string
---@field source? AsemodeFontSource
---@field cellWidth integer
---@field cellHeight integer
---@field naturalWidth? integer
---@field naturalHeight? integer
---@field tileWidth? integer
---@field tileHeight? integer
---@field columns? integer
---@field rows? integer
---@field count? integer
---@field clippedGlyphs integer
---@field portableFont? table
---@field portableTileset? table

---@class AsemodeCelMetadata
---@field fontProfileId? string Cel profile override; absent means the layer default.
---@field portableHidden? boolean Portable visibility hint.
---@field portableOpacity? number Portable opacity hint.

---@class AsemodeDocumentMetadata
---@field schemaVersion 1|2 Stored document schema version.
---@field cellWidth integer Shared grid cell width in pixels.
---@field cellHeight integer Shared grid cell height in pixels.
---@field originX integer Shared grid origin on the canvas.
---@field originY integer Shared grid origin on the canvas.
---@field background? string Background mode or RGBA color.

---@class AsemodeLayerMetadata
---@field schemaVersion 1|2 Layer schema version.
---@field fontProfileId string Default font profile identifier.
---@field portableLayerIdJson? string Portable layer identity.
---@field stampStateJson? string Versioned per-profile stamp state.

---@class AsemodeFontJob
---@field profile AsemodeFontProfile
---@field glyphs table[]
---@field masks Image[]
---@field position integer
---@field resolveCharacters? fun(keys: string[]): table[]
---@field step fun(self: AsemodeFontJob, batch?: integer): boolean
---@field finish fun(self: AsemodeFontJob): AsemodeFontJob

---@class AsemodeCell
---@field glyphKey string
---@field foregroundRGBA string
---@field backgroundRGBA string
---@field flags integer

---@class AsemodeStampSnapshot
---@field sprite any Captured native target; verify before applying.
---@field layer any
---@field frame integer Captured active frame number.
---@field profileId string

---@class AsemodeImportTarget
---@field mode 'new'|'add'
---@field sprite? Sprite Captured destination, invalidated by native changes.
---@field anchor? Layer Insertion anchor.
---@field frame? Frame Captured active frame.
---@field geometry? table Captured grid geometry.

---@class AsemodeImportPlan
---@field target AsemodeImportTarget
---@field layers table[] Staged data; owned by the import operation until commit or cancellation.
---@field layerVariants table[] Native layer groups in first-appearance order.
---@field layerVariantsSplit boolean Whether a source layer needs more than one native layer.
---@field missingCharacters { cells: integer, frames: integer, layers: { frame: integer, layer: integer, cells: integer }[] }
---@field committed? boolean

---@class AsemodeValidationIssue
---@field message string
---@field layer? string
---@field col? integer
---@field row? integer

---@class AsemodeTask
---@field done boolean
---@field canceled boolean
---@field running? boolean
---@field progress string
---@field fraction number
---@field result? any
---@field step fun(self: AsemodeTask, milliseconds?: number): boolean
---@field cancel fun(self: AsemodeTask)
---@field finish fun(self: AsemodeTask): any
