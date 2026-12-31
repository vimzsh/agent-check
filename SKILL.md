---
name: agent-check
description: Use before handing over code changes, to lint changed files and run their focused tests locally. Reports PASS/FAIL/SKIP/MISSING and exits nonzero when the change is not verified.
---

# agent-check

`agent-check` checks the files changed in a git repository and runs the tests that
match them. It prints one line per step and keeps full output in private logs.

## First use

1. Check that it is installed: `agent-check --version`. If it is not, follow
   "Build and install" in `README.md`. Do not download a binary from elsewhere.
2. In the repository, run `agent-check --list`. This shows the changed files and
   the planned steps, and runs nothing.
3. Run `agent-check`. It executes code from the repository, so use isolation if you do
   not trust it. `--no-tests` is not a sandbox: build scripts, repository-local tools
   and tool configuration can still run any code.

Each run creates its own log directory. If you pass `--log-dir`, name a directory that
does not exist yet; an existing one is refused.

## Everyday loop

| When | Run |
|---|---|
| After an edit | `agent-check` |
| Changes are already committed | `agent-check --base main` |
| Types may be affected | `agent-check --typecheck` |
| Before handing over | `agent-check --full` |
| The project has its own test runner | `agent-check --test-cmd 'CMD {files}'` |

## Read the result

Go by the exit status and the last line, `RESULT ...`.

| Exit | Result | What to do |
|---|---|---|
| 0 | `VERIFIED`, or no changes | Report it with the `SUMMARY` line |
| 1 | `FAILED` | Read the `\|` lines, then the step's `log=` file; fix and rerun |
| 2 | Refused | Fix the command or the setup; do not retry it unchanged |
| 3 | `UNVERIFIED` | Say what was not checked and why; this is not a pass |

`MISSING` means a check applies but could not run. Name it in your report. Do not
install the tool without asking.

`SKIP` means a check does not apply. If focused tests were skipped, say that no test
matched the change.

Files listed under "no checker" or "left out" were not checked at all. A Rust target
with `required-features` that are off is not compiled, even when `cargo-check` passes;
say so if the change touches one.

## Ask the operator first

Never add these flags on your own:

- `--trust-repo-config` lets the repository choose commands to run.
- `--write --approve-write` lets formatters change files.

## Reporting

Report the command, the `RESULT` line, the `SUMMARY` counts, and any failed or
missing steps. Logs can hold private data: quote only the lines that matter, and do
not post whole logs or `--raw` output.

A verified result covers changed files and the tests that match their names. CI and
review still decide whether the change can merge.
