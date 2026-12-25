# Tests

This directory contains Asemode's Lua and Node.js tests and test documents. Run commands from the repository root. See the [Contributing Guide](../CONTRIBUTING.md) for the development prerequisites and setup.

## Directories

| Path | Purpose |
| :--- | :--- |
| [`pure/`](pure/) | Hermetic Lua 5.4.6 unit tests mirrored to `src/` layers (`core/`, `unicode/`, `portable/`, `fonts/`, `document/`, `session/`, `ui/`). `run.lua` is the thin suite registry; `helpers/` provides shared fakes, assertions, runner, and `xpcall` sandbox; `portable/parity_driver.lua` bridges stdin/stdout for `scripts/check/test-portable.mjs`. |
| [`host/`](host/) | Headless Aseprite integration scripts covering native rasterization, undo/redo, `.aseprite` save/reopen, and `beforecommand` hooks. All scripts share `helpers/bootstrap.lua` and emit `ASEMODE_HOST_OK <name>`. |
| [`node/`](node/) | Node.js tests for packaging utilities, Lua Language Server checks, and screenshot publishing. |
| [`fixtures/portable/`](fixtures/portable/README.md) | Portable-format fixtures, including older versions used to verify rejection. |
| [`fixtures/browser/`](fixtures/browser/README.md) | Documents captured from textmode.art web tools for interoperability checks. |
| [`fixtures/artwork/`](fixtures/artwork/README.md) | Compressed artwork fixtures used by the portable tests. |
| [`fixtures/font-identities.json`](fixtures/font-identities.json) | Expected portable identities of registered font files. |
| [`test-documents/`](test-documents/README.md) | Documents for manual testing of import warnings, recovery, and errors. Some are intentionally invalid. |

## Run Tests

Install dependencies with `npm ci` and use the Lua 5.4.6 and Lua Language Server setup in the [Contributing Guide](../CONTRIBUTING.md#prerequisites).

```sh
# Run the full repository test suite, including build and package checks
mise exec -- npm test

# Run Lua formatting, diagnostics, and pure Lua tests (forward + reverse leak checks)
mise exec -- npm run check:lua

# Run a single pure suite or filter tests by substring
lua tests/pure/run.lua --suite tests/pure/document/validate.lua --check-leaks
lua tests/pure/run.lua --filter "buildSplitLayerGroups" --reverse --check-leaks

# Check portable-document compatibility (128 cross-language cases)
npm run test:portable
```

`tests/pure/run.lua` accepts `--suite <substr>`, `--filter <substr>`, `--reverse`, and `--check-leaks`. `scripts/check/test-lua.mjs` forwards CLI flags when provided; otherwise it runs both forward `--check-leaks` and `--reverse --check-leaks` passes and verifies that every suite file under the layer directories is registered in `tests/pure/run.lua`.

The automated suite does not launch Aseprite. To run all host integration scripts, set `ASEPRITE_PATH` to an Aseprite executable and use an isolated user folder. This prevents installed extensions from registering duplicate event handlers:

```sh
(
  set -e
  ASEPRITE_TEST_PROFILE=$(mktemp -d)
  trap 'rm -rf "$ASEPRITE_TEST_PROFILE"' EXIT
  for script in tests/host/*.lua; do
    ASEPRITE_USER_FOLDER="$ASEPRITE_TEST_PROFILE" "$ASEPRITE_PATH" -b --script-param root="$PWD" --script "$script"
  done
)
```

Use the [test-document guide](test-documents/README.md) for manual import testing in Aseprite.

If Lua 5.4.6 is installed outside `PATH`, set `LUA_BIN` to its executable path. See the [check scripts guide](../scripts/check/README.md) for individual checks, environment variables, and output locations.

## Working with Fixtures

Use the [test-document guide](test-documents/README.md) to reproduce import warnings and errors in Aseprite. The portable, browser, and artwork fixture guides record their provenance and, where applicable, hashes. Preserve intentionally invalid inputs and update their documented expectations when changing behavior.
