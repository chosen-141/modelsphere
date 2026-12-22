#!/bin/sh
# Hubble reuses certificates issued for the previous cluster name on upgrade.
set -eu
ns=$1
requested=$2

# Include a delimiter so a ConfigMap without a name in data is distinguishable
# from a first install. A failed read (including RBAC) must stop the upgrade.
config=$(kubectl -n "$ns" get configmap cilium-config --ignore-not-found \
    -o 'jsonpath={.metadata.name}{"|"}{.data.cluster-name}')
[ -n "$config" ] || exit 0

live=${config#*|}
if [ -z "$live" ]; then
    echo "cilium: cannot verify cilium.clusterName: $ns/cilium-config has no cluster-name" >&2
    exit 1
fi
if [ "$live" != "$requested" ]; then
    echo "cilium: cilium.clusterName is '$requested', but $ns/cilium-config uses '$live'." >&2
    echo "Hubble keeps the TLS certificates for '$live' on upgrade and hubble-relay will not become ready." >&2
    echo "Keep cilium.clusterName: $live in your environment file before applying again." >&2
    exit 1
fi
