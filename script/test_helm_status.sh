#!/usr/bin/env bash
# A release outside Helm's first page must not be reported as missing.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" LOG="$tmp/offsets"
cat >"$tmp/helmfile" <<'SH'
#!/bin/sh
printf '%s\n' '[{"name":"target","namespace":"prod","installed":true,"version":"1.0.0"}]'
SH
cat >"$tmp/helm" <<'SH'
#!/bin/sh
offset=0
limit=256
while [ "$#" -gt 0 ]; do
    case "$1" in
        --offset) shift; offset=$1 ;;
        --max) shift; limit=$1 ;;
    esac
    shift
done
echo "$offset" >>"$LOG"
if [ "$offset" -gt 0 ]; then
    case "$MODE" in
        fail) echo "cluster disconnected" >&2; exit 1 ;;
        corrupt) echo '{"unexpected":true}'; exit 0 ;;
    esac
fi
if [ "$MODE" = empty ]; then exit 0; fi
jq -n --argjson start "$offset" --argjson limit "$limit" --argjson count "$COUNT" '
  [range($start; ([$start + $limit, $count] | min)) |
    {name: (if . == 256 then "target" else "r-\(.)" end),
     namespace:"prod", chart:"backend-1.0.0", status:"deployed", notes:("x" * (if $count == 600 then 550 else 5 end))}]'
SH
chmod +x "$tmp/helm" "$tmp/helmfile"
export MODE=normal COUNT=257
bash helm_status.sh --json >"$tmp/results"
jq -e 'length == 257 and any(.[]; .name == "target" and .verdict == "ok")' "$tmp/results"
bash helm_status.sh --json -l name=target | jq -e 'length == 1 and .[0].verdict == "ok"'
COUNT=600 bash helm_status.sh --json | jq -e 'length == 600'
: >"$LOG"
COUNT=256 bash helm_status.sh --json | jq -e 'length == 257 and any(.[]; .verdict == "missing")'
[ "$(cat "$LOG")" = "$(printf '0\n256')" ]
MODE=empty bash helm_status.sh --json | jq -e 'length == 1 and .[0].verdict == "missing"'
for mode in fail corrupt; do
    if MODE="$mode" bash helm_status.sh --json >"$tmp/out" 2>"$tmp/err"; then
        echo "unexpected success for $mode" >&2
        exit 1
    fi
    [ ! -s "$tmp/out" ]
    [ "$mode" != fail ] || grep -q 'cluster disconnected' "$tmp/err"
done
