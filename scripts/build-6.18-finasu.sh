#!/usr/bin/env bash
# Build the venus 6.18 (Linux 6.18.65) kernel with FinaSU grafted as
# drivers/kernelsu and compiled as an in-tree LKM (CONFIG_KSU=m).
#
# Why a symlink instead of a separate `make M=` pass: this tree already wires
# `obj-$(CONFIG_KSU) += kernelsu/` in drivers/Makefile and
# `source "drivers/kernelsu/Kconfig"` in drivers/Kconfig, so pointing
# drivers/kernelsu at the grafted FinaSU kernel tree lets kbuild resolve the
# Kconfig symbols during olddefconfig and build kernelsu.ko with exactly the
# same flags (CFI/BTF/objtool) as the rest of the tree. No CONFIG_KSU=n hack,
# no MODPOST relaxation, one make invocation.
#
# Usage: scripts/build-6.18-finasu.sh <kernel-tree> <out-dir> <finasu-tree>
# Env:   JOBS        parallel jobs (default nproc)
#        REUSE_CONFIG keep an existing out/.config (default 1; CI passes 0)
#        KSU_MODE    lkm (default) -> CONFIG_KSU=m, kernelsu.ko
#                    builtin      -> CONFIG_KSU=y, FinaSU linked into Image
set -euo pipefail

tree=${1:?usage: build-6.18-finasu.sh <kernel-tree> <out-dir> <finasu-tree>}
out=${2:?usage: build-6.18-finasu.sh <kernel-tree> <out-dir> <finasu-tree>}
finasu=${3:?usage: build-6.18-finasu.sh <kernel-tree> <out-dir> <finasu-tree>}

tree=$(cd "$tree" && pwd)
finasu=$(cd "$finasu" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)
jobs=${JOBS:-$(nproc)}
profile="$tree/configs/venus_6.18.65_verified.config"
log="$out/build.log"

[ -f "$profile" ] || { echo "missing verified profile: $profile" >&2; exit 1; }
[ -f "$finasu/kernel/Kbuild" ] || { echo "not a FinaSU checkout: $finasu" >&2; exit 1; }

exec > >(tee "$log") 2>&1
echo "== venus 6.18 + FinaSU build =="
echo "kernel tree : $tree"
echo "out dir     : $out"
echo "FinaSU tree : $finasu"
echo "jobs        : $jobs"
echo "clang       : $(command -v clang)"
clang --version | head -1
if command -v ccache >/dev/null 2>&1; then
  echo "ccache      : $(command -v ccache) ($(ccache --version | head -1))"
fi

# ---------------------------------------------------------------- 1. graft ---
# Fresh graft every run: the fork keeps no KernelSU submodule, and the old
# SukiSU copy must not leak into the FinaSU build.
rm -rf "$tree/KernelSU"
cp -a "$finasu" "$tree/KernelSU"
rm -rf "$tree/KernelSU/.git"
ln -sfn ../KernelSU/kernel "$tree/drivers/kernelsu"
echo "-- grafted FinaSU at $tree/KernelSU (drivers/kernelsu -> ../KernelSU/kernel)"

# ------------------------------------------------------------ 2. configure ---
# REUSE_CONFIG=1 keeps an existing out/.config (handy locally); CI passes 0 so
# every run starts from the verified ROM profile.
if [ "${REUSE_CONFIG:-1}" = "1" ] && [ -f "$out/.config" ]; then
  echo "-- reusing existing out/.config"
else
  cp "$profile" "$out/.config"
fi
"$tree/scripts/config" --file "$out/.config" --disable VENUS_BOOTTRACE
ksu_mode=${KSU_MODE:-lkm}
case "$ksu_mode" in
  lkm)
    "$tree/scripts/config" --file "$out/.config" --module KSU
    # BTF generation is only needed by the SukiSU official ABI-verification
    # route. In this ROM profile (KASAN + FinaSU) it exceeds pahole's 4096
    # per-CPU-variable table limit during vmlinux linking.
    "$tree/scripts/config" --file "$out/.config" --disable DEBUG_INFO_BTF
    "$tree/scripts/config" --file "$out/.config" --disable DEBUG_INFO_BTF_MODULES
    ;;
  builtin) "$tree/scripts/config" --file "$out/.config" --enable KSU ;;
  *) echo "KSU_MODE must be lkm or builtin" >&2; exit 1 ;;
esac
make -C "$tree" O="$out" ARCH=arm64 LLVM=1 olddefconfig

python3 - "$out/.config" "$ksu_mode" <<'PY'
import pathlib, sys
values = {}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    if line.startswith('CONFIG_') and '=' in line:
        k, v = line.split('=', 1)
        values[k] = v
    elif line.startswith('# CONFIG_') and line.endswith(' is not set'):
        values[line[2:-11]] = 'n'
