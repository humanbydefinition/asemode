import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readdir, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	categories,
	parseCliArgs,
	resolveFilter,
	screenshotEntries,
	screenshots,
	suites,
	themes,
} from '../../scripts/screenshots/manifest.mjs';
import {
	gallery,
	publish,
	publishSubset,
	readSavedTitles,
	validateTitles,
} from '../../scripts/screenshots/publish.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');

/**
 * Create a distinct minimal PNG header buffer for a given screenshot index.
 * @param {number} index Screenshot index (1-based).
 * @returns {Buffer} Minimal valid PNG buffer.
 */
function makePng(index) {
	const png = Buffer.alloc(33);
	Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]).copy(png);
	png.write('IHDR', 12);
	png.writeUInt32BE(index + 1, 16);
	png.writeUInt32BE(3, 20);
	return png;
}

/**
 * Recursively collect files with a given extension under a directory.
 * @param {string} directory Root directory to scan.
 * @param {string} extension Required filename suffix (for example, `.lua` or `.md`).
 * @returns {Promise<string[]>} Sorted list of absolute file paths.
 */
async function collectFiles(directory, extension) {
	const entries = await readdir(directory, { withFileTypes: true });
	const files = [];
	for (const entry of entries) {
		const fullPath = join(directory, entry.name);
		if (entry.isDirectory()) {
			files.push(...(await collectFiles(fullPath, extension)));
		} else if (entry.isFile() && entry.name.endsWith(extension)) {
			files.push(fullPath);
		}
	}
	return files.sort();
}

