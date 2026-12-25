import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { gunzipSync } from 'node:zlib';
import { parseTextmodeDocumentJSON } from '@textmode/document';
import Ajv2020 from 'ajv/dist/2020.js';
import addFormats from 'ajv-formats';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const cases = [];
/**
 * Add a document and optional decoding limits to the comparison cases.
 * @param {string} name Case label.
 * @param {string} text Document JSON.
 * @param {object} [limits] Decoder resource limits.
 * @returns {number} Number of accumulated cases.
 */
const add = (name, text, limits = {}) => cases.push({ name, text, limits });
const fixtureRoot = resolve(root, 'tests/fixtures/portable');
for (const file of readdirSync(fixtureRoot).filter((name) => name.endsWith('.json'))) {
	add(file, readFileSync(resolve(fixtureRoot, file), 'utf8'));
}
const browserFixtures = resolve(root, 'tests/fixtures/browser');
for (const file of readdirSync(browserFixtures).filter((name) => name.endsWith('.json'))) {
	add(file, readFileSync(resolve(browserFixtures, file), 'utf8'));
}
const createDocument = JSON.parse(readFileSync(resolve(browserFixtures, 'create.textmode.json'), 'utf8'));
add('create.textmode compact', JSON.stringify(createDocument));
add('create.textmode.json formatted', JSON.stringify(createDocument, null, 2) + '\n');
const artwork = gunzipSync(
	readFileSync(resolve(root, 'tests/fixtures/artwork/textmode-tycoon.textmode.json.gz'))
).toString('utf8');
add('textmode-tycoon.textmode.json', artwork);
add(
	'textmode-export-animation.json',
	gunzipSync(readFileSync(resolve(root, 'tests/fixtures/artwork/textmode-export-animation.json.gz'))).toString('utf8')
);
const base = JSON.parse(cases.find((item) => item.name === 'v4-single-layer.json').text);
/**
 * Add a modified copy of the base document to the comparison cases.
 * @param {string} name Case label.
 * @param {Function} change Function that mutates the copied document.
 * @param {object} [limits] Decoder resource limits.
 * @returns {void}
 */
const mutation = (name, change, limits) => {
	const value = structuredClone(base);
	change(value);
	add(name, JSON.stringify(value), limits);
};
/**
 * Select the first cell in the base fixture.
 * @param {object} d Portable document fixture.
 * @returns {object} First cell.
 */
const cell = (d) => d.frames[0].layers[0].cells.rows[0][0];
for (const key of ['target', 'layer', 'grid', 'canvas'])
	mutation(`reserved ${key}`, (d) => {
		d[key] = null;
	});
for (const key of ['id', 'visible', 'opacity', 'blendMode', 'offsetX', 'offsetY', 'rotationZ', 'grid', 'cells']) {
	mutation(`missing layer ${key}`, (d) => {
		delete d.frames[0].layers[0][key];
	});
}
for (const version of ['3.1.0', '4.0.0', '4.0.1', '4.1.0', '4.2.0', '5.0.0', '3', '', null])
	mutation(`version ${version}`, (d) => {
		d.formatVersion = version;
	});
