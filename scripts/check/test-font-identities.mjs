import assert from 'node:assert/strict';
import { existsSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { loadFontRegistry, loadFontIdentities, verifyFontIdentity } from '../build/font-verification.mjs';
import { loadTilesetRegistry, loadAndVerifyTileset } from '../build/tileset-resources.mjs';

const args = process.argv.slice(2);
if (args.length && (args.length !== 2 || args[0] !== '--root'))
	throw new Error('Usage: node scripts/check/test-font-identities.mjs [--root DIRECTORY]');
const root = args.length ? resolve(args[1]) : resolve(import.meta.dirname, '../..');
const golden = loadFontIdentities(root, true);
const registry = loadFontRegistry(root);
const inventory = [];
for (const font of registry) {
	const path = resolve(root, 'assets/fonts', font.file);
	if (font.distribution === 'optional' && !existsSync(path)) continue;
	assert(Object.hasOwn(golden, font.file), `Missing golden identity: ${font.file}`);
	const bytes = readFileSync(path);
	const verified = verifyFontIdentity(font, bytes, golden, font.distribution === 'optional');
	inventory.push({ project: 'asemode', file: font.file, ...verified.font });
}
const tilesetGoldenPath = resolve(root, 'tests/fixtures/tileset-identities.json');
const tilesetGolden = existsSync(tilesetGoldenPath) ? JSON.parse(readFileSync(tilesetGoldenPath, 'utf8')) : null;
const tilesetRegistry = loadTilesetRegistry(root);
if (tilesetRegistry.length > 0) {
	for (const entry of tilesetRegistry) {
		const verified = loadAndVerifyTileset(root, entry, tilesetGolden);
		if (tilesetGolden)
			assert(Object.hasOwn(tilesetGolden, entry.id), `Missing golden tileset identity: ${entry.id}`);
		inventory.push({ project: 'asemode', assetKind: 'tileset', id: entry.id, ...verified.portableTileset });
	}
} else if (tilesetGolden && existsSync(resolve(root, 'assets/tilesets/UrsaFont.png'))) {
	const fixtureEntry = {
		id: 'ursafont-tileset',
		name: 'UrsaFont',
		image: 'UrsaFont.png',
		charMap: 'UrsaFont.char',
		columns: 16,
		rows: 16,
		author: 'UrsaFrank',
		authorUrl: 'https://www.stormrooster.com/',
		sourceUrl: 'https://ursafrank.itch.io/ursafont',
	};
	const verified = loadAndVerifyTileset(root, fixtureEntry, tilesetGolden);
	assert.equal(verified.portableTileset.id, tilesetGolden['ursafont-tileset']);
	inventory.push({ project: 'asemode', assetKind: 'tileset', id: fixtureEntry.id, ...verified.portableTileset });
}
mkdirSync(resolve(root, '.test-output'), { recursive: true });
writeFileSync(resolve(root, '.test-output/font-identities.json'), JSON.stringify(inventory, null, 2) + '\n');
console.log(`Verified ${inventory.length} font/tileset assets from the Asemode registry.`);