test('catalog.json defines valid categories, suites, and unique screenshot IDs without hardcoded titles', () => {
	assert.deepEqual(themes, ['light', 'dark']);
	assert.equal(categories.length, 6);
	assert.equal(suites.length, 6);
	assert.ok(screenshots.length >= 90, `Expected at least 90 catalog entries, got ${screenshots.length}`);

	const categoryIds = new Set(categories.map((cat) => cat.id));
	const seenIds = new Set();
	for (const entry of screenshotEntries) {
		assert.ok(!seenIds.has(entry.id), `Duplicate screenshot id: ${entry.id}`);
		seenIds.add(entry.id);
		assert.equal(entry.title, undefined, `Hardcoded title should not exist in catalog.json for ${entry.id}`);
		assert.ok(categoryIds.has(entry.category), `Unknown category ${entry.category} for ${entry.id}`);
		assert.ok(['dialog', 'loading', 'alert'].includes(entry.kind), `Invalid kind ${entry.kind} for ${entry.id}`);
	}

	const rendered = gallery({ export: 'Export Textmode Document' });
	assert.match(rendered, /## Contents/);
	assert.match(rendered, /### Export Textmode Document/);
	for (const category of categories) {
		assert.ok(rendered.includes(`## ${category.title}`), `Missing category heading ${category.title}`);
	}

	assert.throws(
		() =>
			validateTitles({
				'import-layers': 'Import Textmode Layers',
				'import-layers-overrides': 'Import Textmode Layers',
			}),
		/Duplicate resolved screenshot title/
	);
});

test('parseCliArgs and resolveFilter resolve suite, only, and theme filters', () => {
	const parsed = parseCliArgs(['--suite=fonts,portable', '--only', 'font-upload,import-json', '--theme=dark']);
	assert.deepEqual(parsed, {
		suites: ['fonts', 'portable'],
		only: ['font-upload', 'import-json'],
		themes: ['dark'],
	});

	const plan = resolveFilter(parsed);
	assert.equal(plan.isFiltered, true);
	assert.deepEqual(plan.themes, ['dark']);
	assert.deepEqual(plan.suites, ['fonts', 'portable']);
	assert.deepEqual(plan.onlyIds, ['font-upload', 'import-json']);

	const expectedAlerts = screenshotEntries.filter((entry) => entry.category === 'alerts');
	const alertsPlan = resolveFilter(parseCliArgs(['--suite=alerts']));
	assert.equal(alertsPlan.isFiltered, true);
	assert.equal(alertsPlan.onlyIds.length, expectedAlerts.length);
	assert.deepEqual(alertsPlan.suites, ['document-grid', 'fonts', 'alerts']);

	assert.throws(() => resolveFilter({ suites: ['unknown-suite'] }), /Unknown suite/);
	assert.throws(() => resolveFilter({ only: ['unknown-id'] }), /Unknown screenshot id/);
	assert.throws(() => resolveFilter({ themes: ['sepia'] }), /Unknown theme/);
});

test('publishes complete themed sets with introspected runtime titles, supports subset updates with title sync, and preserves published images on error', async () => {
	const temp = await mkdtemp(join(tmpdir(), 'asemode-screenshots-'));
	try {
		const captures = join(temp, 'captures');
		const docs = join(temp, 'docs');
		const runtimeTitles = { asemode: 'Asemode', export: 'Export Textmode Document' };
		for (const theme of themes) {
			await mkdir(join(captures, theme), { recursive: true });
			await writeFile(join(captures, theme, 'titles.json'), JSON.stringify(runtimeTitles));
			for (let i = 0; i < screenshots.length; i++) {
				const [id] = screenshots[i];
				await writeFile(join(captures, theme, `${id}.png`), makePng(i + 1));
			}
		}
		await publish(captures, docs);
		assert.equal(await readFile(join(docs, 'SCREENSHOTS.md'), 'utf8'), gallery(runtimeTitles));
		const output = join(docs, 'images/screenshots/light/asemode.png');
		assert.deepEqual(await readFile(output), makePng(1));

		// Subset update merges newly captured titles and keeps SCREENSHOTS.md in sync.
		const subsetSource = join(temp, 'subset');
		await mkdir(join(subsetSource, 'dark'), { recursive: true });
		await writeFile(join(subsetSource, 'dark/font-upload.png'), makePng(999));
		await writeFile(join(subsetSource, 'dark/titles.json'), JSON.stringify({ 'font-upload': 'Import Font' }));
		const subsetPlan = resolveFilter(parseCliArgs(['--only=font-upload', '--theme=dark']));
		await publishSubset(subsetSource, subsetPlan, docs);
		assert.deepEqual(await readFile(join(docs, 'images/screenshots/dark/font-upload.png')), makePng(999));
		const mergedTitles = { ...runtimeTitles, 'font-upload': 'Import Font' };
		assert.equal(await readFile(join(docs, 'SCREENSHOTS.md'), 'utf8'), gallery(mergedTitles));

		// Duplicate and missing image rejection tests.
		await writeFile(join(captures, 'dark/font-upload.png'), makePng(1));
		await assert.rejects(publish(captures, docs), /Duplicate PNG screenshot/);
		await rm(join(captures, 'dark/asemode.png'));
		await assert.rejects(publish(captures, docs), /Cannot read screenshot/);
		assert.deepEqual(await readFile(output), makePng(1));
	} finally {
		await rm(temp, { recursive: true, force: true });
	}
});

test('published screenshots, titles.json, SCREENSHOTS.md, and user guide embeds match catalog.json', async () => {
	const catalogIds = new Set(screenshotEntries.map((entry) => entry.id));
	const savedTitles = await readSavedTitles();
	assert.equal(
		Object.keys(savedTitles).length,
		screenshotEntries.length,
		'scripts/screenshots/titles.json must contain a title for every catalog entry'
	);
	for (const entry of screenshotEntries) {
		assert.equal(typeof savedTitles[entry.id], 'string', `Missing saved runtime title for ${entry.id}`);
		assert.ok(savedTitles[entry.id].length > 0, `Empty saved runtime title for ${entry.id}`);
	}
	validateTitles(savedTitles);

	// Gallery matches saved titles byte-for-byte.
	const galleryMarkdown = await readFile(join(root, 'docs/SCREENSHOTS.md'), 'utf8');
	assert.equal(galleryMarkdown, gallery(savedTitles), 'docs/SCREENSHOTS.md is out of sync with titles.json');

	// Published PNGs match catalog.json 1:1 in every theme.
	for (const theme of themes) {
		const dir = join(root, 'docs/images/screenshots', theme);
		const files = (await readdir(dir)).filter((name) => name.endsWith('.png')).sort();
		const ids = files.map((name) => name.replace(/\.png$/, ''));
		const missing = [...catalogIds].filter((id) => !ids.includes(id));
		const orphaned = ids.filter((id) => !catalogIds.has(id));
		assert.deepEqual(missing, [], `Missing ${theme} PNG screenshots: ${missing.join(', ')}`);
		assert.deepEqual(orphaned, [], `Orphaned ${theme} PNG screenshots not in catalog.json: ${orphaned.join(', ')}`);
	}

	// All screenshot references in README.md and docs/ resolve to valid catalog IDs.
	const markdownFiles = [join(root, 'README.md'), ...(await collectFiles(join(root, 'docs'), '.md'))];
	for (const file of markdownFiles) {
		const content = await readFile(file, 'utf8');
		for (const match of content.matchAll(/screenshots\/(?:light|dark)\/([a-z0-9-]+)\.png/g)) {
			const id = match[1];
			assert.ok(catalogIds.has(id), `${file} references unknown screenshot id "${id}"`);
		}
	}
});

test('every dialog window and loading task defined in src/ is covered by titles.json', async () => {
	const savedTitles = await readSavedTitles();
	const allTitles = Object.values(savedTitles);

	const uiFiles = await collectFiles(join(root, 'src/ui'), '.lua');
	const discoveredDialogs = new Set();
	const discoveredTasks = new Set();

	for (const file of uiFiles) {
		const source = await readFile(file, 'utf8');
		for (const match of source.matchAll(/(?:self|deps|controller):dialog\(\s*"([^"]+)"/g)) {
			discoveredDialogs.add(match[1]);
		}
		for (const match of source.matchAll(/deps\.dialog\(\s*"([^"]+)"/g)) {
			discoveredDialogs.add(match[1]);
		}
		for (const match of source.matchAll(/deps\.dialog\(\s*options\.title\s+or\s+"([^"]+)"/g)) {
			discoveredDialogs.add(match[1]);
		}
		for (const match of source.matchAll(/openConfirmResizeDialog\(\s*"([^"]+)"/g)) {
			discoveredDialogs.add(match[1]);
		}
		for (const match of source.matchAll(/runPortableTask\(\s*"([^"]+)"/g)) {
			discoveredTasks.add(match[1]);
		}
		for (const match of source.matchAll(/tasks:start\([^)]*?\{\s*title\s*=\s*"([^"]+)"/g)) {
			discoveredTasks.add(match[1]);
		}
	}

	assert.ok(discoveredDialogs.size >= 20, `Expected at least 20 dialogs in src/ui, found ${discoveredDialogs.size}`);
	assert.ok(discoveredTasks.size >= 5, `Expected at least 5 loading tasks in src/ui, found ${discoveredTasks.size}`);

	for (const dialogTitle of discoveredDialogs) {
		const covered = allTitles.some((title) => title === dialogTitle || title.startsWith(`${dialogTitle}: `));
		assert.ok(
			covered,
			`Dialog "${dialogTitle}" in src/ui/ has no matching entry in scripts/screenshots/titles.json`
		);
	}

	for (const taskTitle of discoveredTasks) {
		const expected = `Loading: ${taskTitle}`;
		assert.ok(
			allTitles.includes(expected),
			`Loading task "${taskTitle}" in src/ui/ has no matching "${expected}" entry in scripts/screenshots/titles.json`
		);
	}
});
