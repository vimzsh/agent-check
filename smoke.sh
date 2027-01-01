#!/bin/sh
# End-to-end checks of a built agent-check binary against throwaway git repositories.
# Usage: sh smoke.sh [path/to/agent-check]     Needs: git, python3, a POSIX shell.
# Project tools (ruff, oxlint, npm, cargo, rustfmt) are replaced by local fakes; nothing is downloaded.
set -u

here=$(cd "$(dirname "$0")" && pwd -P)
bin=${1:-$here/bin/agent-check}
case $bin in /*) ;; *) bin=$(pwd -P)/$bin ;; esac
[ -x "$bin" ] || { echo "smoke: no executable at $bin (build it first)" >&2; exit 2; }
python=$(python3 -c 'import sys; print(sys.executable)') || { echo "smoke: python3 is required" >&2; exit 2; }
git=$(command -v git) || { echo "smoke: git is required" >&2; exit 2; }

work=$(mktemp -d) || exit 2
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
mkdir "$work/tmp" "$work/base" "$work/tools"

ok=0
bad=0
code=0
out=

pass() { ok=$((ok + 1)); }
flunk() {
    bad=$((bad + 1))
    printf 'not ok: %s (exit %s)\n' "$1" "$code"
    printf '%s\n' "$out" | sed 's/^/    /'
}
want_code() { if [ "$code" -eq "$2" ]; then pass; else flunk "$1: wanted exit $2"; fi; }
want_text() { case $out in *"$2"*) pass ;; *) flunk "$1: wanted '$2'" ;; esac; }
want_no_text() { case $out in *"$2"*) flunk "$1: did not want '$2'" ;; *) pass ;; esac; }
want_file() { if [ -e "$2" ]; then pass; else flunk "$1: wanted file $2"; fi; }
want_no_file() { if [ -e "$2" ]; then flunk "$1: did not want file $2"; else pass; fi; }

# base: git and python only. tools: base plus fakes that pass.
ln -s "$git" "$work/base/git"
ln -s "$python" "$work/base/python3"
for name in sleep touch; do ln -s "$(command -v $name)" "$work/base/$name"; done
for name in git python3 sleep touch; do ln -s "$work/base/$name" "$work/tools/$name"; done

fake() { cat > "$work/tools/$1"; chmod 755 "$work/tools/$1"; }
fake ruff <<'EOF'
#!/bin/sh
kind=$1; shift
check=no
no_fix=no
no_fix_only=no
for a in "$@"; do
    case $a in --check) check=yes ;; --no-fix) no_fix=yes ;; --no-fix-only) no_fix_only=yes ;; esac
done
# Like a project that sets fix and fix-only: anything but both flags would edit files.
if [ "$kind" = check ] && [ $no_fix$no_fix_only != yesyes ]; then echo 'error: ruff check would fix files'; exit 1; fi
if [ "$kind" = format ] && [ $check = no ]; then
    for a in "$@"; do echo '# formatted' >> "$a"; done
fi
for a in "$@"; do case $a in -*) ;; *) [ -f "$a" ] || { echo "error: cannot find $a"; exit 1; } ;; esac; done
exit 0
EOF
fake oxlint <<'EOF'
#!/bin/sh
for a in "$@"; do [ -f "$a" ] || { echo "error: cannot find $a"; exit 1; }; done
EOF
fake npm <<'EOF'
#!/bin/sh
printf 'npm-arg:%s\n' "$@"
EOF
fake rustfmt <<'EOF'
#!/bin/sh
printf 'rustfmt-arg:%s\n' "$@"
EOF
fake cargo <<'EOF'
#!/bin/sh
if [ "$1" = metadata ]; then
    for a in "$@"; do last=$a; done
    dir=${last%/Cargo.toml}
    printf '{"workspace_root":"%s","packages":[{"name":"demo","manifest_path":"%s","edition":"2021","targets":[]}]}\n' "$dir" "$last"
    exit 0
fi
printf 'cargo-arg:%s\n' "$@"
printf 'cargo-target:%s\n' "$CARGO_TARGET_DIR"
: > "$CARGO_TARGET_DIR.probe"
if [ "$1" = test ]; then echo 'running 1 test'; fi
exit 0
EOF

new_repo() {
    repo="$work/$1"
    mkdir "$repo"
    "$git" -C "$repo" init -q
    "$git" -C "$repo" config user.email smoke@example.invalid
    "$git" -C "$repo" config user.name smoke
    "$git" -C "$repo" config commit.gpgsign false
    "$git" -C "$repo" config core.excludesFile /dev/null
}
commit() { "$git" -C "$repo" add -A && "$git" -C "$repo" commit -qm "$1"; }
tmp="$work/tmp"
run_with() {
    path=$1; shift
    out=$(cd "$repo" && env -u CARGO_TARGET_DIR PATH="$path" FASTLOOP_HOME="$work/none" TMPDIR="$tmp" "$bin" "$@" 2>&1)
    code=$?
}
run() { run_with "$work/tools" "$@"; }
# How many run directories exist in the temporary directory.
count_runs() { ls "$work/tmp" | grep -c '^agent-check-'; }

# --- command line
new_repo cli
run --version; want_code version 0; want_text version 'agent-check 0.1.0'
run --help; want_code help 0; want_text help '--trust-repo-config'
run --no-such-option; want_code 'unknown option' 2; want_text 'unknown option' 'unsupported argument'
run --timeout nope; want_code 'bad timeout' 2
run --base HEAD --files a.py; want_code 'files with base' 2

# --- Python: spaces, focused tests, list, clean tree
new_repo 'python repo'
mkdir "$repo/my mod" "$repo/tests"
printf 'X = 1\n' > "$repo/my mod/calc tool.py"
printf 'print("focused ok")\n' > "$repo/tests/test_calc tool.py"
printf 'raise SystemExit("unrelated test ran")\n' > "$repo/tests/test_other.py"
commit base
run; want_code 'clean tree' 0; want_text 'clean tree' 'no changed files'
printf 'X = 2\n' > "$repo/my mod/calc tool.py"
before=$(count_runs)
run --list; want_code list 0; want_text list 'changed: my mod/calc tool.py'; want_text list 'planned:'
if [ "$(count_runs)" -eq "$before" ]; then pass; else flunk 'list created a run directory'; fi
want_no_file 'list writes nothing' "$work/tmp/agent-check"

run --test-cmd 'python3 {files}' --log-dir "$work/logs-pass"
want_code 'focused pass' 0
want_text 'focused pass' 'focused-tests: PASS'
want_text 'focused pass' 'RESULT VERIFIED'
if grep -q 'focused ok' "$work/logs-pass"/*focused-tests.log; then pass; else flunk 'focused test did not run'; fi
out=$("$git" -C "$repo" status --porcelain)
if [ "$out" = ' M "my mod/calc tool.py"' ]; then pass; else flunk 'the checkout was modified'; fi

# --- compact failure, private logs, JSON
printf 'import sys\nprint("noise")\nprint("Error: intentional failure", file=sys.stderr)\nsys.exit(3)\n' > "$repo/tests/test_calc tool.py"
run --test-cmd 'python3 {files}' --log-dir "$work/logs-fail" --json
want_code 'focused fail' 1
want_text 'focused fail' 'focused-tests: FAIL exit=3'
want_text 'focused fail' '| Error: intentional failure'
want_no_text 'focused fail' '| noise'
modes=$(ls -ld "$work/logs-fail" "$work/logs-fail"/*.log "$work/logs-fail/summary.json" | cut -c5-10 | sort -u)
if [ "$modes" = '------' ]; then pass; else flunk "logs are not private: $modes"; fi
if "$python" - "$work/logs-fail/summary.json" <<'EOF'
import json, sys
data = json.load(open(sys.argv[1]))
steps = {s["step"]: s["status"] for s in data["steps"]}
assert data["fail"] == 1 and data["result"] == "FAILED" and data["exit_code"] == 1
assert steps["focused-tests"] == "FAIL" and "my mod/calc tool.py" in data["changed"]
EOF
then pass; else flunk 'summary.json'; fi

# --- missing is not passed
run_with "$work/base" --no-tests
want_code 'missing tool' 3
want_text 'missing tool' 'ruff: MISSING'
want_text 'missing tool' 'RESULT UNVERIFIED'

# --- every run has its own private directory; a planted shared one is never used
mkdir "$work/tmp/agent-check"
chmod 777 "$work/tmp/agent-check"
before=$(count_runs)
run --no-tests; want_code 'first run directory' 0; want_text 'first run directory' "logdir=$work/tmp/agent-check-"
run --no-tests; want_code 'second run directory' 0
if [ "$(count_runs)" -eq $((before + 2)) ]; then pass; else flunk 'runs shared a directory'; fi
if [ -z "$(ls -A "$work/tmp/agent-check")" ]; then pass; else flunk 'the planted directory was used'; fi
modes=$(ls -ld "$work/tmp"/agent-check-* | cut -c1-10 | sort -u)
if [ "$modes" = 'drwx------' ]; then pass; else flunk "run directories are not private: $modes"; fi
rmdir "$work/tmp/agent-check"

# --- an existing log directory is refused and left alone
before=$(ls "$work/logs-pass")
run --no-tests --log-dir "$work/logs-pass"
want_code 'existing log dir' 2; want_text 'existing log dir' 'already exists'
if [ "$(ls "$work/logs-pass")" = "$before" ]; then pass; else flunk 'an existing log directory was changed'; fi
mkdir "$work/open-logs"
chmod 777 "$work/open-logs"
run --no-tests --log-dir "$work/open-logs"; want_code 'open log dir' 2
ln -s "$work/open-logs" "$work/link-logs"
run --no-tests --log-dir "$work/link-logs"; want_code 'symlinked log dir' 2
if [ -z "$(ls -A "$work/open-logs")" ]; then pass; else flunk 'logs were written to an open directory'; fi

# --- renames run the old module's tests
printf 'print("focused ok")\n' > "$repo/tests/test_calc tool.py"
commit second
"$git" -C "$repo" mv 'my mod/calc tool.py' 'my mod/renamed tool.py'
run --test-cmd 'python3 {files}'
want_code rename 0; want_text rename 'deleted=1'; want_text rename 'focused-tests: PASS'
commit renamed
run --base HEAD~1 --test-cmd 'python3 {files}'
want_code base 0; want_text base 'files=1'; want_text base 'focused-tests: PASS'
run --base no-such-ref; want_code 'bad base' 2

# --- nothing matched, nothing covered
printf 'Y = 1\n' > "$repo/lonely.py"
run --test-cmd 'python3 {files}'; want_code 'empty {files}' 3; want_text 'empty {files}' 'focused-tests: MISSING'
rm "$repo/lonely.py"
printf 'notes\n' > "$repo/NOTES.md"
run; want_code 'docs only' 3; want_text 'docs only' 'NOTES.md'
rm "$repo/NOTES.md"

# --- timeout ends the whole process tree
printf 'X = 3\n' > "$repo/my mod/renamed tool.py"
run --timeout 1 --test-cmd "(sleep 4; touch '$work/late'); true"
want_code timeout 1; want_text timeout 'timed out after 1s'
sleep 5
want_no_file 'timeout left a process running' "$work/late"

# --- input safety
printf 'X = 1\n' > "$work/outside.py"
run --files ../outside.py; want_code traversal 2; want_text traversal 'not a regular in-repo input'
ln -s "$work/outside.py" "$repo/link.py"
run --files link.py; want_code symlink 2
rm "$repo/link.py"
run --log-dir "$repo/logs"; want_code 'log dir in repo' 2; want_no_file 'log dir in repo' "$repo/logs"
for tmp in "$repo" "$repo/tests"; do
    run --no-tests; want_code "TMPDIR=$tmp" 2; want_text "TMPDIR=$tmp" 'temporary directory is inside the repository'
    if ls "$tmp" | grep -q '^agent-check'; then flunk 'a run directory was made in the repository'; else pass; fi
done
tmp="$work/tmp"

# --- generated directories: tracked and named files are checked, untracked-only is not clean
new_repo generated
mkdir -p "$repo/src/target"
printf 'X = 1\n' > "$repo/src/target/mod.py"
commit base
printf 'X = 2\n' > "$repo/src/target/mod.py"
run --no-tests; want_code 'tracked in target' 0; want_text 'tracked in target' 'files=1'; want_text 'tracked in target' 'ruff: PASS'
commit second
run --base HEAD~1 --no-tests; want_code 'base in target' 0; want_text 'base in target' 'files=1'
"$git" -C "$repo" rm -q --cached src/target/mod.py
run --no-tests; want_code 'untracked again' 0; want_text 'untracked again' 'files=1'
"$git" -C "$repo" reset -q
mkdir -p "$repo/node_modules/x"
printf 'x\n' > "$repo/node_modules/x/a.js"
run; want_code 'generated only' 3; want_text 'generated only' 'RESULT UNVERIFIED'
want_text 'generated only' 'node_modules/x/a.js'; want_no_text 'generated only' 'nothing to check'
run --files node_modules/x/a.js --no-tests; want_code 'named generated file' 0; want_text 'named generated file' 'oxlint: PASS'

# --- repository config
new_repo config
printf 'X = 1\n' > "$repo/calc.py"
commit base
printf 'X = 2\n' > "$repo/calc.py"
printf '{"full_commands": [["touch", "%s"]]}' "$work/config-ran" > "$repo/.agent-check.json"
run --full; want_text 'untrusted config' UNTRUSTED; want_no_file 'untrusted config' "$work/config-ran"
run --full --trust-repo-config; want_text 'trusted config' 'config: TRUSTED'; want_file 'trusted config' "$work/config-ran"
rm -f "$work/config-ran"
printf '{"full_commands": ["touch %s"]}' "$work/config-ran" > "$repo/.agent-check.json"
run --full --trust-repo-config
want_code 'shell string' 2; want_text 'shell string' 'shell strings are refused'; want_no_file 'shell string' "$work/config-ran"
rm "$repo/.agent-check.json"

# --- formatter approval
run --write; want_code 'write refused' 2; want_text 'write refused' 'REFUSED --write'
if grep -q formatted "$repo/calc.py"; then flunk 'write ran without approval'; else pass; fi
run --write --approve-write --no-tests; want_code 'write approved' 0; want_text 'write approved' 'ruff-format: PASS'
if grep -q formatted "$repo/calc.py"; then pass; else flunk 'approved write did not run'; fi

# --- JavaScript and Rust routing
new_repo js
mkdir "$repo/src"
printf '{"scripts": {"test": "vitest run"}}' > "$repo/package.json"
printf 'export const a = 1\n' > "$repo/src/a.ts"
printf 'test\n' > "$repo/src/a.test.ts"
commit base
printf 'export const a = 2\n' > "$repo/src/a.ts"
run --raw; want_code js 0; want_text js 'oxlint: PASS'; want_text js 'npm-arg:src/a.test.ts'

new_repo rust
mkdir "$repo/src"
printf '[package]\nname = "demo"\nedition = "2021"\n' > "$repo/Cargo.toml"
printf 'pub fn a() {}\n' > "$repo/src/lib.rs"
printf '# lock\n' > "$repo/Cargo.lock"
commit base
printf 'pub fn b() {}\n' > "$repo/src/lib.rs"
run --raw; want_code rust 0; want_text rust 'cargo-check: PASS'; want_text rust 'cargo-arg:demo'; want_text rust 'cargo-test: PASS'
want_text rust 'cargo-arg:--all-targets'
want_text rust "cargo-target:$work/tmp/agent-check-"
if ls -d "$work/tmp"/agent-check-*/cache >/dev/null 2>&1; then flunk 'a run left its caches behind'; else pass; fi
rm "$repo/Cargo.lock"
run; want_code 'no lockfile' 3; want_text 'no lockfile' 'cargo-check: MISSING'

printf 'smoke: %s ok, %s failed\n' "$ok" "$bad"
[ "$bad" -eq 0 ]
