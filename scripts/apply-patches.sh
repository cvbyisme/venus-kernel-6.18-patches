#!/usr/bin/env bash
# Apply every patches/*.patch onto a freshly fetched kernel tree.
# Usage: scripts/apply-patches.sh <kernel-tree>
set -euo pipefail

tree=${1:?usage: apply-patches.sh <kernel-tree>}
root=$(cd "$(dirname "$0")/.." && pwd)
shopt -s nullglob
mapfile -t list < <(ls "$root"/patches/*.patch 2>/dev/null | sort)

if [ ${#list[@]} -eq 0 ]; then
  echo "[patches] no patches found, tree stays pristine"
  exit 0
fi

cd "$tree"
for p in "${list[@]}"; do
  echo "[patches] applying $(basename "$p")"
  if git apply --whitespace=nowarn -v "$p"; then
    echo "[patches]   ok"
  else
    echo "[patches]   git apply failed, trying patch(1)" >&2
    patch -p1 --forward --no-backup-if-mismatch < "$p"
  fi
done
echo "[patches] applied ${#list[@]} patch(es)"
