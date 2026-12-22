#!/usr/bin/env bash
# Exercise verify and cache refresh entirely within a synthetic bundle.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export BUNDLE="$tmp" TOOLS="$tmp/tools" ARCH=amd64
cp ../offline/versions.env "$tmp/"
mkdir -p "$TOOLS" "$tmp/files/linux-amd64" "$tmp/files/bin" "$tmp/files/diff"
for name in kubeadm kubelet kubectl runc containerd.service kubelet.service 10-kubeadm.conf; do
    echo fixture >"$TOOLS/$name"
done
pack() {
    echo fixture >"$tmp/files/$2"
    tar -C "$tmp/files" -czf "$TOOLS/$1" "$2"
}
pack containerd.tar.gz bin/containerd
pack cni-plugins.tgz bridge
pack helm.tar.gz linux-amd64/helm
pack helmfile.tar.gz helmfile
pack helm-diff.tgz diff/plugin.yaml
pack crane.tar.gz crane
pack nerdctl.tar.gz nerdctl
echo '[{"Config":"config.json"}]' >"$tmp/manifest.json"
echo '{"os":"linux","architecture":"amd64"}' >"$tmp/config.json"
tar -C "$tmp" -cf "$TOOLS/registry.tar" manifest.json config.json
echo registry.k8s.io/pause:3.10 >"$TOOLS/kubeadm-images.txt"
layout="$TOOLS/images/registry.k8s.io_pause_3.10"
mkdir -p "$layout/blobs/sha256"
echo '{}' >"$layout/oci-layout"
echo '{"manifests":[{"digest":"sha256:manifest"}]}' >"$layout/index.json"
echo '{"config":{"digest":"sha256:config"}}' >"$layout/blobs/sha256/manifest"
cp "$tmp/config.json" "$layout/blobs/sha256/config"
bash ./offline_tools.sh verify >"$tmp/log"
grep 'missing=0' "$tmp/log"

# Both are nonempty. The second is a perfectly readable tar of the wrong tool.
printf 'incomplete' >"$TOOLS/helm.tar.gz"
cp "$TOOLS/nerdctl.tar.gz" "$TOOLS/crane.tar.gz"
if bash ./offline_tools.sh verify >"$tmp/log" 2>&1; then
    echo 'verify accepted corrupt and mislabeled archives' >&2
    exit 1
fi
grep 'WRONG helm.tar.gz' "$tmp/log"
grep 'WRONG crane.tar.gz' "$tmp/log"
grep 'missing=2' "$tmp/log"
pack helm.tar.gz linux-amd64/helm
pack crane.tar.gz crane
bash ./offline_tools.sh verify >"$tmp/log"
grep 'missing=0' "$tmp/log"

# Give every cache entry a matching URL stamp via a first local fetch.
# A subsequent fetch should retry only the archive damaged in transit.
mkdir "$tmp/bin"
cp -R "$TOOLS" "$tmp/source"
cat >"$tmp/source/kubeadm" <<'KUBEADM'
#!/bin/sh
echo registry.k8s.io/pause:3.10
KUBEADM
cat >"$tmp/bin/curl" <<'CURL'
#!/bin/sh
set -eu
name=$(basename "$3" .part)
echo "$name" >>"$BUNDLE/downloads"
cp "$BUNDLE/source/$name" "$3"
CURL
printf '#!/bin/sh\nexit 1\n' >"$tmp/bin/crane"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
bash ./offline_tools.sh fetch >"$tmp/log" 2>&1 || { cat "$tmp/log" >&2; exit 1; }
: >"$tmp/downloads"
# Preserve the first header but break the compressed stream at the end.
head -c -5 "$tmp/source/helm.tar.gz" >"$TOOLS/helm.tar.gz"
bash ./offline_tools.sh fetch >"$tmp/log" 2>&1 || { cat "$tmp/log" >&2; exit 1; }
[ "$(cat "$tmp/downloads")" = helm.tar.gz ]
cmp "$TOOLS/helm.tar.gz" "$tmp/source/helm.tar.gz"
grep 'missing=0' "$tmp/log"
