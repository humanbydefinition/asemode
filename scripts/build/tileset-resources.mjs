import { createHash } from 'node:crypto';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { basename, isAbsolute, relative, resolve, sep } from 'node:path';
import { inflateSync } from 'node:zlib';
import { autoAssignTilesetCharacters, identifyTileset, parseTilesetCharMap } from '@textmode/document/tileset';
import { parsePlaysciiMap } from './playscii-map.mjs';

/**
 * Decode a non-interlaced 8-bit PNG buffer into tight unpremultiplied RGBA8 pixels.
 * Supports grayscale (0), RGB (2), indexed (3), grayscale+alpha (4), and RGBA (6).
 * @param {Uint8Array} bytes Raw PNG file bytes.
 * @returns {{ width: number, height: number, pixels: Uint8Array }} Decoded dimensions and RGBA8 pixels.
 * @throws {Error} If the PNG is invalid or uses unsupported depth/interlacing.
 */
export function decodePngRgba(bytes) {
	const sig = [137, 80, 78, 71, 13, 10, 26, 10];
	if (bytes.length < 33 || sig.some((b, i) => bytes[i] !== b)) {
		throw new Error('Invalid PNG signature');
	}
	const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	let pos = 8;
	let width = 0;
	let height = 0;
	let bitDepth = 0;
	let colorType = 0;
	let interlace = 0;
	let palette = null;
	let trns = null;
	const idatChunks = [];
	while (pos + 12 <= bytes.length) {
		const length = view.getUint32(pos);
		const type = String.fromCharCode(bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7]);
		const dataStart = pos + 8;
		const dataEnd = dataStart + length;
		if (dataEnd + 4 > bytes.length) throw new Error('Truncated PNG chunk');
		const chunk = bytes.subarray(dataStart, dataEnd);
		if (type === 'IHDR') {
			width = view.getUint32(dataStart);
			height = view.getUint32(dataStart + 4);
			bitDepth = bytes[dataStart + 8];
			colorType = bytes[dataStart + 9];
			interlace = bytes[dataStart + 12];
		} else if (type === 'PLTE') {
			palette = chunk;
		} else if (type === 'tRNS') {
			trns = chunk;
		} else if (type === 'IDAT') {
			idatChunks.push(chunk);
		} else if (type === 'IEND') {
			break;
		}
		pos = dataEnd + 4;
	}
	if (width <= 0 || height <= 0 || bitDepth !== 8 || interlace !== 0) {
		throw new Error(`Unsupported PNG format (${width}x${height}, depth=${bitDepth}, interlace=${interlace})`);
	}
	const bppMap = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 };
	const bpp = bppMap[colorType];
	if (!bpp) throw new Error(`Unsupported PNG color type: ${colorType}`);
	const totalIdat = idatChunks.reduce((sum, c) => sum + c.length, 0);
	const compressed = new Uint8Array(totalIdat);
	let offset = 0;
	for (const c of idatChunks) {
		compressed.set(c, offset);
		offset += c.length;
	}
	const raw = inflateSync(compressed);
	const stride = width * bpp;
	if (raw.length < height * (stride + 1)) throw new Error('Truncated PNG image data');
	const pixels = new Uint8Array(width * height * 4);
	let prev = new Uint8Array(stride);
	let src = 0;
	for (let y = 0; y < height; y++) {
		const filter = raw[src++];
		const row = new Uint8Array(stride);
		for (let i = 0; i < stride; i++) {
			const x = raw[src++];
			const a = i >= bpp ? row[i - bpp] : 0;
			const b = prev[i];
			const c = i >= bpp ? prev[i - bpp] : 0;
			if (filter === 0) row[i] = x;
			else if (filter === 1) row[i] = (x + a) & 0xff;
			else if (filter === 2) row[i] = (x + b) & 0xff;
			else if (filter === 3) row[i] = (x + ((a + b) >> 1)) & 0xff;
			else if (filter === 4) {
				const p = a + b - c;
				const pa = Math.abs(p - a);
				const pb = Math.abs(p - b);
				const pc = Math.abs(p - c);
				const pr = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
				row[i] = (x + pr) & 0xff;
			} else throw new Error(`Unsupported PNG filter: ${filter}`);
		}
		prev = row;
		for (let px = 0; px < width; px++) {
			const dst = (y * width + px) * 4;
			if (colorType === 6) {
				const s = px * 4;
				pixels[dst] = row[s];
				pixels[dst + 1] = row[s + 1];
				pixels[dst + 2] = row[s + 2];
				pixels[dst + 3] = row[s + 3];
			} else if (colorType === 2) {
				const s = px * 3;
				pixels[dst] = row[s];
				pixels[dst + 1] = row[s + 1];
				pixels[dst + 2] = row[s + 2];
				pixels[dst + 3] = 255;
			} else if (colorType === 0) {
				const v = row[px];
				pixels[dst] = v;
				pixels[dst + 1] = v;
				pixels[dst + 2] = v;
				pixels[dst + 3] = 255;
			} else if (colorType === 4) {
				const s = px * 2;
				const v = row[s];
				pixels[dst] = v;
				pixels[dst + 1] = v;
				pixels[dst + 2] = v;
				pixels[dst + 3] = row[s + 1];
			} else if (colorType === 3) {
				if (!palette) throw new Error('Indexed PNG missing PLTE chunk');
				const idx = row[px];
				pixels[dst] = palette[idx * 3] ?? 0;
				pixels[dst + 1] = palette[idx * 3 + 1] ?? 0;
				pixels[dst + 2] = palette[idx * 3 + 2] ?? 0;
				pixels[dst + 3] = trns && idx < trns.length ? trns[idx] : 255;
			}
			if (pixels[dst + 3] === 0) {
				pixels[dst] = 0;
				pixels[dst + 1] = 0;
				pixels[dst + 2] = 0;
			}
		}
	}
	return { width, height, pixels };
}