expected = {
    'CONFIG_KSU': 'm' if sys.argv[2] == 'lkm' else 'y',
    'CONFIG_LOCALVERSION': '"-venus-bsp618"',
    'CONFIG_MODULES': 'y',
    'CONFIG_KPROBES': 'y',
    'CONFIG_KALLSYMS_ALL': 'y',
    'CONFIG_EXT4_FS': 'y',
    'CONFIG_VENUS_BOOTTRACE': 'n',
}
# The supplied platform profile enables KASAN + BTF. Adding FinaSU's hundreds of
# core references to the module kallsyms push pahole's per-CPU table over the
# hard 4096-entry limit. Disable only BTF *generation* for this FinaSU profile;
# keep DWARF5 (so debugging remains available) and keep CFI/KASAN. FinaSU's
# runtime symbol resolver uses kallsyms, not BTF.
if sys.argv[2] == 'lkm':
    expected['CONFIG_DEBUG_INFO_BTF'] = 'n'
    expected['CONFIG_DEBUG_INFO_BTF_MODULES'] = 'n'

bad = {k: (want, values.get(k, 'n')) for k, want in expected.items()
       if values.get(k, 'n') != want}
if bad:
    raise SystemExit('6.18 + FinaSU configuration requirements not satisfied: ' + repr(bad))
if values.get('CONFIG_KSU_HOOK_SUSFS_INLINE') == 'y':
    backend = 'KSU_HOOK_SUSFS_INLINE'
elif values.get('CONFIG_KSU_HOOK_TRACEPOINT') == 'y':
    backend = 'KSU_HOOK_TRACEPOINT'
else:
    backend = 'unset'
print('6.18 FinaSU config: PASS (hook backend %s)' % backend)
PY

# ----------------------------------------------------------------- 3. build ---
# Single make invocation: kernel image plus every module, including the FinaSU
# kernelsu.ko that drivers/kernelsu resolves to.
#
# LLVM_IAS=1 is what the proven Venus pipeline uses: clang's integrated
# assembler instead of binutils' as. Missing it makes the arm64 build markedly
# slower (and can silently change codegen).
#
# KBUILD_MODPOST_WARN=1 is required for the LKM mode: FinaSU/hook code calls
# core symbols that the tree never EXPORT_SYMBOLs (path_umount,
# __arm64_sys_close, init_mm, ...) and resolves them at runtime through its own
# kallsyms-based symbol_resolver. Undefined-symbol warnings are therefore
# expected, but they must stay confined to drivers/kernelsu -- checked below.
make_flags=(-C "$tree" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 -j"$jobs")
if [ "$ksu_mode" = "lkm" ]; then
  make_flags+=(KBUILD_MODPOST_WARN=1)
fi
start=$(date +%s)
make "${make_flags[@]}" Image.gz modules
elapsed=$(( $(date +%s) - start ))

# ---------------------------------------------------------------- 4. verify ---
if [ "$ksu_mode" = "lkm" ]; then
  ko="$out/drivers/kernelsu/kernelsu.ko"
  [ -f "$ko" ] || { echo "FinaSU kernelsu.ko was not produced" >&2; exit 1; }
  # Any undefined-symbol warning outside drivers/kernelsu means a module really
  # is broken, so treat it as fatal instead of inheriting the blanket relaxation.
  stray=$(grep 'WARNING: modpost:.*undefined' "$log" | grep -v 'drivers/kernelsu/kernelsu.ko' || true)
  if [ -n "$stray" ]; then
    echo "unexpected modpost warnings outside drivers/kernelsu:" >&2
    printf '%s\n' "$stray" | head -10 >&2
    exit 1
  fi
  ksu_warn=$(grep -c 'WARNING: modpost:.*drivers/kernelsu/kernelsu.ko' "$log" || true)
  echo "-- modpost: $ksu_warn deferred symbol(s), all in kernelsu.ko (runtime kallsyms resolution)"
  install -m 0644 "$ko" "$out/kernelsu.ko"
  ko_line="kernelsu.ko SHA-256: $(sha256sum "$out/kernelsu.ko" | awk '{print $1}')"
else
  # Built-in mode: the driver is linked into the image, so prove it is there.
  if command -v strings >/dev/null 2>&1; then
    strings "$out/arch/arm64/boot/Image" | grep -qi 'kernelsu' \
      || { echo "builtin FinaSU not found in Image" >&2; exit 1; }
  fi
  ko_line="kernelsu.ko    : n/a (CONFIG_KSU=y, linked into Image)"
fi

{
  echo "Build completed: $(date --iso-8601=seconds)"
  echo "Source kernel : $(git -C "$tree" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "FinaSU        : $(git -C "$finasu" describe --tags --always 2>/dev/null || echo unknown)"
  echo "Toolchain     : $(clang --version | head -1)"
  echo "Build time    : ${elapsed}s ($jobs jobs)"
  echo "Kernel release: $(cat "$out/include/config/kernel.release")"
  echo "Image.gz SHA-256: $(sha256sum "$out/arch/arm64/boot/Image.gz" | awk '{print $1}')"
  echo "$ko_line"
  echo "KSU mode      : $ksu_mode"
  echo "modules.order entries: $(wc -l < "$out/modules.order")"
} | tee "$out/build-final.log"

if command -v ccache >/dev/null 2>&1; then
  ccache -s || true
fi