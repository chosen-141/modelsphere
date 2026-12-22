#!/usr/bin/env bash
# Rollback must work after the GPU plugin and labels have gone away.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" LOG="$tmp/log" NODES="$tmp/nodes"
cat >"$tmp/kubectl" <<'STUB'
#!/usr/bin/env bash
set -eu
case "$*" in
    "get nodes -o json") cat "$NODES" ;;
    "get nodes -o name") echo node/active ;;
    "get nodes -l "*) echo active ;;
    "get nodes --no-headers "*) echo 'active 1' ;;
    "taint nodes "*) echo "$*" >>"$LOG" ;;
    "patch node "*)
        [ "$4 $5" = "--type=json -p" ]
        printf '%s\t%s\n' "$3" "$6" >>"$LOG"
        if [ "$3" = "${FAIL_NODE:-}" ]; then echo Forbidden >&2; exit 1; fi ;;
    *) exit 2 ;;
esac
STUB
chmod +x "$tmp/kubectl"
cat >"$NODES" <<'JSON'
{"items":[
  {"metadata":{"name":"retired","uid":"one"},"spec":{"taints":[
    {"key":"dedicated","value":"db","effect":"NoSchedule"},
    {"key":"nvidia.com/gpu","value":"compute-only","effect":"NoSchedule"}]}},
  {"metadata":{"name":"active","uid":"two"},"spec":{"taints":[
    {"key":"nvidia.com/gpu","value":"other","effect":"NoSchedule"},
    {"key":"nvidia.com/gpu","value":"compute-only","effect":"NoExecute"}]}},
  {"metadata":{"name":"empty","uid":"three"},"spec":{}},
  {"metadata":{"name":"custom","uid":"four"},"spec":{"taints":[
    {"key":"vendor.io/chip","value":"compute-only","effect":"NoSchedule"}]}}
]}
JSON
unset RESOURCE
bash taint_gpu_nodes.sh --remove
python3 - "$LOG" "$NODES" <<'PY'
import json, sys
name, patch = open(sys.argv[1]).read().strip().split("\t")
assert name == "retired"
node = json.load(open(sys.argv[2]))["items"][0]
assert json.loads(patch) == [
    {"op": "test", "path": "/metadata/uid", "value": "one"},
    {"op": "test", "path": "/spec/taints/1", "value": node["spec"]["taints"][1]},
    {"op": "remove", "path": "/spec/taints/1"},
]
PY
: >"$LOG"
RESOURCE=vendor.io/chip bash taint_gpu_nodes.sh --remove
[ "$(cut -f1 "$LOG")" = custom ]
if FAIL_NODE=retired bash taint_gpu_nodes.sh --remove 2>"$tmp/error"; then exit 1; fi
grep Forbidden "$tmp/error"
: >"$LOG"
echo '{"items":[]}' >"$NODES"
bash taint_gpu_nodes.sh --remove
bash taint_gpu_nodes.sh
[ ! -s "$LOG" ]
bash taint_gpu_nodes.sh --apply
grep -Fx 'taint nodes active nvidia.com/gpu=compute-only:NoSchedule --overwrite' "$LOG"
echo 'invalid' >"$NODES"
if bash taint_gpu_nodes.sh --remove 2>"$tmp/error"; then exit 1; fi
