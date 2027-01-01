#!/bin/sh
# Checks, tests, builds and packages agent-check for this machine. Nothing is uploaded.
# Usage: sh release.sh        Needs: blood 0.0.26 on PATH, Clang 16+ ($BLOOD_CC), git, python3.
set -eu

cd "$(dirname "$0")"
version=$(sed -n 's/^pub const VERSION: str = "\(.*\)"$/\1/p' options.blood)
[ -n "$version" ] || { echo "release: VERSION not found in options.blood" >&2; exit 1; }
grep -q "version: \"$version\"" package.blood || { echo "release: package.blood and options.blood disagree on the version" >&2; exit 1; }

blood check
blood lint
blood test --engine vm -k unit:
blood test --engine native
mkdir -p bin dist
blood build -o bin/agent-check
sh smoke.sh bin/agent-check

name="agent-check-$version-$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/$name"
cp bin/agent-check README.md banner-dark.svg banner-light.svg SKILL.md CHANGELOG.md LICENSE "$stage/$name/"
chmod 755 "$stage/$name/agent-check"
if [ "$(uname -s)" = Linux ]; then
    # GNU tar: do not record the builder's user or group.
    tar --owner=0 --group=0 --numeric-owner -czf "dist/$name.tar.gz" -C "$stage" "$name"
    python3 -I - "dist/$name.tar.gz" <<'EOF'
import sys, tarfile
with tarfile.open(sys.argv[1]) as archive:
    for m in archive.getmembers():
        if m.uid or m.gid or m.uname not in ("", "root") or m.gname not in ("", "root"):
            sys.exit(f"release: {m.name} records owner {m.uid}:{m.gid} {m.uname}:{m.gname}")
EOF
else
    tar -czf "dist/$name.tar.gz" -C "$stage" "$name"
fi
cd dist
if command -v sha256sum >/dev/null; then
    sha256sum "$name.tar.gz" > "$name.tar.gz.sha256"
else
    shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256"
fi
echo "release: dist/$name.tar.gz"
