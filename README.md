# venus-kernel-6.18-patches

MIT-licensed **patch pipeline** for the Xiaomi 11 (`venus`) Linux **6.18.65** kernel.

This repository contains **no kernel source**. Every build fetches a clean upstream tree,
applies the patches in `patches/`, builds it with the upstream build script, and packs the
result into an AnyKernel3 zip.

## Layout

```
.github/workflows/build-6.18-finasu.yml   CI (default): fetch -> graft FinaSU -> build -> package
.github/workflows/build-6.18-sukisu.yml   CI (legacy): SukiSU official route via build_venus.sh
patches/                                 *.patch, applied in filename order (git apply)
scripts/apply-patches.sh                 applies patches/ onto the fetched tree
scripts/build-6.18-finasu.sh             grafts FinaSU into drivers/kernelsu and builds
scripts/make-ak3.sh                      packages Image.gz + *.ko into an AnyKernel3 zip
```

## Kernel source (clean template)

- repo: `C-L-Org/android_kernel_xiaomi_sm8350_venus` (fork of `hushangda/...`)
- branch: `6.18` (Linux 6.18.65, Android 17 / GKI hybrid, venus BSP)

## FinaSU route (build-6.18-finasu.yml)

FinaSU (`LyraVoid/FinaSU`, pinned by the `finasu_ref` input) is grafted at build time
into the fetched tree:

- `KernelSU/` is replaced by the FinaSU checkout; nothing is committed here.
- `drivers/kernelsu` is symlinked to `../KernelSU/kernel`. This tree already has
  `obj-$(CONFIG_KSU) += kernelsu/` (drivers/Makefile) and
  `source "drivers/kernelsu/Kconfig"` (drivers/Kconfig), so kbuild picks up FinaSU's
  Kconfig for `olddefconfig` and builds `kernelsu.ko` with the same CFI/BTF/objtool
  flags as the rest of the tree — no `CONFIG_KSU=n` workaround, no MODPOST relaxation.
- config seed stays `configs/venus_6.18.65_verified.config`; `KSU_MODE=lkm`
  (default) sets `CONFIG_KSU=m`, `KSU_MODE=builtin` sets `CONFIG_KSU=y`.
- one `make Image.gz modules` produces both the image and `drivers/kernelsu/kernelsu.ko`.
- outputs: `Image.gz`, `kernelsu.ko`, `venus-6.18-modules.tar.gz`, `kernel.config`,
  build logs and the AnyKernel3 zip (`venus-6.18-finasu-*`).

## Speed

Both workflows keep the runner at 4 vCPU, so wall-clock is cut with caches instead:

- **ccache** (`~/.ccache` -> `actions/cache`): the shim adds `clang`/`clang++`
  symlinks in front of the NDK toolchain. First run compiles as usual; repeat runs
  with unchanged sources hit cache and skip most of the ~20 min compile.
- **NDK r29** is cached (`~/.android-ndk-r29`), and the "build pahole v1.30 from
  source" step is gone from the FinaSU route (that pin only mattered for the official
  SukiSU KO ABI check).
- kernel and FinaSU checkouts stay `--depth 1 --single-branch`.

## Build route

Uses the upstream `build_venus.sh` as-is, in the author's SukiSU route:

- toolchain: Android NDK r29 / clang 21.0.0 (`TOOLCHAIN_BIN`)
- `pahole` >= v1.27 (CI builds v1.30 from source when the distro package is older)
- `SUKISU_LKM_MODE=official`, `SUKISU_OFFICIAL_VARIANT=manager`
- config seed: `configs/venus_6.18.65_verified.config`, then
  `arch/arm64/configs/venus_sukisu_official.config` merged on top by the script
- targets: `Image.gz modules`; the official KO ABI is verified against the pinned profile

Trigger it from the Actions tab (`workflow_dispatch`) or by pushing to `patches/`,
`scripts/` or the workflow file. Artifacts: `Image.gz`, `Image`, the `*.ko` tarball, the
SukiSU verification report, and the AnyKernel3 zip.

## Adding a patch

1. Drop `NNNN-something.patch` into `patches/` (kernel-root relative, `-p1`).
2. Commit. CI re-runs and applies them in filename order.
3. Keep patches rebasable: no binaries, no whitespace noise.

## License

- Build scripts, workflow and docs in this repository: **MIT** (see `LICENSE`).
- The Linux kernel, its build scripts, and any patch touching kernel sources remain
  **GPL-2.0**; the fetched tree keeps its own `COPYING`/`LICENSE`. MIT here does not
  relicense kernel code.