/**
 * Encode tightly packed RGBA8 pixels into lossless `rle-rgba-v1` packet bytes.
 * @param {Uint8Array} rgba Packed RGBA8 pixel buffer (length multiple of 4).
 * @returns {Uint8Array} Compact RLE-encoded byte stream.
 */
export function encodeRleRgba(rgba) {
	const count = rgba.length / 4;
	const out = [];
	let i = 0;
	while (i < count) {
		const base = i * 4;
		let run = 1;
		while (
			i + run < count &&
			run < 128 &&
			rgba[(i + run) * 4] === rgba[base] &&
			rgba[(i + run) * 4 + 1] === rgba[base + 1] &&
			rgba[(i + run) * 4 + 2] === rgba[base + 2] &&
			rgba[(i + run) * 4 + 3] === rgba[base + 3]
		) {
			run++;
		}
		if (run >= 2) {
			out.push(128 + (run - 1), rgba[base], rgba[base + 1], rgba[base + 2], rgba[base + 3]);
			i += run;
		} else {
			const start = i;
			let lit = 1;
			i++;
			while (i < count && lit < 128) {
				const cur = i * 4;
				const next = (i + 1) * 4;
				if (
					i + 1 < count &&
					rgba[cur] === rgba[next] &&
					rgba[cur + 1] === rgba[next + 1] &&
					rgba[cur + 2] === rgba[next + 2] &&
					rgba[cur + 3] === rgba[next + 3]
				) {
					break;
				}
				lit++;
				i++;
			}
			out.push(lit - 1);
			for (let k = start; k < start + lit; k++) {
				const p = k * 4;
				out.push(rgba[p], rgba[p + 1], rgba[p + 2], rgba[p + 3]);
			}
		}
	}
	return Uint8Array.from(out);
}

/**
 * Read optional bundled tileset registry from a project root.
 * @param {string} root Project root directory.
 * @returns {Array<object>} Registered tileset entries, or an empty array when absent.
 */
export function loadTilesetRegistry(root) {
	const path = resolve(root, 'assets/tilesets/registry.json');
	if (!existsSync(path)) return [];
	const registry = JSON.parse(readFileSync(path, 'utf8'));
	if (!Array.isArray(registry)) throw new Error('Tileset registry must be an array');
	return registry;
}

/**
 * Decode, slice, and identify a tileset entry against a directory of PNG/.char files.
 * @param {string} root Project root directory.
 * @param {object} entry Entry describing the tileset image, layout, and metadata.
 * @param {Record<string, string>|null} [golden=null] Optional golden identity map keyed by entry id.
 * @param {string} [assetDir='assets/tilesets'] Relative directory containing image and optional `.char` files.
 * @returns {object} Decoded tileset metrics, characters, RLE pixels, and verified identity.
 */