mutation('legacy Create project root', (d) => {
	d.format = 'create.textmode.art.project';
	d.version = 1;
});
for (const font of [
	null,
	{},
	{ id: 'bad' },
	{ id: 'sfnt-v1-sha256:' + 'a'.repeat(64) },
	{ id: 'sfnt-v1-sha256:' + 'a'.repeat(64), name: 'UrsaFont' },
	{ id: 'sfnt-v1-sha256:' + 'a'.repeat(64), name: null },
]) {
	mutation('4.0 font ' + JSON.stringify(font), (d) => {
		d.formatVersion = '4.0.0';
		d.frames[0].layers[0].font = font;
	});
}
for (const tileset of [
	null,
	{},
	{ id: 'bad' },
	{ id: 'sfnt-v1-sha256:' + 'a'.repeat(64) },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64) },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64), name: 'UrsaFont' },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64), name: 'UrsaFont', colorMode: 'native' },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64), name: 'UrsaFont', colorMode: 'remap' },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64), colorMode: 'tint' },
	{ id: 'tileset-v1-sha256:' + 'c'.repeat(64), name: null },
]) {
	mutation('4.1 tileset ' + JSON.stringify(tileset), (d) => {
		d.formatVersion = '4.1.0';
		d.frames[0].layers[0].tileset = tileset;
	});
}
mutation('4.1 font and tileset together', (d) => {
	d.formatVersion = '4.1.0';
	d.frames[0].layers[0].font = { id: 'sfnt-v1-sha256:' + 'a'.repeat(64) };
	d.frames[0].layers[0].tileset = { id: 'tileset-v1-sha256:' + 'c'.repeat(64) };
});
for (const version of ['4.0.0', '4.0.1', '4.2.0', '5.0.0']) {
	mutation('tileset on ' + version, (d) => {
		d.formatVersion = version;
		d.frames[0].layers[0].font = { id: 'sfnt-v1-sha256:' + 'a'.repeat(64) };
		d.frames[0].layers[0].tileset = { id: 'tileset-v1-sha256:' + 'b'.repeat(64), colorMode: 'native' };
	});
}
for (const version of ['4.0.0', '4.1.0']) {
	mutation(`ignored layer name in ${version}`, (d) => {
		d.formatVersion = version;
		d.frames[0].layers[0].name = 'Older extension field';
	});
}
for (const name of ['', null, 3, '\ud800', 'A'.repeat(4097), 'A'.repeat(4095) + '😀']) {
	mutation(`invalid v4.2 layer name ${JSON.stringify(name)}`, (d) => {
		d.formatVersion = '4.2.0';
		d.frames[0].layers[0].name = name;
	});
}
mutation('v4.2 layer name at UTF-16 limit', (d) => {
	d.formatVersion = '4.2.0';
	d.frames[0].layers[0].name = 'A'.repeat(4094) + '😀';
});
for (const value of ['', null, 'A\u0301', '\ud800', '\udc00', '\ud800A', '\u0000', '😀', 'A'.repeat(65)]) {
	mutation(`character ${JSON.stringify(value)}`, (d) => {
		cell(d).character = value;
	});
}
for (const color of ['#123456', '#12345678', '#00000000', '#gggggg', '#fff', null, {}, { r: 1, g: 2, b: 3, a: 256 }]) {
	mutation(`color ${JSON.stringify(color)}`, (d) => {
		cell(d).foreground = color;
	});
}
for (const rotation of [-90, 360, -360, 90.35, 1e100])
	mutation(`rotation ${rotation}`, (d) => {
		cell(d).transform.rotation = rotation;
	});
