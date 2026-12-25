import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const lua = process.env.LUA_BIN || 'lua';
const LAYERS = ['core', 'unicode', 'portable', 'fonts', 'document', 'session', 'ui'];
const NON_SUITE_FILES = new Set(['tests/pure/portable/parity_driver.lua']);

/**
 * Verify every suite file under tests/pure layer directories matches tests/pure/run.lua.
 * @returns {void}
 * @throws {Error} If any suite is unregistered or missing from disk.
 */
function verifySuiteRegistration() {
	const onDisk = new Set();
	for (const layer of LAYERS) {
		const dir = join('tests', 'pure', layer);
		for (const entry of readdirSync(dir)) {
			if (!entry.endsWith('.lua')) continue;
			const suitePath = ['tests', 'pure', layer, entry].join('/');
			if (NON_SUITE_FILES.has(suitePath)) continue;
			onDisk.add(suitePath);
		}
	}
	const runSource = readFileSync(join('tests', 'pure', 'run.lua'), 'utf8');
	const registered = new Set();
	for (const match of runSource.matchAll(/"(tests\/pure\/[^"]+\.lua)"/g)) {
		registered.add(match[1]);
	}
	const missingFromRunner = [...onDisk].filter((file) => !registered.has(file)).sort();
	const missingFromDisk = [...registered].filter((file) => !onDisk.has(file)).sort();
	assert.deepEqual(
		missingFromRunner,
		[],
		`Unregistered pure suite(s) in tests/pure/run.lua: ${missingFromRunner.join(', ')}`
	);
	assert.deepEqual(missingFromDisk, [], `Registered pure suite(s) missing from disk: ${missingFromDisk.join(', ')}`);
}

/**
 * Run a Lua test process and return its standard output.
 * @param {string[]} args Lua script and arguments.
 * @returns {string} Process output.
 * @throws {Error} If the process fails.
 */
function run(args) {
	const child = spawnSync(lua, args, { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
	if (child.error || child.status !== 0) throw child.error || new Error(child.stderr || `Lua exited ${child.status}`);
	return child.stdout;
}

/**
 * Extract the reported test count from runner sentinel output.
 * @param {string} output Standard output from tests/pure/run.lua.
 * @param {string} label Pass name for error context.
 * @returns {number} Executed test count.
 */
function parseCount(output, label) {
	const match = output.match(/ASEMODE_PURE_OK (\d+)/);
	assert.ok(match, `${label}: missing ASEMODE_PURE_OK sentinel`);
	return Number(match[1]);
}

verifySuiteRegistration();

const version = spawnSync(lua, ['-v'], { encoding: 'utf8' });
assert.match((version.stdout || '') + (version.stderr || ''), /Lua 5\.4\.6\b/, 'Lua 5.4.6 is required');

const forwardedArgs = process.argv.slice(2);
if (forwardedArgs.length > 0) {
	const output = run(['tests/pure/run.lua', ...forwardedArgs]);
	process.stdout.write(output);
	parseCount(output, 'filtered');
} else {
	const forwardOutput = run(['tests/pure/run.lua', '--check-leaks']);
	process.stdout.write(forwardOutput);
	const forwardCount = parseCount(forwardOutput, 'forward');
	const reverseOutput = run(['tests/pure/run.lua', '--reverse', '--check-leaks']);
	const reverseCount = parseCount(reverseOutput, 'reverse');
	assert.equal(reverseCount, forwardCount, `reverse test count (${reverseCount}) != forward (${forwardCount})`);
}
