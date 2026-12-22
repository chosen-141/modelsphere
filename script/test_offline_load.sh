#!/usr/bin/env bash
# A control-plane-only bundle. No cluster, registry or real images needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/tools/images" "$tmp/script"
# Run an isolated copy so the loader never sources the operator's offline/site.env.
cp script/offline_load.sh "$tmp/script/"
cd "$tmp"
export PATH="$tmp/tools:$PATH"
export PUSHES="$tmp/pushes"
: > "$tmp/images.txt"
cat > "$tmp/tools/kubeadm" <<'EOF'
#!/bin/sh
printf '%s\n' site.local/kube-apiserver:v1 site.local/coredns:v2
EOF
cat > "$tmp/tools/crane" <<'EOF'
#!/bin/sh
[ "$1" = push ] || exit 2
echo "$3" >> "$PUSHES"
[ "$3" != "${FAIL_TARGET:-}" ]
EOF
chmod +x "$tmp/tools/"{crane,kubeadm}

api=registry.k8s.io/kube-apiserver:v1
dns=registry.k8s.io/coredns/coredns:v2
printf '%s\n' "$api" "$dns" > "$tmp/tools/kubeadm-images.txt"

layout() {
  local dir="$tmp/tools/images/${1//[\/:@]/_}"
  mkdir -p "$dir"
  touch "$dir/oci-layout"
}
load() {
  : > "$PUSHES"
  bash script/offline_load.sh "$tmp" --registry site.local --source-registry upstream.local "$@" > "$tmp/log" 2>&1
}
reject() {
  if load; then
    echo "unexpected success for $1" >&2
    cat "$tmp/log" >&2
    exit 1
  fi
  grep -F "$1" "$tmp/log"
  if grep -q 'Everything is in the registry' "$tmp/log"; then
    echo "gave install instructions after a failed load" >&2
    exit 1
  fi
}

layout "$api"
load --dry-run
[ ! -s "$PUSHES" ]
grep -F 'would push:' "$tmp/log"
reject 'MISSING:'
layout "$dns"
FAIL_TARGET=site.local/kube-apiserver:v1 reject 'PUSH FAILED: site.local/kube-apiserver:v1'
FAIL_TARGET=site.local/coredns/coredns:v2 reject 'PUSH FAILED: site.local/coredns/coredns:v2'

load
diff -u <(printf '%s\n' site.local/kube-apiserver:v1 site.local/coredns:v2 site.local/coredns/coredns:v2) "$PUSHES"
grep -F 'Everything is in the registry' "$tmp/log"