for (const date of [
	'2024-02-29T23:59:59.01+01:30',
	'2025-02-29T00:00:00Z',
	'2026-01-01t00:00:00Z',
	'2026-01-01T00:00:60Z',
	'2026-01-01T00:00:00. Z',
	'0000-02-29T00:00:00-23:59',
]) {
	mutation(`timestamp ${date}`, (d) => {
		d.metadata = { createdAt: date, generator: { name: 'test', version: '1' } };
	});
}
mutation('NUL and supplementary IDs', (d) => {
	d.frames[0].layers[0].id = 'a\u0000b😀';
});
mutation('unpaired surrogate ID', (d) => {
	d.frames[0].layers[0].id = '\ud800';
});
mutation('UTF-16 ID limit', (d) => {
	d.frames[0].layers[0].id = '😀'.repeat(513);
});
mutation('unknown fields omitted', (d) => {
	d.extra = { x: null };
	cell(d).extra = [];
});
mutation('row coordinate mismatch', (d) => {
	cell(d).x = 99;
});
mutation('empty layers', (d) => {
	d.frames[0].layers = [];
});
mutation('object instead of rows', (d) => {
	d.frames[0].layers[0].cells.rows = {};
});
mutation('layer budget', () => {}, { maxCells: 1 });
mutation('unsafe extent', (d) => {
	d.frames[0].layers[0].grid.cellWidth = Number.MAX_SAFE_INTEGER;
});
mutation('unsupported encoding', (d) => {
	d.frames[0].layers[0].cells.encoding = 'future';
});
const v4 = {
	format: 'textmode.document',
	formatVersion: '4.0.0',
	frames: [
		{ durationMs: 1000 / 60, layers: structuredClone(base.frames[0].layers) },
		{ durationMs: 250, layers: [] },
	],
};
add('v4 frame count', JSON.stringify(v4), { maxFrames: 1 });
add('v4 cumulative layer count', JSON.stringify({ ...v4, frames: [v4.frames[0], v4.frames[0]] }), {
	maxTotalLayers: 1,
});
add('v4 cumulative cells', JSON.stringify({ ...v4, frames: [v4.frames[0], v4.frames[0]] }), { maxCells: 1 });
add('v4 variable frames', JSON.stringify(v4));
add(
	'v4 safe duration and tiny overflow',
	JSON.stringify({
		format: v4.format,
		formatVersion: v4.formatVersion,
		frames: [
			{ durationMs: Number.MAX_SAFE_INTEGER, layers: [] },
			{ durationMs: Number.MIN_VALUE, layers: [] },
		],
	})
);
for (const [name, change] of [
	[
		'empty frames',
		(d) => {
			d.frames = [];
		},
	],
	[
		'zero duration',
		(d) => {
			d.frames[1].durationMs = 0;
		},
	],
	[
		'missing duration',
		(d) => {
			delete d.frames[1].durationMs;
		},
	],
	[
		'duplicate id',
		(d) => {
			d.frames[0].layers.push(structuredClone(d.frames[0].layers[0]));
		},
	],
	[
		'root layers',
		(d) => {
			d.frames[0].layers = null;
		},
	],
]) {
	const value = structuredClone(v4);
	change(value);
	add(`v4 ${name}`, JSON.stringify(value));
}
for (const text of ['null', '[]', '{}', '01', '[1,]', '{"a":}', '1.', '1e', '', 'true false', '"\\q"'])
	add(`syntax ${text}`, text);
