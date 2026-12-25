import { MAX_TILESET_TILE_COUNT } from '@textmode/document/tileset';

const imageNamePattern = /\.(?:png|bmp|gif|webp|tga|jpe?g)$/i;
const dimensionsPattern = /^[ \t\f\v]*([+-]?\d+)[ \t\f\v]*,[ \t\f\v]*([+-]?\d+)[ \t\f\v]*$/;
const segmenter = new Intl.Segmenter('und', { granularity: 'grapheme' });

/**
 * Validate a line of scalar keys and remove presentation selectors from complete mapping rows.
 * @param {string} text Original mapping line.
 * @param {number} line Source line number.
 * @returns {{keys: string[], selectors: number}} Addressable characters and removed selectors.
 */
function parseRow(text, line) {
	const keys = [];
	let selectors = 0;
	let previous;
	for (const key of text) {
		if (key === '\uFE0E' || key === '\uFE0F') {
			if (!previous || segmenter.segment(previous + key).containing(0).segment === previous) {
				throw new Error(`Playscii .char line ${line} has a presentation selector without a base character`);
			}
			selectors++;
			previous = undefined;
		} else {
			keys.push(key);
			previous = key;
		}
	}
	for (const { segment } of segmenter.segment(keys.join(''))) {
		if (Array.from(segment).length > 1) {
			throw new Error(`Playscii .char line ${line} contains a multi-codepoint grapheme cluster`);
		}
	}
	return { keys, selectors };
}

/**
 * Assign a unique key to each tile using the same private-use ranges as the Lua importer.
 * @param {string[]} authored Authored keys in row-major order.
 * @param {number} count Total tile count.
 * @returns {string[]} Unique tile keys.
 */
function assignKeys(authored, count) {
	const characters = new Array(count);
	const used = new Set();
	for (const [index, key] of authored.entries()) {
		if (used.has(key)) continue;
		characters[index] = key;
		used.add(key);
	}
	let fallback = 0x100000;
	for (let index = 0; index < count; index++) {
		if (characters[index] !== undefined) continue;
		let key = String.fromCodePoint(0xf0000 + index);
		if (used.has(key)) {
			while (used.has(String.fromCodePoint(fallback))) fallback++;
			key = String.fromCodePoint(fallback);
		}
		characters[index] = key;
		used.add(key);
	}
	return characters;
}

/**
 * Parse the Playscii dialect, returning null when the input is a plain-grid map.
 * @param {string} text UTF-8 map decoded without replacement.
 * @returns {{columns: number, rows: number, count: number, characters: string[]}|null} Playscii grid and keys.
 */
export function parsePlaysciiMap(text) {
	const lines = text.replace(/^\uFEFF/, '').split(/\r\n|\n|\r/);
	if (lines.at(-1) === '') lines.pop();
	const first = lines.findIndex((line) => !line.startsWith('//'));
	if (first < 0) return null;
	let second = first + 1;
	while (lines[second]?.startsWith('//')) second++;
	const filename = lines[first].replace(/^[ \t\f\v]+|[ \t\f\v]+$/g, '');
	const imageName = imageNamePattern.test(filename);
	const dimensions = lines[second] ?? '';
	const match = dimensions.match(dimensionsPattern);
	if (
		!((!filename || imageName) && match) &&
		!(imageName && (first > 0 || /^[ \t\f\v]*[+-]?\d+[ \t\f\v]*,/.test(dimensions)))
	)
		return null;
	if (!match)
		throw new Error('Playscii .char header must declare columns and rows as two integers separated by a comma');
	const columns = Number(match[1]);
	const rows = Number(match[2]);
	const count = columns * rows;
	if (!Number.isSafeInteger(count) || columns < 1 || rows < 1 || count > MAX_TILESET_TILE_COUNT) {
		throw new Error(`Invalid Playscii grid. Tile count must be between 1 and ${MAX_TILESET_TILE_COUNT}`);
	}

	const authored = [];
	let mappedRows = 0;
	let selectors = 0;
	let aligned = true;
	for (let index = second + 1; index < lines.length; index++) {
		const line = lines[index];
		if (line === '' || line.startsWith('//')) continue;
		const row = parseRow(line, index + 1);
		mappedRows++;
		selectors += row.selectors;
		aligned &&= row.keys.length === columns;
		if (authored.length + row.keys.length > count) {
			throw new Error(`Playscii .char line ${index + 1} exceeds the declared tile count`);
		}
		authored.push(...row.keys);
	}
	if (selectors && (!aligned || mappedRows !== rows)) {
		throw new Error('Playscii .char presentation selectors require one complete mapping row per image row');
	}
	return { columns, rows, count, characters: assignKeys(authored, count) };
}
