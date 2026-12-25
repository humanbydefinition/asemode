import { readFile, mkdir, mkdtemp, cp, rename, rm, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { resolve, join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { categories, resolveEntryTitle, screenshotEntries, screenshots, themes } from './manifest.mjs';

const currentDir = dirname(fileURLToPath(import.meta.url));
const root = resolve(currentDir, '../..');
const defaultTitlesPath = join(currentDir, 'titles.json');
const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

/**
 * Convert a Markdown heading title into a GitHub-compatible anchor slug.
 * @param {string} title Heading text.
 * @returns {string} Anchor slug.
 */
function slugifyHeading(title) {
	return title
		.toLowerCase()
		.replace(/[^\w\s-]/g, '')
		.replace(/\s+/g, '-');
}

/**
 * Resolve the path where cached runtime titles are persisted for a documentation target.
 * @param {string} docs Documentation directory.
 * @param {string} [titlesPath] Optional explicit path for cached runtime titles.
 * @returns {string} Path to the titles JSON file.
 */
function resolveTitlesPath(docs, titlesPath) {
	if (titlesPath) return titlesPath;
	return resolve(docs) === join(root, 'docs') ? defaultTitlesPath : join(docs, 'titles.json');
}

/**
 * Read persisted runtime titles from disk, returning an empty object when missing.
 * @param {string} titlesPath Path to the saved titles JSON file.
 * @returns {Promise<Record<string, string>>} Saved title map keyed by screenshot ID.
 */
export async function readSavedTitles(titlesPath = defaultTitlesPath) {
	try {
		const raw = await readFile(titlesPath, 'utf8');
		const parsed = JSON.parse(raw);
		return parsed && typeof parsed === 'object' ? parsed : {};
	} catch (error) {
		if (error.code === 'ENOENT') return {};
		throw error;
	}
}

/**
 * Persist runtime titles in deterministic key order for subset updates and drift checks.
 * @param {string} titlesPath Destination JSON file path.
 * @param {Record<string, string>} runtimeTitles Title map keyed by screenshot ID.
 * @returns {Promise<void>} Resolves when the title cache is written.
 */
async function writeSavedTitles(titlesPath, runtimeTitles) {
	const validIds = new Set(screenshotEntries.map((entry) => entry.id));
	const ordered = {};
	for (const id of Object.keys(runtimeTitles).sort()) {
		if (validIds.has(id) && typeof runtimeTitles[id] === 'string' && runtimeTitles[id] !== '') {
			ordered[id] = runtimeTitles[id];
		}
	}
	await mkdir(dirname(titlesPath), { recursive: true });
	await writeFile(titlesPath, JSON.stringify(ordered, null, '\t') + '\n');
}

/**
 * Verify that all catalog entries resolve to distinct gallery headings.
 * @param {Record<string, string>} [runtimeTitles] Live titles introspected from `src/ui/`.
 * @returns {void}
 * @throws {Error} If two catalog entries resolve to the same gallery heading.
 */
export function validateTitles(runtimeTitles = {}) {
	const seen = new Map();
	for (const entry of screenshotEntries) {
		const title = resolveEntryTitle(entry, runtimeTitles);
		const duplicate = seen.get(title);
		if (duplicate) {
			throw new Error(`Duplicate resolved screenshot title "${title}": ${entry.id} collides with ${duplicate}`);
		}
		seen.set(title, entry.id);
	}
}

/**
 * Read runtime-introspected dialog/tab/loading/alert titles emitted by `lib/harness.lua`.
 * @param {string} source Capture directory.
 * @param {string[]} [targetThemes] Themes to inspect.
 * @returns {Promise<Record<string, string>>} Resolved title map keyed by screenshot ID.
 */
async function readCapturedTitles(source, targetThemes = themes) {
	const merged = {};
	for (const theme of targetThemes) {
		try {
			const raw = await readFile(join(source, theme, 'titles.json'), 'utf8');
			const parsed = JSON.parse(raw);
			for (const [id, title] of Object.entries(parsed)) {
				if (merged[id] && merged[id] !== title) {
					throw new Error(
						`Inconsistent runtime title for ${id} across themes: "${merged[id]}" vs "${title}"`
					);
				}
				merged[id] = title;
			}
		} catch (error) {
			if (error.code !== 'ENOENT') throw error;
		}
	}
	return merged;
}

/**
 * Validate a capture set before touching the published images.
 * @param {string} source Directory containing themed PNG captures.
 * @param {{ themes?: string[], screenshots?: Array<[string, string]> }} [selection] Optional subset to validate.
 * @returns {Promise<void>} Resolves when all captures pass validation.
 * @throws {Error} If a capture is missing, has an invalid PNG header, or duplicates another capture in the same theme.
 */
export async function validateCaptures(source, selection = {}) {
	const targetThemes = selection.themes ?? themes;
	const targetScreenshots = selection.screenshots ?? screenshots;
	for (const theme of targetThemes) {
		const seen = new Map();
		for (const [id] of targetScreenshots) {
			const path = join(source, theme, `${id}.png`);
			let bytes;
			try {
				bytes = await readFile(path);
			} catch (error) {
				throw new Error(`Cannot read screenshot ${path}: ${error.message}`);
			}
			if (
				bytes.length < 33 ||
				!bytes.subarray(0, 8).equals(signature) ||
				bytes.toString('ascii', 12, 16) !== 'IHDR' ||
				!bytes.readUInt32BE(16) ||
				!bytes.readUInt32BE(20)
			) {
				throw new Error(`Invalid PNG screenshot: ${path}`);
			}
			const digest = createHash('sha256').update(bytes).digest('hex');
			const duplicate = seen.get(digest);
			if (duplicate) {
				throw new Error(`Duplicate PNG screenshot in ${theme} theme: ${id}.png matches ${duplicate}.png`);
			}
			seen.set(digest, id);
		}
	}
}

/**
 * Render the categorized Markdown screenshot gallery with a Table of Contents.
 * @param {Record<string, string>} [runtimeTitles] Live titles introspected from `src/ui/` at capture time.
 * @returns {string} Gallery Markdown.
 */
export function gallery(runtimeTitles = {}) {
	const lines = [
		'# Asemode screenshots',
		'',
		`All ${screenshotEntries.length} screenshots of Asemode panels, dialogs, transient loading states, warning variants, and modal alerts in the default Aseprite light and dark themes.`,
		'',
		'## Contents',
		'',
	];
	for (const category of categories) {
		const count = screenshotEntries.filter((entry) => entry.category === category.id).length;
		if (count === 0) continue;
		lines.push(`- [${category.title}](#${slugifyHeading(category.title)}) (${count})`);
	}
	lines.push('');

	for (const category of categories) {
		const items = screenshotEntries.filter((entry) => entry.category === category.id);
		if (items.length === 0) continue;
		lines.push(`## ${category.title}`, '', category.description, '');
		for (const entry of items) {
			const title = resolveEntryTitle(entry, runtimeTitles);
			lines.push(
				`### ${title}`,
				'',
				'| Light | Dark |',
				'| --- | --- |',
				`| ![${title}, light theme](images/screenshots/light/${entry.id}.png) | ![${title}, dark theme](images/screenshots/dark/${entry.id}.png) |`,
				''
			);
		}
	}
	return lines.join('\n');
}

/**
 * Publish a validated screenshot set and restore the old set if replacement fails.
 * @param {string} source Directory containing themed PNG captures.
 * @param {string} [docs] Documentation directory. Defaults to the project docs directory.
 * @param {string} [titlesPath] Optional path to persist resolved runtime titles.
 * @returns {Promise<void>} Resolves when the images and gallery are published.
 */
export async function publish(source, docs = join(root, 'docs'), titlesPath) {
	await validateCaptures(source);
	const runtimeTitles = await readCapturedTitles(source, themes);
	validateTitles(runtimeTitles);
	const resolvedTitlesPath = resolveTitlesPath(docs, titlesPath);
	const images = join(docs, 'images');
	await mkdir(images, { recursive: true });
	const staging = await mkdtemp(join(images, '.screenshots-'));
	const target = join(images, 'screenshots');
	const backup = join(staging, 'previous');
	const next = join(staging, 'next');
	let old = false;
	try {
		await mkdir(next);
		for (const theme of themes) {
			await mkdir(join(next, theme));
			for (const [id] of screenshots) await cp(join(source, theme, `${id}.png`), join(next, theme, `${id}.png`));
		}
		await writeFile(join(staging, 'gallery.md'), gallery(runtimeTitles));
		try {
			await rename(target, backup);
			old = true;
		} catch (error) {
			if (error.code !== 'ENOENT') throw error;
		}
		try {
			await rename(next, target);
			await rename(join(staging, 'gallery.md'), join(docs, 'SCREENSHOTS.md'));
			await writeSavedTitles(resolvedTitlesPath, runtimeTitles);
		} catch (error) {
			await rm(target, { recursive: true, force: true });
			if (old) await rename(backup, target);
			throw error;
		}
	} finally {
		await rm(staging, { recursive: true, force: true });
	}
}

/**
 * Validate and copy a filtered subset of screenshots into the documentation folder,
 * merging newly introspected runtime titles and keeping `SCREENSHOTS.md` in sync.
 * @param {string} source Directory containing themed PNG captures.
 * @param {{ themes: string[], screenshots: Array<[string, string]> }} selection Filtered selection to publish.
 * @param {string} [docs] Documentation directory. Defaults to the project docs directory.
 * @param {string} [titlesPath] Optional path to persist resolved runtime titles.
 * @returns {Promise<void>} Resolves when the selected images and titles are updated.
 */
export async function publishSubset(source, selection, docs = join(root, 'docs'), titlesPath) {
	await validateCaptures(source, selection);
	const capturedTitles = await readCapturedTitles(source, selection.themes);
	const resolvedTitlesPath = resolveTitlesPath(docs, titlesPath);
	const savedTitles = await readSavedTitles(resolvedTitlesPath);
	const mergedTitles = { ...savedTitles, ...capturedTitles };
	if (Object.keys(mergedTitles).length > 0) {
		validateTitles(mergedTitles);
	}
	const target = join(docs, 'images/screenshots');
	for (const theme of selection.themes) {
		await mkdir(join(target, theme), { recursive: true });
		for (const [id] of selection.screenshots) {
			await cp(join(source, theme, `${id}.png`), join(target, theme, `${id}.png`));
		}
	}
	if (Object.keys(mergedTitles).length > 0) {
		await writeSavedTitles(resolvedTitlesPath, mergedTitles);
		await writeFile(join(docs, 'SCREENSHOTS.md'), gallery(mergedTitles));
	}
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	if (!process.argv[2]) {
		console.error('Usage: node scripts/screenshots/publish.mjs <capture-directory>');
		process.exitCode = 1;
	} else {
		publish(resolve(process.argv[2])).catch((error) => {
			console.error(error.message);
			process.exitCode = 1;
		});
	}
}