add('duplicate last key', JSON.stringify(base).replace('"textmode.document"', '"other","format":"textmode.document"'));
const sfntId = 'sfnt-v1-sha256:' + 'a'.repeat(64);
const tilesetId = 'tileset-v1-sha256:' + 'b'.repeat(64);
const encodeDocument = {
	format: 'textmode.document',
	formatVersion: '4.2.0',
	metadata: {
		createdAt: '2026-12-24T12:34:56Z',
		generator: { name: 'Asemode', version: '1.3.0' },
	},
	frames: [
		{
			durationMs: 100,
			layers: [
				{
					id: 'font-layer',
					name: 'Text 1',
					visible: true,
					opacity: 1,
					blendMode: 'normal',
					offsetX: 0,
					offsetY: 0,
					rotationZ: 0,
					font: { id: sfntId, name: 'Test Font' },
					grid: { cols: 2, rows: 1, cellWidth: 8, cellHeight: 8 },
					cells: {
						encoding: 'object-rows-v1',
						rows: [
							[
								{
									x: 0,
									y: 0,
									character: 'A',
									foreground: '#ff000080',
									background: '#11223344',
									transform: { invert: false, flipX: false, flipY: false, rotation: 0 },
								},
								{
									x: 1,
									y: 0,
									character: '😀',
									foreground: '#01020380',
									background: '#00000000',
									transform: { invert: false, flipX: true, flipY: false, rotation: 90 },
								},
							],
						],
					},
				},
				{
					id: 'tileset-layer',
					name: 'Background',
					visible: false,
					opacity: 0.5,
					blendMode: 'multiply',
					offsetX: 2,
					offsetY: -1,
					rotationZ: 0,
					tileset: { id: tilesetId, name: 'Test Tileset', colorMode: 'native' },
					grid: { cols: 1, rows: 1, cellWidth: 8, cellHeight: 8 },
					cells: {
						encoding: 'object-rows-v1',
						rows: [
							[
								{
									x: 0,
									y: 0,
									character: ' ',
									foreground: '#00ff00ff',
									background: '#00000000',
									transform: { invert: false, flipX: false, flipY: false, rotation: 0 },
								},
							],
						],
					},
				},
			],
		},
		{ durationMs: 250, layers: [] },
	],
};
const driverInput = {
	decode: cases,
	encode: [{ name: 'asemode-4.2-roundtrip', document: encodeDocument }],
};
const child = spawnSync(process.env.LUA_BIN || 'lua', ['tests/pure/portable/parity_driver.lua'], {
	cwd: root,
	input: JSON.stringify(driverInput),
	encoding: 'utf8',
	maxBuffer: 32 * 1024 * 1024,
});
if (child.error || child.status !== 0) throw child.error || new Error(child.stderr || `Lua exited ${child.status}`);
const driverOutput = JSON.parse(child.stdout);
const actual = driverOutput.decode;
for (let index = 0; index < cases.length; index++) {
	const item = cases[index];
	let parsed;
	try {
		parsed = JSON.parse(item.text);
	} catch {}
	if (
		parsed?.format === 'textmode.layer' ||
		(typeof parsed?.formatVersion === 'string' && /^([0-3])\.\d+\.\d+$/.test(parsed.formatVersion))
	) {
		assert.equal(actual[index].ok, false, item.name);
		assert.equal(
			actual[index].error.code,
			parsed.format === 'textmode.layer' ? 'UNSUPPORTED_FORMAT' : 'UNSUPPORTED_VERSION',
			item.name
		);
		continue;
	}
	const expected = parseTextmodeDocumentJSON(item.text, { limits: item.limits });
	assert.equal(actual[index].ok, expected.ok, item.name);
	if (expected.ok) {
		assert.deepEqual(actual[index].document, expected.document, item.name);
		assert.deepEqual(
			actual[index].warnings.map((v) => v.code),
			expected.warnings.map((v) => v.code),
			item.name
		);
	} else {
		assert.equal(actual[index].error.code, expected.error.code, item.name);
		assert.equal(actual[index].error.path, expected.error.path, item.name);
	}
}
const require = createRequire(import.meta.url);
const schema40 = JSON.parse(readFileSync(require.resolve('@textmode/document/schema/4.0'), 'utf8'));
const schema41 = JSON.parse(readFileSync(require.resolve('@textmode/document/schema/4.1'), 'utf8'));
const schema42 = JSON.parse(readFileSync(require.resolve('@textmode/document/schema/4.2'), 'utf8'));
const ajv = new Ajv2020({ validateFormats: true });
addFormats(ajv);
const validate40 = ajv.compile(schema40);
const validate41 = ajv.compile(schema41);
const validate42 = ajv.compile(schema42);
assert(validate40(JSON.parse(artwork)), JSON.stringify(validate40.errors));
const decodedArtwork = parseTextmodeDocumentJSON(artwork);
assert(decodedArtwork.ok && validate42(decodedArtwork.document), JSON.stringify(validate42.errors));
for (const file of readdirSync(browserFixtures).filter((name) => name.endsWith('.json'))) {
	const text = readFileSync(resolve(browserFixtures, file), 'utf8');
	const fixture = JSON.parse(text);
	assert(validate40(fixture), JSON.stringify(validate40.errors));
	const decoded = parseTextmodeDocumentJSON(text);
	assert(decoded.ok && validate42(decoded.document), JSON.stringify(validate42.errors));
}
for (const item of cases) {
	if (!item.name.startsWith('4.1 ')) continue;
	const parsed = JSON.parse(item.text);
	const expected = parseTextmodeDocumentJSON(item.text, { limits: item.limits });
	assert.equal(validate41(parsed), expected.ok, `schema 4.1 mismatch for ${item.name}`);
}
for (const item of cases) {
	if (!item.name.includes('v4.2 layer name')) continue;
	const expected = parseTextmodeDocumentJSON(item.text, { limits: item.limits });
	assert.equal(expected.ok, item.name.includes('at UTF-16 limit'), item.name);
}
const codePointBoundary = cases.find((item) => item.name.includes('A'.repeat(4095) + '😀'));
const codePointBoundaryValue = JSON.parse(codePointBoundary.text);
assert.equal(validate42(codePointBoundaryValue), true, 'schema length uses Unicode code points');
assert.equal(parseTextmodeDocumentJSON(codePointBoundary.text).ok, false, 'decoder length uses UTF-16 code units');
const codeUnitBoundary = cases.find((item) => item.name === 'v4.2 layer name at UTF-16 limit');
assert.equal(validate42(JSON.parse(codeUnitBoundary.text)), true);
for (const item of cases) {
	const expected = parseTextmodeDocumentJSON(item.text, { limits: item.limits });
	if (expected.ok) assert(validate42(expected.document), `canonical schema 4.2 mismatch for ${item.name}`);
}
const encoded = driverOutput.encode[0];
assert.equal(encoded.name, 'asemode-4.2-roundtrip');
assert(encoded.compact.ok, JSON.stringify(encoded.compact));
assert(encoded.formatted.ok, JSON.stringify(encoded.formatted));
const compactText = encoded.compact.text;
const formattedText = encoded.formatted.text;
assert(!compactText.includes('\n') && !compactText.includes('\r'), 'compact output must have no whitespace');
assert.equal(compactText, JSON.stringify(JSON.parse(compactText)), 'compact output layout differs');
assert(formattedText.endsWith('\n'), 'formatted output must end with a newline');
assert(formattedText.includes('\n  "format": "textmode.document"'), 'formatted output must use two-space indentation');
assert.equal(
	formattedText,
	JSON.stringify(JSON.parse(formattedText), null, 2) + '\n',
	'formatted output layout differs'
);
assert(compactText.length < formattedText.length, 'compact output must be smaller than formatted output');
const compactParsed = JSON.parse(compactText);
const formattedParsed = JSON.parse(formattedText);
assert(validate42(compactParsed), JSON.stringify(validate42.errors));
assert(validate42(formattedParsed), JSON.stringify(validate42.errors));
assert.equal(compactParsed.formatVersion, '4.2.0');
assert.equal(compactParsed.frames[0].layers[0].name, 'Text 1');
assert.equal(compactParsed.frames[0].layers[1].name, 'Background');
assert.equal(compactParsed.frames[0].layers[0].font.id, sfntId);
assert.equal(compactParsed.frames[0].layers[1].tileset.id, tilesetId);
assert.equal(compactParsed.frames[0].layers[1].tileset.colorMode, 'native');
assert.equal(compactParsed.frames[0].layers[0].cells.rows[0][1].character, '😀');
assert.equal(compactParsed.frames[0].layers[0].cells.rows[0][0].foreground, '#ff000080');
assert.deepEqual(compactParsed.frames[1], { durationMs: 250, layers: [] });
assert.deepEqual(compactParsed.metadata, encodeDocument.metadata);
const decodedCompact = parseTextmodeDocumentJSON(compactText);
const decodedFormatted = parseTextmodeDocumentJSON(formattedText);
assert(decodedCompact.ok && decodedFormatted.ok);
assert.deepEqual(decodedCompact.document, decodedFormatted.document);
assert.deepEqual(decodedCompact.document, parseTextmodeDocumentJSON(JSON.stringify(encodeDocument)).document);
assert(encoded.compactDecoded.ok && encoded.formattedDecoded.ok);
assert.deepEqual(encoded.compactDecoded.document, decodedCompact.document);
assert.deepEqual(encoded.formattedDecoded.document, decodedFormatted.document);
const budgets = encoded.budgets;
assert.equal(budgets.limit, Buffer.byteLength(compactText, 'utf8'));
assert(budgets.compact.ok && budgets.compact.text === compactText);
assert.equal(budgets.formatted.ok, false);
assert.equal(budgets.formatted.error.code, 'LIMIT_EXCEEDED');
assert.match(budgets.formatted.error.message, /Serialized JSON exceeds the byte budget/);
assert.equal(budgets.both.ok, false);
assert.equal(budgets.both.error.code, 'LIMIT_EXCEEDED');
console.log(
	`Verified ${cases.length} cross-language decode cases, both encode layouts, byte-budget checks, and browser fixtures against schemas 4.0, 4.1, and 4.2.`
);
