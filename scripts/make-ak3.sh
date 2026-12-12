#!/usr/bin/env bash
# Package the built kernel + modules as an AnyKernel3 flashable zip.
# Usage: scripts/make-ak3.sh <out-dir> <dist-dir> [label]
#        label defaults to "finaisu"; use "sukisu" for the SukiSU pipeline.
set -euo pipefail
out=${1:?usage: make-ak3.sh <out-dir> <dist-dir> [label]}
dist=${2:?usage: make-ak3.sh <out-dir> <dist-dir> [label]}
label=${3:-finaisu}
out=$(cd "$out" && pwd)
mkdir -p "$dist"
dist=$(cd "$dist" && pwd)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git clone --depth 1 https://github.com/osm0sis/AnyKernel3.git "$work/ak3" 2>/dev/null
cd "$work/ak3"
rm -rf .git .github

if [ -f "$out/arch/arm64/boot/Image.gz" ]; then
  cp "$out/arch/arm64/boot/Image.gz" ./Image.gz
elif [ -f "$out/arch/arm64/boot/Image" ]; then
  cp "$out/arch/arm64/boot/Image" ./Image.gz
  gzip -f ./Image.gz
else
  echo "[ak3] no kernel image in $out" >&2
  exit 1
fi

mapfile -t kos < <(find "$out" -name '*.ko' -type f ! -path "$out/kernelsu.ko" -print)
if [ ${#kos[@]} -gt 0 ]; then
  mkdir -p modules/system/lib/modules
  cp -f "${kos[@]}" modules/system/lib/modules/
  echo "[ak3] bundled ${#kos[@]} kernel module(s)"
fi

# Ship the LKM build of the root solution at the zip root as well, so it can be
# picked up by a ramdisk ksuinit/modprobe step on builds that use CONFIG_KSU=m.
if [ -f "$out/kernelsu.ko" ]; then
  cp "$out/kernelsu.ko" ./kernelsu.ko
  echo "[ak3] bundled kernelsu.ko ($label LKM)"
fi

sed -i -e "s|^kernel.string=.*|kernel.string=venus 6.18.65 ${label}|" \
       -e "s|^do.devicecheck=.*|do.devicecheck=1|" \
       -e "s|^device.name1=.*|device.name1=venus|" \
       -e "s|^do.modules=.*|do.modules=1|" \
       -e "s|^do.systemless=.*|do.systemless=1|" anykernel.sh

ver=$(cat "$out/include/config/kernel.release" 2>/dev/null || echo unknown)
ver=$(printf '%s' "$ver" | tr '/' '_')
zipname="venus-6.18-${label}-${ver}-$(date -u +%Y%m%d-%H%M).zip"
zip -r9 "$dist/$zipname" . -x '.git*' >/dev/null
echo "[ak3] wrote $dist/$zipname"
