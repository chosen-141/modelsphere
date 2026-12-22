#!/bin/sh
# Exercise the presync check without a cluster.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH"
cat > "$tmp/kubectl" <<'KUBECTL'
#!/bin/sh
set -eu
[ "$*" = '-n custom-cni get configmap cilium-config --ignore-not-found -o jsonpath={.metadata.name}{"|"}{.data.cluster-name}' ] || exit 2
case "$RESULT" in
    absent) ;;
    forbidden) echo Forbidden >&2; exit 1 ;;
    *) printf 'cilium-config|%s' "$RESULT" ;;
esac
KUBECTL
chmod +x "$tmp/kubectl"

check() {
    RESULT="$1" sh cluster-name-check.sh custom-cni kubernetes
}

check absent
check kubernetes
for result in node-3 forbidden ''; do
    if check "$result" >"$tmp/output" 2>&1; then
        echo "unexpected success for '$result'" >&2
        exit 1
    fi
    case "$result" in
        node-3)
            grep -F 'kubernetes' "$tmp/output"
            grep -F 'TLS certificates' "$tmp/output"
            grep -F 'cilium.clusterName: node-3' "$tmp/output" ;;
        forbidden) grep -F Forbidden "$tmp/output" ;;
        '') grep -F 'no cluster-name' "$tmp/output" ;;
    esac
done