export function loadAndVerifyTileset(root, entry, golden = null, assetDir = 'assets/tilesets') {
	const assets = resolve(root, assetDir);
	for (const field of ['id', 'name', 'image', 'author', 'authorUrl', 'sourceUrl']) {
		if (typeof entry[field] !== 'string' || !entry[field].trim()) {
			throw new Error(`Missing tileset field: ${field}`);
		}
	}
	if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(entry.id)) throw new Error(`Invalid tileset ID: ${entry.id}`);
	if (basename(entry.image) !== entry.image || !/^[^/\\]+\.png$/i.test(entry.image)) {
		throw new Error(`Invalid tileset image filename: ${entry.image}`);
	}
	for (const key of ['authorUrl', 'sourceUrl']) {
		if (new URL(entry[key]).protocol !== 'https:') throw new Error(`Use HTTPS for ${key}`);
	}
	const imagePath = resolve(assets, entry.image);
	if (!existsSync(imagePath)) throw new Error(`Missing tileset image: ${entry.image}`);
	const fromAssets = relative(realpathSync(assets), realpathSync(imagePath));
	if (fromAssets === '..' || fromAssets.startsWith('..' + sep) || isAbsolute(fromAssets)) {
		throw new Error(`Tileset image escapes asset directory: ${entry.image}`);
	}
	const imageBytes = readFileSync(imagePath);
	const decoded = decodePngRgba(imageBytes);
	let text;
	if (entry.charMap) {
		const charPath = resolve(assets, entry.charMap);
		if (!existsSync(charPath)) throw new Error(`Missing tileset char map: ${entry.charMap}`);
		const bytes = readFileSync(charPath);
		if (bytes.length > 4 * 1024 * 1024) throw new Error('.char file exceeds the 4 MiB limit');
		text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
	}
	const playscii = text === undefined ? null : parsePlaysciiMap(text);
	const columns = entry.columns ?? playscii?.columns;
	const rows = entry.rows ?? playscii?.rows;
	const marginX = entry.marginX ?? 0;
	const marginY = entry.marginY ?? 0;
	const spacingX = entry.spacingX ?? 0;
	const spacingY = entry.spacingY ?? 0;
	const count = entry.count ?? columns * rows;
	if (playscii && (columns !== playscii.columns || rows !== playscii.rows || count !== playscii.count)) {
		throw new Error(
			`The Playscii .char file declares a ${playscii.columns} × ${playscii.rows} grid with ${playscii.count} tiles`
		);
	}
	const usableW = decoded.width - marginX * 2 - spacingX * (columns - 1);
	const usableH = decoded.height - marginY * 2 - spacingY * (rows - 1);
	const tileWidth = usableW / columns;
	const tileHeight = usableH / rows;
	if (!Number.isInteger(tileWidth) || !Number.isInteger(tileHeight) || tileWidth <= 0 || tileHeight <= 0) {
		throw new Error(`Tileset dimensions do not divide evenly: ${entry.id}`);
	}

	const hasExplicitMap = text !== undefined;
	const characters =
		playscii?.characters ??
		(hasExplicitMap ? parseTilesetCharMap(text, { columns, count }) : autoAssignTilesetCharacters(count));
	if (characters.some((key) => Array.from(key).length !== 1)) {
		throw new Error(`Tileset ${entry.id} requires one Unicode scalar per tile`);
	}

	const tileRowBytes = tileWidth * 4;
	const tileBytes = tileRowBytes * tileHeight;
	const sourceRowBytes = decoded.width * 4;
	const tilePixels = new Uint8Array(count * tileBytes);
	for (let i = 0; i < count; i++) {
		const col = i % columns;
		const row = Math.floor(i / columns);
		const sx = marginX + col * (tileWidth + spacingX);
		const sy = marginY + row * (tileHeight + spacingY);
		const dst = i * tileBytes;
		for (let y = 0; y < tileHeight; y++) {
			const srcStart = (sy + y) * sourceRowBytes + sx * 4;
			tilePixels.set(decoded.pixels.subarray(srcStart, srcStart + tileRowBytes), dst + y * tileRowBytes);
		}
	}

	const portableName = entry.portableName || entry.name;
	const identity = identifyTileset({
		tileWidth,
		tileHeight,
		characters,
		tilePixels,
		name: portableName,
		colorMode: entry.defaultColorMode || 'remap',
	});
	if (!identity.ok) throw new Error(`Invalid tileset ${entry.id}: ${identity.error.message}`);
	if (golden && golden[entry.id] && golden[entry.id] !== identity.tileset.id) {
		throw new Error(`Tileset identity mismatch: ${entry.id}`);
	}

	const rleBytes = encodeRleRgba(tilePixels);
	const sha256 = createHash('sha256').update(tilePixels).digest('hex');

	return {
		tileWidth,
		tileHeight,
		columns,
		rows,
		count,
		marginX,
		marginY,
		spacingX,
		spacingY,
		hasExplicitMap,
		characters,
		tilePixels,
		rleBytes,
		sha256,
		portableTileset: {
			id: identity.tileset.id,
			name: portableName,
		},
	};
}
