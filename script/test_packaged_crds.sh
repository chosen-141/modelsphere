#!/bin/sh
# Use real packaged charts, but never a real cluster.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" APPLIED="$tmp/applied"
cat >"$tmp/kubectl" <<'SH'
#!/bin/sh
set -eu
[ "$1 $2 $3 $4" = "apply --server-side --force-conflicts -f" ]
basename "$5" >>"$APPLIED"
[ "$(basename "$5")" != "${REJECT:-}" ]
SH
chmod +x "$tmp/kubectl"

for chart in parent child nested; do
  mkdir -p "$tmp/$chart/crds" "$tmp/$chart/charts"
  printf 'apiVersion: v2\nname: %s\nversion: 0.1.0\n' "$chart" >"$tmp/$chart/Chart.yaml"
  printf 'apiVersion: apiextensions.k8s.io/v1\nkind: CustomResourceDefinition\nmetadata: {name: %s.example.com}\n' \
    "$chart" >"$tmp/$chart/crds/$chart.yaml"
done
helm package "$tmp/nested" -d "$tmp/child/charts" >/dev/null
helm package "$tmp/child" -d "$tmp/parent/charts" >/dev/null
helm package "$tmp/parent" -d "$tmp" >/dev/null
archive="$tmp/parent-0.1.0.tgz"
helm show crds "$archive" >"$tmp/native"
[ "$(grep -c '^kind: CustomResourceDefinition' "$tmp/native")" = 3 ]
for ref in "$tmp/parent" "$archive"; do
  : >"$APPLIED"
  sh apply-crds.sh "$ref"
  printf 'child.yaml\nnested.yaml\nparent.yaml\n' >"$tmp/want"
  sort "$APPLIED" | diff -u "$tmp/want" -
done
: >"$APPLIED"
rc=0
REJECT=child.yaml sh apply-crds.sh "$archive" 2>"$tmp/error" || rc=$?
[ "$rc" = 1 ]
grep 'could not apply child.yaml' "$tmp/error"
sort "$APPLIED" | diff -u "$tmp/want" -
# An unreadable dependency of a chart we already have must not turn into a
# fetch warning (exit 2) that helm-crds.sh would ignore.
printf 'bad archive' >"$tmp/parent/charts/child-0.1.0.tgz"
rc=0
sh apply-crds.sh "$tmp/parent" 2>"$tmp/error" || rc=$?
[ "$rc" = 1 ]
grep 'child-0.1.0.tgz' "$tmp/error"
