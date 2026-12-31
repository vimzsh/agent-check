# agent-check (native)

`agent-check` checks the files you changed before you hand work over. It asks git
what changed, runs the linters and focused tests that apply, and prints one line
per step. Full output goes to private log files.

This is a native program written in [Blood](https://github.com/anomalyco/blood).
It has no Python runtime, no C bridge and no package dependencies. It does not
replace your project's CI.

```text
$ agent-check
repo=/work/shop files=1 js=0 py=1 rs=0 other=0 deleted=0 typecheck=false full=false write=false
git-diff-check: PASS exit=0 0.0s lines=0 log=/tmp/agent-check-...
ruff: PASS exit=0 0.0s lines=1 log=/tmp/agent-check-...
ruff-format: SKIP (no formatter config; use --format-check to force)
pytest-focused: FAIL exit=1 0.4s lines=14 log=/tmp/agent-check-...
  | E       assert 5 == 6
  | FAILED tests/test_calc.py::test_add - assert 5 == 6
SUMMARY pass=2 fail=1 skip=1 missing=0 0.6s logdir=/tmp/agent-check-...
RESULT FAILED: pytest-focused failed
```

The example shows the format; its values are illustrative.

## Build and install

You need Blood 0.0.26, Clang 16 or newer, and git at run time. If Clang is not on
`PATH`, set `BLOOD_CC` to it. From this directory:

```sh
blood check
blood lint
blood test --engine vm -k unit:
blood test --engine native
mkdir -p bin
blood build -o bin/agent-check
sh smoke.sh bin/agent-check
```

The smoke script needs `git` and `python3`. To install, copy the binary:

```sh
mkdir -p ~/.local/bin
install -m 755 bin/agent-check ~/.local/bin/agent-check
```

`sh release.sh` runs all of the above and writes a `.tar.gz` and its SHA-256 file
to `dist/`. The binary is for the platform it was built on. On Linux this needs GNU
tar, and the archive records owner and group 0 instead of the builder's.

## Use

```sh
agent-check --list                         # show the change and the plan; run nothing
agent-check                                # changed files and focused tests
agent-check --base main                    # also everything since main
agent-check --files "src/my file.py"       # exactly these files
agent-check --typecheck                    # add tsc and ty
agent-check --full                         # add typechecks and the full test suite
agent-check --test-cmd 'python3 {files}'   # your own focused test command
agent-check --json                         # write summary.json beside the logs
```

`--files` paths are relative to the repository root. `--help` lists every option.
An unknown option, a stray argument or a contradictory pair stops the run.

## Exit status

| Status | Meaning |
|---|---|
| 0 | Verified, or nothing changed |
| 1 | A step failed |
| 2 | Refused or could not run: bad option, no git repository, missing approval |
| 3 | Nothing failed, but the change is **not verified** |

You get status 3 when a needed tool is missing, when a changed language has no
passing check, or when no check covers the files at all (a docs-only change, for
example). The whitespace check alone never counts as verification. A tree whose only
changes were left out, as generated or ignored files, is also status 3, not clean.

Each step is `PASS`, `FAIL`, `SKIP` (does not apply) or `MISSING` (applies, but
could not run).

## What runs

| Changed | Checks | Focused tests |
|---|---|---|
| Python | `ruff check`, `ruff format --check`* | `test_<name>.py` and `<name>_test.py`, with pytest |
| JS/TS | `oxlint`, `oxfmt --check`* | `<name>.test.*`, `<name>.spec.*` and `__tests__`, with a vitest or jest `npm test` script |
| Rust | `rustfmt --check`, `cargo check --locked --all-targets` on affected packages | `cargo nextest`, or `cargo test`, on affected packages |

\* Only when the project configures the formatter, or with `--format-check`.

- Untracked files in generated directories (`target`, `node_modules`, `.venv`,
  `__pycache__` and tool caches) are left out and listed. Tracked changes and
  `--files` operands are always checked, whatever their directory is called.
- Deleted and renamed-away files still select their old tests.
- A changed file in a `tests` directory that is not itself a test, such as
  `conftest.py`, selects every test below that directory.
- With `--full`, trusted `full_commands` run if there are any. Otherwise pytest,
  `npm test` and `cargo test --workspace` run where they apply.

Tools come from `$FASTLOOP_HOME` (default `~/.local/share/agent-tools/fastloop`),
then the repository's `node_modules/.bin` for JavaScript tools, then `PATH`.

## Safety

- **Repository config is untrusted.** `.agent-check.json` is ignored unless you
  pass `--trust-repo-config`. Once trusted, it must be valid: unknown keys and
  shell strings stop the run.
- **Formatters need approval.** `--write` refuses to run without
  `--approve-write`.
- **Commands are argument lists.** Paths are never passed through a shell. The one
  exception is `--test-cmd`, which is your own command; `{files}` is shell-quoted.
- **Every run has its own directory.** Each run creates a new `0700` directory,
  `agent-check-<time>-<repo>-<pid>`, directly below the system temporary directory.
  Existing directories are never reused, because Blood 0.0.26 cannot read who owns
  them. Log files are `0600`.
- **`--log-dir` must be new.** An existing path is refused, even an empty directory.
  Logs go there; caches stay in the run's temporary directory.
- **Logs and caches stay outside the repository.** The run stops if the temporary
  directory or `--log-dir` is the repository or is inside it.
- **No downloads.** agent-check installs nothing. It also sets
  `CARGO_NET_OFFLINE`, `RUSTUP_AUTO_INSTALL=0` and `npm_config_offline` for the
  tools it starts, unless you already set them.
- **No checkout edits of its own.** Cargo steps use `--locked`, and `ruff check` gets
  `--no-fix --no-fix-only`, so project settings cannot make it edit files.
- **No shared caches.** Cargo and ruff caches belong to one run and are deleted when
  it ends. A run that stops early can leave them behind. If you set
  `CARGO_TARGET_DIR` or `RUFF_CACHE_DIR` yourself, that directory is used and kept.

**agent-check is not a sandbox, and `--no-tests` does not make it one.** Even without
tests, the tools it starts can run any code the repository contains: Cargo build
scripts and procedural macros, JavaScript tools from the repository's
`node_modules/.bin`, and tool configuration files. Tests run repository code too. For
a repository you do not trust, run agent-check in a container or virtual machine.
`--list` starts only git.

### Config

```json
{
  "skip": ["oxfmt"],
  "ignore": ["docs/*"],
  "py_test_command": ["pytest"],
  "js_test_command": ["npm", "test", "--"],
  "full_commands": [["make", "test"]]
}
```

`skip` accepts `git-diff-check`, `oxlint`, `oxfmt`, `ruff`, `ruff-format`,
`cargo-fmt`, `cargo-check`, `tsc` and `ty`.

## Differences from the Python version

- Missing tools and unverified changes exit 3. The Python version exits 0.
- Invalid trusted config stops the run instead of being dropped with a warning.
- A `--base` that is not a commit stops the run instead of being ignored.
- `{files}` with no matching tests is `MISSING`; the command is not run.
- Matching JS tests with no vitest or jest script are `MISSING`, not `SKIP`.
- pytest or Cargo runs that find no tests are not passes.
- `--files` with `--base`, and `--no-tests` with `--test-cmd`, are refused.
- Cargo steps need an existing `Cargo.lock`, so Cargo never writes one for you.
- Cargo workspaces below the repository root are found.

## Limits

- Linux and macOS only. Blood is pre-alpha, so build with exactly 0.0.26.
- File names, arguments and git output must be UTF-8. Other names stop the run,
  and environment variables that are not UTF-8 may not reach the tools.
- Test selection is by file name, not by imports. Run `--full` or CI before merging.
- `--base` takes one commit, branch or tag, not a range.
- Only the root `package.json` and `tsconfig.json` are used.
- Packages that depend on a changed crate are not checked; use `--full`.
- `cargo check --all-targets` uses default features. Cargo silently leaves out targets
  whose `required-features` are off, and code behind other features is not compiled, so
  a changed file there can go unchecked while the step passes. Check those features
  yourself, for example with `cargo check --all-targets --features NAME`.
- `--all-targets` needs dev-dependencies. Fetch them first, since Cargo runs offline.
- Each run builds Rust code from scratch. If that is slow or hits `--timeout`, set
  `CARGO_TARGET_DIR` to a private directory of your own.
- Unchanged tests inside generated directories, such as `src/target/test_mod.py`, are
  not found by focused test selection; use `--full`.
- The system temporary directory must not let other users rename your files. `/tmp`
  with its usual sticky bit is fine. agent-check does not check this.
- rustfmt follows `mod` declarations, so it can check, or with `--write` format,
  files beyond the changed ones.
- Whitespace checks cover tracked files only.
- Symlinks and submodules are listed as unchecked.
- Diagnostics from a log over 4 MiB use its first and last 2 MiB. The log is complete.

## Files

| File | Contents |
|---|---|
| `main.blood` | Program flow, `--list`, JSON summary |
| `options.blood`, `config.blood` | Command line and repository config |
| `changes.blood`, `focus.blood`, `rust.blood` | Changed files, test selection, Cargo packages |
| `checks.blood`, `report.blood` | Steps, results and the verdict |
| `host.blood`, `text.blood` | Files, processes and text helpers |
| `unit_tests.blood`, `host_tests.blood`, `smoke.sh` | Tests |

License: MIT.
