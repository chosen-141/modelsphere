#!/bin/sh
# Usage: apply-crds.sh <chart ref> [version]
#
# Apply the CustomResourceDefinitions a chart carries, before helm is asked to
# upgrade it and before any controller watches them.
#
# helm installs a chart's crds/ on the FIRST install and never again, so a chart
# that gained a CRD between two versions breaks on upgrade -- see the helm-crds
# target in the Makefile for the three shapes that failure takes.
#
# The chart ref is whatever helmfile resolved: a local .tgz under chartsDir in an
# offline install, or repo/name (or an oci:// ref) for an online one.
set -eu
ref=$1
ver=${2:-}

d=$(mktemp -d)
clean() { rm -rf "$d"; }
trap clean EXIT

# Exit 2, distinct from a failure to apply, when the chart cannot be read: the
# caller treats that as a warning, since a chart it cannot fetch is usually one
# it cannot install either, and most carry no CRDs at all.
case "$ref" in
  *.tgz) tar xzf "$ref" -C "$d" || exit 2 ;;
  # A chart kept in a directory: helm pull cannot fetch one, and helmfile is
  # happy to reference it. None in this repo today, hence the branch rather
  # than a failure the day someone adds one.
  */|*/*) if [ -d "$ref" ]; then cp -R "$ref" "$d/" || exit 2
          else helm pull "$ref" ${ver:+--version "$ver"} --untar --untardir "$d" >/dev/null || exit 2; fi ;;
  *)     helm pull "$ref" ${ver:+--version "$ver"} --untar --untardir "$d" >/dev/null || exit 2 ;;
esac

# Every directory named crds, at any depth: a subchart can carry its own, and
# kube-prometheus-stack's CRDs live in a SUBCHART named "crds", whose own
# Chart.yaml and values.yaml sit in a directory of that name and are not CRDs.
# Hence the kind check per file rather than applying a directory wholesale.
#
# A subchart the release turns off with a `condition:` still has its crds/
# applied here, where helm would have skipped them. Harmless -- a CRD with no
# objects does nothing -- but it does add CRDs nobody asked for.
found=0
bad=0
# Helm also loads charts/*.tgz without unpacking them into the parent's
# directory. Visit each packaged dependency in its own temporary directory.
find "$d" -type d \( -name crds -o -name charts \) >"$d/dirs"
sort "$d/dirs" >"$d/ordered"
while IFS= read -r c; do
  if [ "${c##*/}" = charts ]; then
    [ -f "$c/../Chart.yaml" ] || continue
    for dep in "$c"/*.tgz; do
      [ -f "$dep" ] || continue
      # A broken dependency belongs to the chart we already fetched. Do
      # not propagate the optional top-level fetch warning (status 2).
      if ! sh "$0" "$dep" </dev/null; then
        echo "apply-crds: $ref: failed dependency $(basename "$dep")" >&2
        bad=$((bad + 1))
      fi
      found=$((found + 1))
    done
    continue
  fi
  for f in "$c"/*.yaml "$c"/*.yml "$c"/*.json; do
    [ -f "$f" ] || continue
    # Quoted kinds and .json are both legal in crds/ and both read the same way.
    grep -qE '^[[:space:]]*"?kind"?[[:space:]]*:[[:space:]]*"?CustomResourceDefinition"?' "$f" || continue
    # Server-side: these are applied on every bootstrap, and the big ones
    # (prometheus) do not fit in the last-applied annotation at all. It does
    # move field ownership to kubectl -- harmless, since helm never updates
    # crds/ after the install, but it is why managedFields say kubectl later.
    # Counted rather than left to set -e, so a CRD the API rejects does not
    # stop the chart's remaining ones from being tried -- the same promise
    # helm-crds.sh makes across charts.
    if kubectl apply --server-side --force-conflicts -f "$f" </dev/null; then
      found=$((found + 1))
    else
      echo "apply-crds: $ref: could not apply $(basename "$f")" >&2
      bad=$((bad + 1))
    fi
  done
done <"$d/ordered"

[ "$bad" -eq 0 ] || exit 1
[ "$found" -gt 0 ] || echo "apply-crds: $ref carries no CRDs, nothing to do"
