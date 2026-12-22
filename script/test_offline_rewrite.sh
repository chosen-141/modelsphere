#!/usr/bin/env bash
# Two distinct mirror paths can still produce the same rewrite target.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/script" "$tmp/bin"
cp offline_load.sh "$tmp/script/"
cd "$tmp"
export PATH="$tmp/bin:$PATH" PUSHES="$tmp/pushes"
cat >bin/crane <<'CRANE'
#!/bin/sh
[ "$1" = push ] || exit 2
echo "$3" >>"$PUSHES"
CRANE
chmod +x bin/crane
bundle() {
    printf '%s\n' "$@" >images.txt
    for ref in "$@"; do
        dir="images/${ref//[\/:@]/_}"
        mkdir -p "$dir"
        touch "$dir/oci-layout"
    done
}
load() {
    : >"$PUSHES"
    bash script/offline_load.sh . --registry site.local/team --source-registry 4pdosc "$@" >log 2>&1
}
reject() {
    if load "$@"; then
        echo 'conflicting rewrite accepted' >&2
        cat "$PUSHES" >&2
        exit 1
    fi
    [ ! -s "$PUSHES" ]
    grep -F COLLISION log | grep -F "$ours" | grep -F "$other" | grep -F 'site.local/team/worker:v1'
}
ours=docker.io/4pdosc/worker:v1
other=quay.io/worker:v1
bundle ghcr.io/team/unrelated:v1 "$ours" "$other"
reject
reject --dry-run
bundle "$other" "$ours"
reject
# This one only collides with the mirror alias, not the primary name.
other=quay.io/4pdosc/worker:v1
bundle "$ours" "$other"
if load; then exit 1; fi
[ ! -s "$PUSHES" ]
grep -F COLLISION log | grep -F 'site.local/team/4pdosc/worker:v1'
bundle "$ours" 4pdosc/worker:v1 quay.io/worker:v2
load --dry-run
[ ! -s "$PUSHES" ]
load
printf '%s\n' site.local/team/{4pdosc/worker:v1,worker:v1,worker:v2} | sort >expected
sort -u "$PUSHES" | diff -u expected -
# Distinct pins on one tag must not replace each other either.
bundle "$ours@sha256:$(printf '%064d' 1)" "$ours@sha256:$(printf '%064d' 2)"
if load; then exit 1; fi
[ ! -s "$PUSHES" ]
grep -F COLLISION log
