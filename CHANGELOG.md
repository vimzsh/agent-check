# Changelog

## 0.1.0

First native version, written in Blood 0.0.26. It covers the options of the Python
0.1.0-rc1 release.

- Exit status 3 when nothing failed but the change is not verified, and a final
  `RESULT` line that says why.
- Deleted and renamed files select their old tests. Names with spaces work throughout.
- `--base` accepts only a real commit. Unsupported or contradictory options are refused.
- Trusted config is strict: unknown keys, wrong types and shell strings stop the run.
- Step output goes straight to private log files, so large output is never lost.
- Tools run offline by default.
- Every run creates its own `0700` directory below the system temporary directory.
  Caches are never shared between runs and are deleted at the end. `--log-dir` must name
  a new directory, and neither place may be the repository or inside it.
- Tracked changes and `--files` operands are checked even in directories called `target`
  or `node_modules`. A change with only untracked generated files exits 3.
- `ruff check` runs with `--no-fix --no-fix-only`, so project settings cannot edit files.
- `cargo check` runs with `--all-targets`, so errors in tests, benches and examples count.
- Linux release archives do not record the builder's user or group.
- `--json` adds `result`, `exit_code`, `reasons`, `deleted`, `generated`, `ignored`
  and `version`.

See "Differences from the Python version" in `README.md` for changed behavior.
